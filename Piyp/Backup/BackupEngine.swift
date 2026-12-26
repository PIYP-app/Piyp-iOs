import Network
import Observation
import Photos
import PiypCore

/// Compares the photo library with what has already been sent, and uploads the difference.
/// It never deletes anything, neither on the iPhone nor on the server.
@MainActor
@Observable
final class BackupEngine {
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
        case cellular
        case tooManyFailures(String)

        var errorDescription: String? {
            switch self {
            case .notConfigured: "Connecte d'abord ton espace de stockage."
            case .cellular: "En pause : pas de Wi-Fi."
            case .tooManyFailures(let message): "Trop d'échecs à la suite. \(message)"
            }
        }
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
    private let makeStore: @MainActor () -> (any RemoteStore)?
    private let networkMonitor = NWPathMonitor()
    private var ledger: BackupLedger?
    private var run: Task<Void, Never>?
    private var uploadFractions: [String: Double] = [:]

    init(
        ledgerURL: URL, options: @escaping @MainActor () -> Options,
        makeStore: @escaping @MainActor () -> (any RemoteStore)?
    ) {
        self.ledgerURL = ledgerURL
        self.options = options
        self.makeStore = makeStore
        networkMonitor.start(queue: .global(qos: .utility))
    }

    var isRunning: Bool { run != nil }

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

        var remaining = pending.makeIterator()
        var consecutiveFailures = 0
        try await withThrowingTaskGroup(of: (AssetVersion, (any Error)?).self) { group in
            func startNext() throws {
                guard let asset = remaining.next() else { return }
                try checkNetwork(options)
                group.addTask {
                    do {
                        try await self.upload(asset, to: store)
                        return (asset, nil)
                    } catch {
                        return (asset, error)
                    }
                }
            }

            for _ in 0..<Self.parallelUploads { try startNext() }
            while let (asset, error) = try await group.next() {
                uploadFractions[asset.id] = nil
                if let error {
                    if Self.stopsBackup(error) { throw error }
                    consecutiveFailures += 1
                    failures.append(Failure(id: asset.id, message: error.localizedDescription))
                    if consecutiveFailures >= Self.maximumConsecutiveFailures {
                        throw StopReason.tooManyFailures(error.localizedDescription)
                    }
                } else {
                    consecutiveFailures = 0
                    try await ledger.markBackedUp(asset, destination: store.destinationID)
                    backedUp[asset.id] = asset.modified
                }
                completedCount += 1
                try startNext()
            }
        }
    }

    private nonisolated func upload(_ version: AssetVersion, to store: any RemoteStore) async throws {
        // Deleted since the comparison: nothing left to save.
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [version.id], options: nil).firstObject else {
            return
        }
        let folder = Self.exportFolder.appending(path: UUID().uuidString)
        try await AssetExporter.forEachFile(of: asset, in: folder) { file, position, count in
            _ = try await store.upload(file) { sent in
                let fraction = (Double(position) + Double(sent) / Double(max(file.size, 1))) / Double(count)
                Task { @MainActor in self.report(fraction, for: version.id) }
            }
        }
    }

    private func report(_ fraction: Double, for identifier: String) {
        // Progress reports may arrive after the end of the upload.
        guard isRunning, backedUp[identifier] == nil else { return }
        uploadFractions[identifier] = min(1, fraction)
    }

    /// Uploads already refuse cellular by themselves. This check also covers the originals that
    /// Photos would otherwise download from iCloud over cellular.
    private func checkNetwork(_ options: Options) throws {
        let path = networkMonitor.currentPath
        if !options.allowsCellular, path.status == .satisfied, path.isExpensive { throw StopReason.cellular }
    }

    private nonisolated static let exportFolder = URL.temporaryDirectory.appending(path: "Backup")

    private nonisolated static func stopsBackup(_ error: any Error) -> Bool {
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
