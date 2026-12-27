import Foundation
import Observation
import Photos
import PiypCore

/// Frees space on the iPhone: finds the photos that are saved, proves that their copies are
/// identical, then removes them from the photo library once the person agrees.
@MainActor
@Observable
final class SpaceSaver: BackgroundWork {
    /// The recent photos that stay on the iPhone in any case.
    enum KeptPeriod: Int, CaseIterable, Identifiable {
        case month = 1
        case quarter = 3
        case year = 12
        case nothing = 0

        var id: Int { rawValue }

        fileprivate var start: Date {
            Calendar.current.date(byAdding: .month, value: -rawValue, to: .now) ?? .distantPast
        }
    }

    struct Failure: Identifiable {
        let id: String
        let message: String
    }

    struct Freed: Equatable {
        let count: Int
        let size: Int64
    }

    private enum StopReason: LocalizedError {
        case notConfigured
        case noPhotoAccess
        case cellular
        case unknownPhotos(String)
        case tooManyFailures(String)
        case changed

        var errorDescription: String? {
            switch self {
            case .notConfigured: "Connecte d'abord ton espace de stockage."
            case .noPhotoAccess: "Piyp n'a pas accès aux photos de cet iPhone."
            case .cellular: "En pause : pas de Wi-Fi."
            case .unknownPhotos(let message): "Impossible de lire les photos du stockage. \(message)"
            case .tooManyFailures(let message): "Trop d'échecs à la suite. \(message)"
            case .changed: "Ces photos ou leurs copies ont changé. Relance la vérification."
            }
        }
    }

    private struct Candidate: Sendable {
        let version: AssetVersion
        let photo: RemotePhoto
    }

    private struct Verified {
        let version: AssetVersion
        let size: Int64
    }

    private static let parallelChecks = 2
    private static let maximumConsecutiveFailures = 10

    /// Set by the person. Call `findCandidates()` after a change.
    var keptPeriod = KeptPeriod.month

    /// Saved photos that are old enough to leave the iPhone.
    private var candidates: [Candidate] = []
    /// Old enough too, but without an up-to-date copy.
    private(set) var unsavedCount = 0
    private(set) var isDeleting = false
    private(set) var message: String?
    private(set) var failures: [Failure] = []
    /// What the last deletion removed.
    private(set) var freed: Freed?

    // Progress of `start()`.
    private(set) var pendingCount = 0
    private(set) var completedCount = 0
    private(set) var isSuccessful = false

    private let backup: BackupEngine
    private let remote: RemoteLibrary
    private let allowsCellular: @MainActor () -> Bool
    private let makeStore: @MainActor () -> (any RemoteStore)?
    private let deleteAssets: @MainActor ([PHAsset]) async throws -> Void

    /// By asset identifier, for the server `verifiedDestination` only.
    private var verified: [String: Verified] = [:]
    private var verifiedDestination: String?
    private var run: Task<Void, Never>?
    private var searching: Task<Void, Never>?

    init(
        backup: BackupEngine, remote: RemoteLibrary, allowsCellular: @escaping @MainActor () -> Bool = { true },
        makeStore: @escaping @MainActor () -> (any RemoteStore)?,
        deleteAssets: @escaping @MainActor ([PHAsset]) async throws -> Void = SpaceSaver.deleteFromLibrary
    ) {
        self.backup = backup
        self.remote = remote
        self.allowsCellular = allowsCellular
        self.makeStore = makeStore
        self.deleteAssets = deleteAssets
    }

    var isRunning: Bool { run != nil }

    var progress: Double { pendingCount == 0 ? 0 : Double(completedCount) / Double(pendingCount) }

    var candidateCount: Int { candidates.count }
    var readyCount: Int { ready.count }
    var readySize: Int64 { ready.reduce(0) { $0 + (verified[$1.version.id]?.size ?? 0) } }

    /// Candidates whose copy was verified, and that have not changed since.
    private var ready: [Candidate] { candidates.filter { isVerified($0) } }

    private func isVerified(_ candidate: Candidate) -> Bool {
        verified[candidate.version.id]?.version == candidate.version
    }

    // MARK: - Search

    /// Uses what is already known, without any request. One search at a time, so that the last one
    /// to end is also the most recent.
    func findCandidates() async {
        let previous = searching
        let task = Task {
            await previous?.value
            await search()
        }
        searching = task
        await task.value
    }

    private func search() async {
        guard PhotoLibrary.isReadable, let store = makeStore() else {
            (candidates, unsavedCount) = ([], 0)
            return
        }
        if verifiedDestination != store.destinationID {
            verified = [:]
            verifiedDestination = store.destinationID
        }
        (candidates, unsavedCount) = await Self.candidates(
            before: keptPeriod.start, backedUp: backup.backedUp, photos: remote.photos)
    }

    /// Oldest first.
    @concurrent
    private nonisolated static func candidates(
        before date: Date, backedUp: [String: Double], photos: [RemotePhoto]
    ) async -> ([Candidate], unsavedCount: Int) {
        let photos = Dictionary(photos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        options.predicate = NSPredicate(format: "creationDate < %@", date as NSDate)
        var candidates: [Candidate] = []
        var unsavedCount = 0
        PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, _ in
            // Of a burst, the backup only sends the photo that stands for the others.
            guard !asset.isFavorite, asset.burstIdentifier == nil else { return }
            let version = AssetVersion(id: asset.localIdentifier, modified: asset.modificationDate)
            guard backedUp[version.id] == version.modified, let photo = photos[version.id] else {
                unsavedCount += 1
                return
            }
            // Photos synced from a computer, for example, cannot be deleted.
            if asset.canPerform(.delete) { candidates.append(Candidate(version: version, photo: photo)) }
        }
        return (candidates, unsavedCount)
    }

    // MARK: - Verification

    /// Reads the copies back and compares them with the originals. Deletes nothing.
    func start() {
        guard run == nil, !isDeleting else { return }
        (message, freed, failures, isSuccessful) = (nil, nil, [], false)
        (pendingCount, completedCount) = (0, 0)
        run = Task {
            do {
                try await verifyAll()
                isSuccessful = true
            } catch where error is CancellationError || (error as? URLError)?.code == .cancelled {
                // What was verified so far can still be deleted.
            } catch {
                message = error.localizedDescription
            }
            await findCandidates()
            run = nil
        }
    }

    func stop() { run?.cancel() }

    func waitUntilFinished() async { await run?.value }

    private func verifyAll() async throws {
        guard let store = makeStore() else { throw StopReason.notConfigured }
        guard PhotoLibrary.isReadable else { throw StopReason.noPhotoAccess }
        try checkNetwork()
        await remote.refresh()
        if let message = remote.message { throw StopReason.unknownPhotos(message) }
        await findCandidates()
        // Left behind if the app was killed in the middle of an export.
        try? FileManager.default.removeItem(at: Self.exportFolder)

        let pending = candidates.filter { !isVerified($0) }
        pendingCount = pending.count
        var remaining = pending.makeIterator()
        var consecutiveFailures = 0
        try await withThrowingTaskGroup(of: (Candidate, Result<Int64?, any Error>).self) { group in
            @MainActor func startNext() throws {
                guard let candidate = remaining.next() else { return }
                try checkNetwork()
                group.addTask {
                    do {
                        return (candidate, .success(try await Self.verify(candidate, on: store)))
                    } catch {
                        return (candidate, .failure(error))
                    }
                }
            }

            for _ in 0..<Self.parallelChecks { try startNext() }
            while let (candidate, result) = try await group.next() {
                let id = candidate.version.id
                switch result {
                case .success(let size):
                    consecutiveFailures = 0
                    if let size, verifiedDestination == store.destinationID {
                        verified[id] = Verified(version: candidate.version, size: size)
                    }
                case .failure(let error):
                    if BackupEngine.stopsBackup(error) { throw error }
                    failures.append(Failure(id: id, message: error.localizedDescription))
                    if let error = error as? CopyCheck.Failure {
                        // The server answers well: the next copies may be fine.
                        if error == .incomplete { try await backup.forget([id], destination: store.destinationID) }
                    } else {
                        consecutiveFailures += 1
                        if consecutiveFailures >= Self.maximumConsecutiveFailures {
                            throw StopReason.tooManyFailures(error.localizedDescription)
                        }
                    }
                }
                completedCount += 1
                try startNext()
            }
        }
    }

    /// The size of the photo on the iPhone, or nil when it was changed or deleted in the meantime.
    private nonisolated static func verify(_ candidate: Candidate, on store: any RemoteStore) async throws -> Int64? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [candidate.version.id], options: nil).firstObject,
              AssetVersion(id: asset.localIdentifier, modified: asset.modificationDate) == candidate.version
        else { return nil }
        // Hashed first and compared next, so that a long video and its copy never sit on disk together.
        var files: [CopyCheck.LocalFile] = []
        let folder = exportFolder.appending(path: UUID().uuidString)
        try await AssetExporter.forEachFile(of: asset, in: folder) { file, role, _, _ in
            files.append(.init(role: role, size: file.size, sha256: try ContentHash.sha256(of: file.localURL)))
        }
        try await CopyCheck(store: store).verify(files, against: candidate.photo)
        return files.reduce(0) { $0 + $1.size }
    }

    /// Also covers the originals that Photos would download from iCloud over cellular.
    private func checkNetwork() throws {
        if !allowsCellular(), NetworkStatus.isCellular { throw StopReason.cellular }
    }

    private nonisolated static let exportFolder = URL.temporaryDirectory.appending(path: "Check")

    // MARK: - Deletion

    /// Removes the verified photos from the iPhone. iOS asks for a confirmation, and keeps them in
    /// "Recently Deleted" for 30 days.
    func deleteVerified() async {
        guard run == nil, !isDeleting else { return }
        isDeleting = true
        message = nil
        do {
            try await delete()
        } catch let error as PHPhotosError where error.code == .userCancelled {
            // Still verified, for the next time.
        } catch {
            message = error.localizedDescription
        }
        await findCandidates()
        isDeleting = false
    }

    private func delete() async throws {
        guard let store = makeStore() else { throw StopReason.notConfigured }
        // Time may have passed since the verification: a photo edited or a copy deleted since then
        // must not go.
        await findCandidates()
        let ready = ready
        let present = try await CopyCheck(store: store).present(among: ready.map(\.photo))
        let versions = Dictionary(
            ready.filter { present.contains($0.photo.id) }.map { ($0.version.id, $0.version) },
            uniquingKeysWith: { first, _ in first })
        for candidate in ready where versions[candidate.version.id] == nil { verified[candidate.version.id] = nil }

        var assets: [PHAsset] = []
        PHAsset.fetchAssets(withLocalIdentifiers: Array(versions.keys), options: nil).enumerateObjects { asset, _, _ in
            let current = AssetVersion(id: asset.localIdentifier, modified: asset.modificationDate)
            if versions[current.id] == current, !asset.isFavorite { assets.append(asset) }
        }
        guard !assets.isEmpty else { throw StopReason.changed }
        let ids = assets.map(\.localIdentifier)
        let size = ids.reduce(0) { $0 + (verified[$1]?.size ?? 0) }
        try await deleteAssets(assets)
        for id in ids { verified[id] = nil }
        freed = Freed(count: ids.count, size: size)
    }

    static func deleteFromLibrary(_ assets: [PHAsset]) async throws {
        // Photos runs the changes on a queue of its own.
        let changes: @Sendable () -> Void = { PHAssetChangeRequest.deleteAssets(assets as NSArray) }
        try await PHPhotoLibrary.shared().performChanges(changes)
    }
}
