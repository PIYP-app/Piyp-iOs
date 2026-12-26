import CryptoKit
import Foundation
import ImageIO
import Photos
import PiypCore
import Testing
import UIKit

@testable import Piyp

/// A server in memory, which checks each photo against the hash in its name.
private actor MemoryStore: RemoteStore {
    nonisolated let destinationID = "test-\(UUID().uuidString)"
    private(set) var contents: [String: Data] = [:]
    private(set) var isIntact = true
    private let error: RemoteStoreError?

    init(failingWith error: RemoteStoreError? = nil) {
        self.error = error
    }

    /// Paths of the originals, without the index.
    var originals: [String] { contents.keys.filter { !$0.hasPrefix("_index/") } }

    func prepare() {}

    func upload(_ file: BackupFile, progress: @escaping @Sendable (Int64) -> Void) throws -> UploadOutcome {
        if let error { throw error }
        let path = (file.folder + [file.name]).joined(separator: "/")
        guard contents[path] == nil else { return .alreadyPresent }
        let data = try Data(contentsOf: file.localURL)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        if file.folder != ["_index"], !file.name.contains(hash.prefix(12)) { isIntact = false }
        if Int64(data.count) != file.size { isIntact = false }
        contents[path] = data
        progress(file.size)
        return .uploaded
    }

    func files(in folder: [String]) -> [RemoteFile] {
        let prefix = folder.joined(separator: "/") + "/"
        return contents.filter { $0.key.hasPrefix(prefix) }
            .map { RemoteFile(name: String($0.key.dropFirst(prefix.count)), size: Int64($0.value.count)) }
    }

    func read(_ path: [String], range: Range<Int64>?) throws -> Data {
        guard let data = contents[path.joined(separator: "/")] else { throw RemoteStoreError.server(status: 404) }
        return range.map { data.subdata(in: Int($0.lowerBound)..<Int($0.upperBound)) } ?? data
    }

    func download(_ path: [String], to destination: URL) throws {
        try read(path, range: nil).write(to: destination)
    }
}

/// Runs the engine on the photo library of the simulator, filled by `Scripts/make-sample-photos.swift`.
@MainActor
@Suite(.serialized)
struct BackupEngineTests {
    private let ledgerURL = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).sqlite")

    private func makeEngine(_ store: MemoryStore) -> BackupEngine {
        BackupEngine(
            ledgerURL: ledgerURL, options: { .init(includesVideos: true, allowsCellular: true) },
            makeStore: { store })
    }

    @Test func savesEveryPhotoOnce() async throws {
        let count = PHAsset.fetchAssets(with: nil).count
        let access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        try #require(access == .authorized)
        try #require(count > 0)

        let store = MemoryStore()
        let engine = makeEngine(store)
        engine.start()
        await engine.waitUntilFinished()

        guard case .finished = engine.status else {
            Issue.record("Unexpected status: \(engine.status)")
            return
        }
        #expect(engine.failures.isEmpty)
        #expect(engine.backedUp.count == count)
        let names = await store.originals
        #expect(names.count >= count)
        #expect(Set(names).count == names.count)
        #expect(await store.isIntact)

        // A second engine reads the history from disk, like the app after a restart.
        let restarted = makeEngine(store)
        restarted.start()
        await restarted.waitUntilFinished()
        #expect(restarted.pendingCount == 0)
        #expect(await store.originals.count == names.count)
    }

    /// What someone sees after emptying their iPhone: every photo, read back from the server.
    @Test func showsSavedPhotosWithoutTheIPhone() async throws {
        let store = MemoryStore()
        let engine = makeEngine(store)
        engine.start()
        await engine.waitUntilFinished()

        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let remote = RemoteLibrary(
            directory: folder.appending(path: "support"), cacheDirectory: folder.appending(path: "cache"),
            makeStore: { store })
        await remote.refresh()
        #expect(remote.message == nil)

        let assets = PHAsset.fetchAssets(with: PhotoTimeline.fetchOptions)
        try #require(assets.count > 0)
        #expect(remote.photos.count == assets.count)

        let empty = await PhotoTimeline.make(assets: PHFetchResult<PHAsset>(), remote: remote.photos)
        #expect(empty.count == assets.count)
        #expect(empty.months.map(\.range.count).reduce(0, +) == assets.count)
        for photo in remote.photos {
            let thumbnail = try #require(await remote.thumbnail(for: photo))
            #expect(min(thumbnail.size.width, thumbnail.size.height) > 100)
            let original = try await remote.original(of: photo)
            #expect(CGImageSourceCreateWithURL(original as CFURL, nil) != nil)
        }

        // While the photos are still on the iPhone, they must not appear twice.
        let full = await PhotoTimeline.make(assets: assets, remote: remote.photos)
        #expect(full.count == assets.count)
    }

    @Test func stopsWhenStorageIsFull() async {
        let engine = makeEngine(MemoryStore(failingWith: .storageFull))
        engine.start()
        await engine.waitUntilFinished()
        #expect(engine.status == .stopped(message: RemoteStoreError.storageFull.localizedDescription))
        #expect(engine.backedUp.isEmpty)
    }

    @Test func givesUpAfterRepeatedFailuresOrReportsThem() async {
        let engine = makeEngine(MemoryStore(failingWith: .server(status: 500)))
        engine.start()
        await engine.waitUntilFinished()
        #expect(!engine.failures.isEmpty)
        #expect(engine.backedUp.isEmpty)
    }
}
