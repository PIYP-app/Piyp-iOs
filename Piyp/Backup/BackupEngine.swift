import Observation
import Photos
import PiypCore

/// Compares the photo library with what has already been sent, and uploads the difference.
/// It never deletes anything, neither on the iPhone nor on the server.
@MainActor
@Observable
final class BackupEngine: BackgroundWork {
    struct Options: Sendable {
        var includesVideos: Bool
        var allowsCellular: Bool
    }

    enum Status: Equatable {
        case idle
        case preparing
        case running
        case finished(Date)
        case stopped(message: String)
    }

    struct Failure: Identifiable {
        let id: String
        let message: String
    }

    private enum StopReason: LocalizedError {
        case notConfigured
        case noPhotoAccess
        case cellular
        case tooManyFailures(String)

        var errorDescription: String? {
            switch self {
            case .notConfigured: "Connecte d'abord ton espace de stockage."
            case .noPhotoAccess: "Piyp n'a pas accès aux photos de cet iPhone."
            case .cellular: "En pause : pas de Wi-Fi."
            case .tooManyFailures(let message): "Trop d'échecs à la suite. \(message)"
            }
        }
    }

    private struct Upload: Sendable {
        let asset: AssetVersion
        let photo: RemoteCatalog.NewPhoto
    }

    private static let parallelUploads = 3
    private static let maximumConsecutiveFailures = 10

    private(set) var status = Status.idle
    /// Modification date of each saved asset when it was last sent, by asset identifier.
    private(set) var backedUp: [String: Double] = [:]
    /// Assets found by the last comparison, whether or not they were already saved.
    private(set) var libraryCount = 0
    private(set) var pendingCount = 0
    private(set) var completedCount = 0
    private(set) var failures: [Failure] = []

    private let ledgerURL: URL
    private let options: @MainActor () -> Options
    private let existingFiles: @MainActor () async throws -> [Int64: [RemotePath]]
    private let makeStore: @MainActor () -> (any RemoteStore)?
    private var ledger: BackupLedger?
    private var run: Task<Void, Never>?
    /// Sent, but not listed yet in the index of the server.
    private var unlisted: [Upload] = []
    private var uploadFractions: [String: Double] = [:]

    init(
        ledgerURL: URL, options: @escaping @MainActor () -> Options,
        existingFiles: @escaping @MainActor () async throws -> [Int64: [RemotePath]] = { [:] },
        makeStore: @escaping @MainActor () -> (any RemoteStore)?
    ) {
        self.ledgerURL = ledgerURL
        self.options = options
        self.makeStore = makeStore
        self.existingFiles = existingFiles
        NetworkStatus.start()
    }

    var isRunning: Bool { run != nil }

    var isSuccessful: Bool {
        if case .finished = status { failures.isEmpty } else { false }
    }

    /// From 0 to 1, counting the files being sent.
    var progress: Double {
        guard pendingCount > 0 else { return 0 }
        return min(1, (Double(completedCount) + uploadFractions.values.reduce(0, +)) / Double(pendingCount))
    }

    /// Reads what is already saved, for the badges on the thumbnails.
    func loadHistory() async {
        guard !isRunning else { return }
        guard let store = makeStore() else {
            backedUp = [:]
            return
        }
        do {
            backedUp = try await openLedger().backedUp(destination: store.destinationID)
        } catch {
            status = .stopped(message: error.localizedDescription)
        }
    }

    /// To call after the backup folder has moved on the server.
    func moveHistory(from old: String, to new: String) async throws {
        try await openLedger().move(from: old, to: new)
        await loadHistory()
    }

    /// To call before photos are deleted from the server. One that comes back on the iPhone is then
    /// saved again, instead of being taken for a photo that is safe.
    func forget(_ identifiers: [String], destination: String) async throws {
        let ledger = try openLedger()
        for identifier in identifiers {
            try await ledger.forget(identifier, destination: destination)
            backedUp[identifier] = nil
        }
    }

    func start() {
        guard run == nil else { return }
        status = .preparing
        failures = []
        (libraryCount, pendingCount, completedCount) = (0, 0, 0)
        run = Task {
            do {
                try await backUp()
                status = .finished(.now)
            } catch where error is CancellationError || (error as? URLError)?.code == .cancelled {
                status = .idle
            } catch {
                status = .stopped(message: error.localizedDescription)
            }
            uploadFractions = [:]
            run = nil
        }
    }

    func stop() {
        run?.cancel()
    }

    func waitUntilFinished() async {
        await run?.value
    }

    // MARK: - Backup

    private func openLedger() throws -> BackupLedger {
        if let ledger { return ledger }
        try FileManager.default.createDirectory(
            at: ledgerURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let ledger = try BackupLedger(url: ledgerURL)
        self.ledger = ledger
        return ledger
    }

    private func backUp() async throws {
        guard let store = makeStore() else { throw StopReason.notConfigured }
        guard PhotoLibrary.isReadable else { throw StopReason.noPhotoAccess }
        let options = options()
        try checkNetwork(options)
        try await store.prepare()
        // Left behind if the app was killed in the middle of an export.
        try? FileManager.default.removeItem(at: Self.exportFolder)

        let ledger = try openLedger()
        backedUp = try await ledger.backedUp(destination: store.destinationID)
        let library = await Self.library(includesVideos: options.includesVideos)
        let pending = BackupPlan.pending(library: library, backedUp: backedUp)
        libraryCount = library.count
        pendingCount = pending.count
        status = .running

        unlisted = []
        do {
            let existing = pending.isEmpty ? [:] : try await existingFiles()
            try await upload(pending, to: store, existing: existing, ledger: ledger, options: options)
        } catch {
            // Keeps the work already done. A new task, because this one may have been cancelled.
            try? await Task { try await self.listUploads(on: store, ledger: ledger) }.value
            throw error
        }
        try await listUploads(on: store, ledger: ledger)
    }

    private func upload(
        _ pending: [AssetVersion], to store: any RemoteStore, existing: [Int64: [RemotePath]], ledger: BackupLedger, options: Options
    ) async throws {
        var remaining = pending.makeIterator()
        var consecutiveFailures = 0
        try await withThrowingTaskGroup(of: (AssetVersion, Result<RemoteCatalog.NewPhoto?, any Error>).self) { group in
            @MainActor func startNext() throws {
                guard let asset = remaining.next() else { return }
                try checkNetwork(options)
                uploadFractions[asset.id] = 0
                group.addTask {
                    do {
                        return (asset, .success(try await self.upload(asset, to: store, existing: existing)))
                    } catch {
                        return (asset, .failure(error))
                    }
                }
            }

            for _ in 0..<Self.parallelUploads { try startNext() }
            while let (asset, result) = try await group.next() {
                uploadFractions[asset.id] = nil
                switch result {
                case .failure(let error):
                    if Self.stopsBackup(error) { throw error }
                    consecutiveFailures += 1
                    failures.append(Failure(id: asset.id, message: error.localizedDescription))
                    if consecutiveFailures >= Self.maximumConsecutiveFailures {
                        throw StopReason.tooManyFailures(error.localizedDescription)
                    }
                case .success(let photo):
                    consecutiveFailures = 0
                    if let photo { unlisted.append(Upload(asset: asset, photo: photo)) }
                    if unlisted.count >= RemoteCatalog.segmentSize {
                        try await listUploads(on: store, ledger: ledger)
                    }
                }
                completedCount += 1
                try startNext()
            }
        }
    }

    /// Adds the last uploads to the index of the server, and only then records them as saved. If
    /// the app dies in between, they are found on the server and listed by the next backup.
    private func listUploads(on store: any RemoteStore, ledger: BackupLedger) async throws {
        let uploads = unlisted.sorted {
            ($0.photo.photo.date ?? .distantPast) > ($1.photo.photo.date ?? .distantPast)
        }
        unlisted = []
        try await RemoteCatalog.publish(uploads.map(\.photo), to: store)
        for upload in uploads {
            try await ledger.markBackedUp(upload.asset, destination: store.destinationID)
            backedUp[upload.asset.id] = upload.asset.modified
        }
    }

    /// Returns nil when the photo was deleted since the comparison: there is nothing left to save.
    private nonisolated func upload(
        _ version: AssetVersion, to store: any RemoteStore, existing: [Int64: [RemotePath]]
    ) async throws -> RemoteCatalog.NewPhoto? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [version.id], options: nil).firstObject else {
            return nil
        }
        var files: [RemotePhoto.File] = []
        let folder = Self.exportFolder.appending(path: UUID().uuidString)
        try await AssetExporter.forEachFile(of: asset, in: folder) { file, role, position, count in
            if let copy = try await ExistingPhotos.copy(
                of: file.localURL, size: file.size, among: existing, on: store)
            {
                files.append(RemotePhoto.File(role: role, path: copy, size: file.size))
                return
            }
            _ = try await store.upload(file) { sent in
                let fraction = (Double(position) + Double(sent) / Double(max(file.size, 1))) / Double(count)
                Task { @MainActor in self.report(fraction, for: version.id) }
            }
            files.append(RemotePhoto.File(role: role, path: .backup(file.folder + [file.name]), size: file.size))
        }
        let coordinate = asset.location?.coordinate
        let photo = RemotePhoto(
            id: asset.localIdentifier, date: asset.creationDate,
            kind: asset.mediaType == .video
                ? .video : asset.mediaSubtypes.contains(.photoLive) ? .livePhoto : .photo,
            width: asset.pixelWidth, height: asset.pixelHeight, duration: asset.duration,
            latitude: coordinate?.latitude, longitude: coordinate?.longitude, files: files)
        return RemoteCatalog.NewPhoto(photo: photo, thumbnail: await AssetExporter.thumbnail(of: asset))
    }

    private func report(_ fraction: Double, for identifier: String) {
        // Progress reports may arrive after the end of the upload.
        guard uploadFractions[identifier] != nil else { return }
        uploadFractions[identifier] = min(1, fraction)
    }

    /// Uploads already refuse cellular by themselves. This check also covers the originals that
    /// Photos would otherwise download from iCloud over cellular.
    private func checkNetwork(_ options: Options) throws {
        if !options.allowsCellular, NetworkStatus.isCellular { throw StopReason.cellular }
    }

    private nonisolated static let exportFolder = URL.temporaryDirectory.appending(path: "Backup")

    /// Whether the next photo would fail the same way.
    nonisolated static func stopsBackup(_ error: any Error) -> Bool {
        if error is CancellationError { return true }
        if let error = error as? RemoteStoreError { return error.stopsBackup }
        guard let error = error as? URLError else { return false }
        return [
            .cancelled, .notConnectedToInternet, .dataNotAllowed, .cannotFindHost, .cannotConnectToHost,
            .secureConnectionFailed, .serverCertificateUntrusted,
        ].contains(error.code)
    }

    /// Newest first: the latest photos are the ones that exist nowhere else.
    @concurrent
    private nonisolated static func library(includesVideos: Bool) async -> [AssetVersion] {
        let options = PhotoTimeline.fetchOptions
        if !includesVideos {
            options.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        }
        var versions: [AssetVersion] = []
        PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, _ in
            versions.append(AssetVersion(id: asset.localIdentifier, modified: asset.modificationDate))
        }
        return versions
    }
}
