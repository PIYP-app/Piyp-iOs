import Foundation
import Testing

@testable import PiypCore

@Suite struct RemoteCatalogTests {
    private let server = FakeWebDAVServer()
    private let store: WebDAVStore

    init() {
        let url = URL(string: "https://dav.example.com/")!
        store = WebDAVStore(
            client: WebDAVClient(
                account: WebDAVAccount(serverURL: url, username: "alex@example.com"),
                password: "secret", transport: server),
            folder: ["Private", "Piyp"], backoff: Backoff(maximumAttempts: 3) { _ in })
    }

    private func makeCatalog(in directory: URL = .temporaryDirectory.appending(path: UUID().uuidString)) throws
        -> RemoteCatalog
    {
        try RemoteCatalog(
            store: store, indexDirectory: directory.appending(path: "index"),
            thumbnailDirectory: directory.appending(path: "thumbnails"))
    }

    /// Photo number `n` was taken at second `n`, and its thumbnail is 100 bytes long.
    private func photo(_ n: Int, width: Int = 10, hasThumbnail: Bool = true) -> RemoteCatalog.NewPhoto {
        RemoteCatalog.NewPhoto(
            photo: RemotePhoto(
                id: "photo-\(n)", date: Date(timeIntervalSinceReferenceDate: Double(n)), kind: .photo,
                width: width, height: 10, duration: 0, latitude: nil, longitude: nil,
                files: [.init(role: .original, path: .backup(["2026", "12", "\(n).heic"]), size: 1)]),
            thumbnail: hasThumbnail ? thumbnail(n) : nil)
    }

    private func thumbnail(_ n: Int) -> Data { Data(repeating: UInt8(n), count: 100) }

    @Test func listsPhotosNewestFirst() async throws {
        try await RemoteCatalog.publish([photo(2), photo(1)], to: store)
        try await RemoteCatalog.publish([photo(3)], to: store)
        #expect(try await makeCatalog().sync().map(\.id) == ["photo-3", "photo-2", "photo-1"])
    }

    @Test func isEmptyBeforeTheFirstBackup() async throws {
        #expect(try await makeCatalog().sync().isEmpty)
    }

    @Test func connectingDoesNotReadThumbnails() async throws {
        try await RemoteCatalog.publish((0..<128).reversed().map { photo($0) }, to: store)
        await server.resetCounters()
        _ = try await makeCatalog().sync()
        #expect(await server.requests.filter { $0.hasPrefix("GET") && $0.hasSuffix(".thumbs") }.isEmpty)
        #expect(await server.count("GET") == 1)
    }

    @Test func readsAScreenOfThumbnailsInOneRequest() async throws {
        try await RemoteCatalog.publish((0..<128).reversed().map { photo($0) }, to: store)
        let catalog = try makeCatalog()
        _ = try await catalog.sync()
        await server.resetCounters()

        try await withThrowingTaskGroup(of: Bool.self) { group in
            for n in 100..<125 {
                group.addTask { try await catalog.thumbnail(for: "photo-\(n)") == thumbnail(n) }
            }
            for try await isRight in group { #expect(isRight) }
        }
        #expect(await server.count("GET") == 1)
        #expect(await server.bytesRead == 32 * 100)
    }

    @Test func keepsWhatItHasRead() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try await RemoteCatalog.publish([photo(1)], to: store)
        let first = try makeCatalog(in: directory)
        _ = try await first.sync()
        _ = try await first.thumbnail(for: "photo-1")
        await server.resetCounters()

        // The app after a restart, offline and then online.
        let second = try makeCatalog(in: directory)
        #expect(await second.cachedPhotos().map(\.id) == ["photo-1"])
        #expect(try await second.thumbnail(for: "photo-1") == thumbnail(1))
        #expect(await server.requests.isEmpty)
        _ = try await second.sync()
        #expect(await server.count("GET") == 0)
    }

    @Test func withoutTheNetworkOnlyGivesWhatItHasRead() async throws {
        try await RemoteCatalog.publish((0..<64).reversed().map { photo($0) }, to: store)
        let catalog = try makeCatalog()
        _ = try await catalog.sync()
        _ = try await catalog.thumbnail(for: "photo-63")
        await server.resetCounters()
        #expect(try await catalog.thumbnail(for: "photo-40", usesNetwork: false) == thumbnail(40))
        #expect(try await catalog.thumbnail(for: "photo-10", usesNetwork: false) == nil)
        #expect(await server.count("GET") == 0)
    }

    @Test func worksWithoutRangeSupport() async throws {
        await server.disableRanges()
        try await RemoteCatalog.publish((0..<40).reversed().map { photo($0) }, to: store)
        let catalog = try makeCatalog()
        _ = try await catalog.sync()
        #expect(try await catalog.thumbnail(for: "photo-3") == thumbnail(3))
    }

    @Test func handlesPhotosWithoutThumbnail() async throws {
        try await RemoteCatalog.publish([photo(3, hasThumbnail: false), photo(2), photo(1, hasThumbnail: false)], to: store)
        let catalog = try makeCatalog()
        _ = try await catalog.sync()
        #expect(try await catalog.thumbnail(for: "photo-3") == nil)
        #expect(try await catalog.thumbnail(for: "photo-2") == thumbnail(2))
        #expect(try await catalog.thumbnail(for: "unknown") == nil)
    }

    @Test func anEditedPhotoReplacesItsOlderEntry() async throws {
        try await RemoteCatalog.publish([photo(1, width: 10)], to: store)
        try await Task.sleep(for: .milliseconds(5))
        try await RemoteCatalog.publish([photo(1, width: 5)], to: store)
        #expect(try await makeCatalog().sync().map(\.width) == [5])
    }

    @Test func ignoresAnInterruptedSegment() async throws {
        await server.inject(.status(507), on: "MOVE")
        await #expect(throws: RemoteStoreError.storageFull) {
            try await RemoteCatalog.publish([photo(1)], to: store)
        }
        #expect(try await makeCatalog().sync().isEmpty)
    }
}
