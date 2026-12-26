import CryptoKit
import Foundation
import Photos
import PiypCore
import Testing

@testable import Piyp

/// Keeps what it receives, and checks each file against the hash in its name.
private actor RecordingStore: RemoteStore {
    nonisolated let destinationID = "test"
    private(set) var names: [String] = []
    private(set) var isIntact = true
    private var error: RemoteStoreError?

    init(failingWith error: RemoteStoreError? = nil) {
        self.error = error
    }

    func prepare() {}

    func upload(_ file: BackupFile, progress: @escaping @Sendable (Int64) -> Void) throws -> UploadOutcome {
        if let error { throw error }
        let data = try Data(contentsOf: file.localURL)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        if !file.name.contains(hash.prefix(12)) || Int64(data.count) != file.size { isIntact = false }
        names.append((file.folder + [file.name]).joined(separator: "/"))
        progress(file.size)
        return .uploaded
    }
}

/// Runs the engine on the photo library of the simulator, which comes with a few photos.
@MainActor
@Suite(.serialized)
struct BackupEngineTests {
    private let ledgerURL = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).sqlite")

    private func makeEngine(_ store: RecordingStore) -> BackupEngine {
        BackupEngine(
            ledgerURL: ledgerURL, options: { .init(includesVideos: true, allowsCellular: true) },
            makeStore: { store })
    }

    @Test func savesEveryPhotoOnce() async throws {
        let count = PHAsset.fetchAssets(with: nil).count
        try #require(count > 0, "The simulator has no photos, or access was not granted")

        let store = RecordingStore()
        let engine = makeEngine(store)
        engine.start()
        await engine.waitUntilFinished()

        guard case .finished = engine.status else {
            Issue.record("Unexpected status: \(engine.status)")
            return
        }
        #expect(engine.failures.isEmpty)
        #expect(engine.backedUp.count == count)
        let names = await store.names
        #expect(names.count >= count)
        #expect(Set(names).count == names.count)
        #expect(await store.isIntact)

        // A second engine reads the history from disk, like the app after a restart.
        let restarted = makeEngine(store)
        restarted.start()
        await restarted.waitUntilFinished()
        #expect(restarted.pendingCount == 0)
        #expect(await store.names.count == names.count)
    }

    @Test func stopsWhenStorageIsFull() async {
        let engine = makeEngine(RecordingStore(failingWith: .storageFull))
        engine.start()
        await engine.waitUntilFinished()
        #expect(engine.status == .stopped(message: RemoteStoreError.storageFull.localizedDescription))
        #expect(engine.backedUp.isEmpty)
    }

    @Test func givesUpAfterRepeatedFailuresOrReportsThem() async {
        let engine = makeEngine(RecordingStore(failingWith: .server(status: 500)))
        engine.start()
        await engine.waitUntilFinished()
        #expect(!engine.failures.isEmpty)
        #expect(engine.backedUp.isEmpty)
    }
}
