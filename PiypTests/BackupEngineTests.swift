import AVFoundation
import CryptoKit
import Foundation
import ImageIO
import Photos
import PiypCore
import Testing
import UIKit

@testable import Piyp

/// A server in memory, which checks each photo against the hash in its name.
actor MemoryStore: RemoteStore {
    nonisolated let destinationID = "test-\(UUID().uuidString)"
    nonisolated let backupFolder = ["Piyp"]
    /// By path from the top of the server.
    private(set) var files: [String: Data] = [:]
    private(set) var isIntact = true
    private var error: RemoteStoreError?
    private var uploadsBeforeNetworkLoss: Int?

    init(failingWith error: RemoteStoreError? = nil) {
        self.error = error
    }

    func fail(with error: RemoteStoreError?) { self.error = error }
    /// The network drops once, after this number of uploads.
    func loseNetwork(after count: Int) { uploadsBeforeNetworkLoss = count }

    /// Paths of the originals, without the index.
    var originals: [String] { files.keys.filter { $0.hasPrefix("Piyp/") && !$0.hasPrefix("Piyp/_") } }

    func place(_ data: Data, at path: String) { files[path] = data }
    func lose(_ path: String) { files[path] = nil }

    private func key(_ path: RemotePath) -> String {
        ((path.base == .backup ? backupFolder : []) + path.components).joined(separator: "/")
    }

    func prepare() {}

    func upload(_ file: BackupFile, progress: @escaping @Sendable (Int64) -> Void) throws -> UploadOutcome {
        if let error { throw error }
        if let count = uploadsBeforeNetworkLoss {
            uploadsBeforeNetworkLoss = count > 0 ? count - 1 : nil
            if count == 0 { throw URLError(.notConnectedToInternet) }
        }
        let path = key(.backup(file.folder + [file.name]))
        guard files[path] == nil else { return .alreadyPresent }
        let data = try Data(contentsOf: file.localURL)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        if file.folder.first?.hasPrefix("_") != true, !file.name.contains(hash.prefix(12)) { isIntact = false }
        if Int64(data.count) != file.size { isIntact = false }
        files[path] = data
        progress(file.size)
        return .uploaded
    }

    func contents(of folder: RemotePath) -> [RemoteEntry] {
        let prefix = key(folder) + "/"
        var entries: [String: RemoteEntry] = [:]
        for (path, data) in files where path.hasPrefix(prefix) {
            let rest = path.dropFirst(prefix.count).split(separator: "/")
            let name = String(rest[0])
            entries[name] = RemoteEntry(
                name: name, isFolder: rest.count > 1, size: rest.count > 1 ? nil : Int64(data.count), modified: .now)
        }
        return Array(entries.values)
    }

    func read(_ path: RemotePath, range: Range<Int64>?) throws -> Data {
        guard let data = files[key(path)] else { throw RemoteStoreError.server(status: 404) }
        return range.map { data.subdata(in: Int($0.lowerBound)..<Int($0.upperBound)) } ?? data
    }

    func supportsPartialReads(of path: RemotePath) -> Bool { true }

    func entry(at path: RemotePath) -> RemoteEntry? {
        let parent = path.components.dropLast()
        return contents(of: path.base == .backup ? .backup(Array(parent)) : .server(Array(parent)))
            .first { $0.name == path.name }
    }

    func move(_ source: RemotePath, to destination: RemotePath) throws {
        if let error = moveError { throw error }
        guard let data = files[key(source)] else { throw RemoteStoreError.server(status: 404) }
        guard files[key(destination)] == nil else { throw RemoteStoreError.fileExists(name: destination.name) }
        files[key(source)] = nil
        files[key(destination)] = data
    }

    func remove(_ path: RemotePath) throws {
        guard path.isRemovable else { throw RemoteStoreError.accessDenied }
        files = files.filter { $0.key != key(path) && !$0.key.hasPrefix(key(path) + "/") }
    }

    private var moveError: RemoteStoreError?
    func failMoves(with error: RemoteStoreError?) { moveError = error }

    private(set) var downloadCount = 0

    func download(_ path: RemotePath, to destination: URL) throws {
        downloadCount += 1
        try read(path, range: nil).write(to: destination)
    }
}

@MainActor
private final class Counter {
    var value = 0
}

/// Answers the confirmation of iOS.
@MainActor
private final class Person {
    var refuses = true
    var deleted: [[String]] = []
}

/// Runs the engine on the photo library of the simulator, filled by `Scripts/make-sample-photos.swift`.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(2)))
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

    @Test func reportsPhotosThatCouldNotBeSaved() async {
        let engine = makeEngine(MemoryStore(failingWith: .server(status: 500)))
        engine.start()
        await engine.waitUntilFinished()
        #expect(!engine.failures.isEmpty)
        #expect(engine.backedUp.isEmpty)
    }

    @Test func goesOnAfterANetworkLoss() async throws {
        let store = MemoryStore()
        await store.loseNetwork(after: 2)
        let losses = Counter()
        let engine = BackupEngine(
            ledgerURL: ledgerURL, options: { .init(includesVideos: true, allowsCellular: true) },
            waitForNetwork: { _ in
                losses.value += 1
                return true
            },
            makeStore: { store })
        engine.start()
        await engine.waitUntilFinished()
        #expect(losses.value == 1)
        #expect(engine.isSuccessful)
        #expect(engine.backedUp.count == PHAsset.fetchAssets(with: nil).count)
        #expect(await store.isIntact)

        // Still known after a restart.
        let restarted = makeEngine(store)
        await restarted.loadHistory()
        #expect(restarted.lastRun?.completed != nil)
        #expect(restarted.lastRun?.problem == nil)
    }

    @Test func saysWhatRemainsWhenTheNetworkDoesNotComeBack() async throws {
        let store = MemoryStore()
        await store.loseNetwork(after: 0)
        let engine = BackupEngine(
            ledgerURL: ledgerURL, options: { .init(includesVideos: true, allowsCellular: true) },
            waitForNetwork: { _ in false }, makeStore: { store })
        engine.startByItself()
        await engine.waitUntilFinished()
        #expect(engine.status == .idle)
        #expect(engine.lastRun?.completed == nil)
        #expect(engine.lastRun?.problem != nil)
    }

    @Test func countsTheAttemptsThatFailed() async throws {
        let store = MemoryStore(failingWith: .server(status: 500))
        let engine = makeEngine(store)
        engine.start()
        await engine.waitUntilFinished()
        let ledger = try BackupLedger(url: ledgerURL)
        #expect(try await !ledger.attempts(destination: store.destinationID).isEmpty)
        #expect(engine.lastRun?.problem != nil)

        await store.fail(with: nil)
        engine.start()
        await engine.waitUntilFinished()
        #expect(engine.isSuccessful)
        #expect(try await ledger.attempts(destination: store.destinationID).isEmpty)
        #expect(engine.lastRun?.problem == nil)
    }

    @Test func doesNotStartByItselfOncePaused() async {
        let engine = makeEngine(MemoryStore())
        engine.startByItself()
        #expect(engine.isRunningByItself)
        engine.pause()
        await engine.waitUntilFinished()
        engine.startByItself()
        #expect(!engine.isRunning)
    }

    /// A backup that nobody asked for must not refuse what the person asks for.
    @Test func makesWayForADeletion() async throws {
        let store = MemoryStore()
        let first = makeEngine(store)
        first.start()
        await first.waitUntilFinished()
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let remote = RemoteLibrary(
            directory: folder.appending(path: "support"), cacheDirectory: folder.appending(path: "cache"),
            makeStore: { store })
        let engine = makeEngine(store)
        remote.backup = engine
        await remote.refresh()
        let photo = try #require(remote.photos.first)

        engine.startByItself()
        #expect(engine.isRunningByItself)
        try await remote.delete(photo)
        #expect(engine.isRunningByItself)
        await engine.waitUntilFinished()
        #expect(engine.isSuccessful)
        try await remote.loadTrash()
        #expect(remote.trash.map(\.photo.id) == [photo.id])
    }

    @Test func showsTheServerWithoutAccessToTheIPhone() async throws {
        let library = PhotoLibrary(status: { .denied })
        let photo = RemotePhoto(
            id: "file:a.jpg", date: .now, kind: .photo, width: 400, height: 300, duration: 0,
            latitude: nil, longitude: nil, files: [])
        await library.show(remote: [photo])
        await library.start()
        #expect(library.access == .denied)
        #expect(!library.isLoading)
        #expect(library.timeline.count == 1)
    }

    /// Photos put on the server by another app: shown at once, read once, and never sent again.
    @Test func handlesPhotosThatWereAlreadyOnTheServer() async throws {
        let store = MemoryStore()
        let assets = PHAsset.fetchAssets(with: .image, options: PhotoTimeline.fetchOptions)
        try #require(assets.count > 0)
        let asset = assets.object(at: 0)
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let copy = try await AssetExporter.exportCurrentVersion(of: asset, to: folder)
        await store.place(try Data(contentsOf: copy), at: "Photos/2020/a.\(copy.pathExtension)")
        await store.place(try await Self.makeVideo(), at: "Photos/clip.mov")

        func makeRemote(_ name: String) -> RemoteLibrary {
            RemoteLibrary(
                directory: folder.appending(path: "\(name)-support"),
                cacheDirectory: folder.appending(path: "\(name)-cache"),
                sourceFolders: { [.server(["Photos"])] }, makeStore: { store })
        }
        let remote = makeRemote("first")
        await remote.refresh()
        #expect(remote.photos.count == 2)
        #expect(remote.unreadCount == 2)

        remote.start()
        await remote.waitUntilFinished()
        #expect(remote.isSuccessful)
        #expect(remote.unreadCount == 0)
        let photo = try #require(remote.photos.first { $0.kind == .photo })
        #expect(photo.width == asset.pixelWidth && photo.height == asset.pixelHeight)
        #expect(abs(try #require(photo.date).timeIntervalSince(try #require(asset.creationDate))) < 1)
        let video = try #require(remote.photos.first { $0.kind == .video })
        #expect(video.width == 320 && video.duration > 0.5)

        // After a reinstall, thumbnails come from the index and nothing is downloaded again.
        let downloads = await store.downloadCount
        let reinstalled = makeRemote("second")
        await reinstalled.refresh()
        #expect(reinstalled.unreadCount == 0)
        for photo in reinstalled.photos { #expect(await reinstalled.thumbnail(for: photo) != nil) }
        #expect(await store.downloadCount == downloads)

        // The backup recognises the photo and only sends the others.
        let engine = BackupEngine(
            ledgerURL: ledgerURL, options: { .init(includesVideos: false, allowsCellular: true) },
            existingFiles: { try await remote.existingFiles() }, makeStore: { store })
        engine.start()
        await engine.waitUntilFinished()
        #expect(engine.isSuccessful)
        #expect(engine.backedUp.count == assets.count)
        #expect(await store.originals.count == assets.count - 1)

        await remote.refresh()
        #expect(remote.photos.count == assets.count + 1)
    }

    /// A photo saved from this iPhone, then one that another app put on the server.
    @Test func deletesFromTheServerAndRestores() async throws {
        let store = MemoryStore()
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let sample = try #require(PHAsset.fetchAssets(with: .image, options: PhotoTimeline.fetchOptions).firstObject)
        let copy = try await AssetExporter.exportCurrentVersion(of: sample, to: folder)
        let engine = makeEngine(store)
        engine.start()
        await engine.waitUntilFinished()
        // Added after the backup, which would otherwise recognise it.
        await store.place(try Data(contentsOf: copy), at: "Photos/a.\(copy.pathExtension)")

        let remote = RemoteLibrary(
            directory: folder.appending(path: "support"), cacheDirectory: folder.appending(path: "cache"),
            sourceFolders: { [.server(["Photos"])] }, makeStore: { store })
        remote.backup = engine
        await remote.refresh()
        let before = await store.files
        let all = remote.photos
        let saved = try #require(all.first { $0.id == sample.localIdentifier })
        let existing = try #require(all.first { $0.isExisting })

        await store.failMoves(with: .accessDenied)
        await #expect(throws: RemoteStoreError.accessDenied) { try await remote.delete(existing) }
        #expect(remote.photos.contains { $0.id == existing.id })
        await store.failMoves(with: nil)

        try await remote.delete(saved)
        try await remote.delete(existing)
        #expect(remote.photos.count == all.count - 2)
        // The photo is still on this iPhone, and must not look safe any more.
        #expect(engine.backedUp[saved.id] == nil)
        await remote.refresh(rescans: true)
        #expect(remote.photos.count == all.count - 2)

        try await remote.loadTrash()
        #expect(remote.trash.map(\.photo.id) == [existing.id, saved.id])
        #expect(remote.trash.last?.thumbnail != nil)
        for item in remote.trash { try await remote.restore(item) }
        #expect(Set(remote.photos.map(\.id)) == Set(all.map(\.id)))
        #expect(await remote.thumbnail(for: saved) != nil)
        let after = await store.files
        for (path, data) in before { #expect(after[path] == data) }

        try await remote.delete(saved)
        try await remote.loadTrash()
        try await remote.deleteForGood(try #require(remote.trash.first))
        #expect(remote.trash.isEmpty)
        #expect(await store.files.keys.allSatisfy { !$0.hasPrefix("Piyp/_trash/") })
        #expect(await store.originals.count == engine.backedUp.count)
    }

    /// Everything but the deletion itself, which iOS only does once the person has agreed.
    @Test func freesOnlyThePhotosWhoseCopyIsIdentical() async throws {
        let store = MemoryStore()
        let engine = makeEngine(store)
        engine.start()
        await engine.waitUntilFinished()
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let remote = RemoteLibrary(
            directory: folder.appending(path: "support"), cacheDirectory: folder.appending(path: "cache"),
            makeStore: { store })
        await remote.refresh()

        let person = Person()
        let space = SpaceSaver(backup: engine, remote: remote, makeStore: { store }) { assets in
            if person.refuses { throw PHPhotosError(.userCancelled) }
            person.deleted.append(assets.map(\.localIdentifier))
        }
        space.keptPeriod = .nothing
        await space.findCandidates()
        let count = space.candidateCount
        try #require(count > 3)
        #expect(space.readyCount == 0)
        await space.deleteVerified()
        #expect(person.deleted.isEmpty)

        // One copy with another content of the same size, and one that is gone.
        let copies = remote.photos.filter { $0.files.count == 1 }
        try #require(copies.count > 3)
        let (damaged, missing, lateLoss) = (copies[0], copies[1], copies[2])
        func path(_ photo: RemotePhoto) -> String { "Piyp/" + photo.files[0].path.components.joined(separator: "/") }
        var data = try #require(await store.files[path(damaged)])
        data[data.count / 2] ^= 1
        await store.place(data, at: path(damaged))
        await store.lose(path(missing))

        space.start()
        await space.waitUntilFinished()
        #expect(space.isSuccessful)
        #expect(space.message == nil)
        #expect(Set(space.failures.map(\.id)) == [damaged.id, missing.id])
        #expect(space.readyCount == count - 2)
        #expect(space.readySize > 0)
        // The next backup sends it again.
        #expect(engine.backedUp[missing.id] == nil)

        await space.deleteVerified()
        #expect(space.freed == nil && space.message == nil)
        #expect(space.readyCount == count - 2)

        // Lost between the verification and the deletion.
        await store.lose(path(lateLoss))
        person.refuses = false
        await space.deleteVerified()
        #expect(person.deleted.count == 1)
        #expect(person.deleted.first?.count == count - 3)
        #expect(Set(person.deleted.first ?? []).isDisjoint(with: [damaged.id, missing.id, lateLoss.id]))
        #expect(space.freed?.count == count - 3)
    }

    /// One second of a grey picture, 320 by 240.
    private static func makeVideo() async throws -> Data {
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 240])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        try #require(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<10 {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 320, 240, kCVPixelFormatType_32BGRA, nil, &buffer)
            let pixels = try #require(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            memset(CVPixelBufferGetBaseAddress(pixels), 128, CVPixelBufferGetDataSize(pixels))
            CVPixelBufferUnlockBaseAddress(pixels, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10))
        }
        input.markAsFinished()
        await writer.finishWriting()
        return try Data(contentsOf: url)
    }
}
