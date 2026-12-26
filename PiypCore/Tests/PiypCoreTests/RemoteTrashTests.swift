import Foundation
import Testing

@testable import PiypCore

@Suite struct RemoteTrashTests {
    private let server = FakeWebDAVServer()
    private let store: WebDAVStore
    private let trash: RemoteTrash

    init() {
        store = WebDAVStore(
            client: WebDAVClient(
                account: WebDAVAccount(serverURL: URL(string: "https://dav.example.com/")!, username: "alex@example.com"),
                password: "secret", transport: server),
            folder: ["Private", "Piyp"], backoff: Backoff(maximumAttempts: 3) { _ in })
        trash = RemoteTrash(store: store)
    }

    private static let heic = RemotePath.server(["Private", "Été", "IMG 1.HEIC"])
    private static let mov = RemotePath.server(["Private", "Été", "IMG 1.MOV"])
    private let files = ["/Private/Été/IMG 1.HEIC": Data("photo".utf8), "/Private/Été/IMG 1.MOV": Data("video".utf8)]

    /// A Live Photo that Piyp did not send.
    private func placeExisting() async -> RemoteCatalog.NewPhoto {
        for (path, data) in files { await server.place(data, at: path) }
        return RemoteCatalog.NewPhoto(
            photo: photo("file:Private/Été/IMG 1.HEIC", [(.original, Self.heic), (.pairedVideo, Self.mov)]),
            thumbnail: Data("thumbnail".utf8))
    }

    /// A photo saved by Piyp, and listed in its index.
    private func placeSaved(_ id: String = "saved") async throws -> RemoteCatalog.NewPhoto {
        await server.place(Data("saved".utf8), at: "/Private/Piyp/2026/12/a_1234.heic")
        let saved = RemoteCatalog.NewPhoto(
            photo: photo(id, [(.original, .backup(["2026", "12", "a_1234.heic"]))]), thumbnail: Data("thumbnail".utf8))
        try await RemoteCatalog.publish([saved], to: store)
        return saved
    }

    private func photo(_ id: String, _ files: [(RemotePhoto.File.Role, RemotePath)]) -> RemotePhoto {
        RemotePhoto(
            id: id, date: Date(timeIntervalSinceReferenceDate: 0), kind: .photo, width: 10, height: 10, duration: 0,
            latitude: nil, longitude: nil, files: files.map { .init(role: $0.0, path: $0.1, size: 5) })
    }

    private func catalog() async throws -> (RemoteCatalog, [RemotePhoto]) {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let catalog = try RemoteCatalog(
            store: store, indexDirectory: directory.appending(path: "index"),
            thumbnailDirectory: directory.appending(path: "thumbnails"))
        return (catalog, try await catalog.sync())
    }

    /// Everything outside of the folder of Piyp.
    private func otherFiles() async -> [String: Data] {
        await server.files.filter { !$0.key.hasPrefix("/Private/Piyp/") }
    }

    private func trashedFiles() async -> [String] {
        await server.files.keys.filter { $0.hasPrefix("/Private/Piyp/_trash/") }
    }

    @Test func movesAndRestoresAPhotoWithAllItsFiles() async throws {
        try await trash.add([placeExisting()])
        #expect(await otherFiles().isEmpty)
        #expect(await trashedFiles().count == 3)
        #expect(await server.count("DELETE") == 0)

        let item = try #require(try await trash.items().first)
        #expect(item.size == 10)
        #expect(item.thumbnail == Data("thumbnail".utf8))
        try await trash.restore(item)
        #expect(await otherFiles() == files)
        #expect(await trashedFiles().isEmpty)
        #expect(try await trash.items().isEmpty)
    }

    @Test func removesASavedPhotoFromTheIndexAndPutsItBack() async throws {
        let saved = try await placeSaved()
        try await trash.add([saved])
        let (emptied, photos) = try await catalog()
        #expect(photos.isEmpty)
        #expect(await emptied.contains("saved") == false)

        try await Task.sleep(for: .milliseconds(5))
        try await trash.restore(try #require(try await trash.items().first))
        let (restored, all) = try await catalog()
        #expect(all == [saved.photo])
        #expect(try await restored.thumbnail(for: "saved") == saved.thumbnail)
        #expect(await server.files["/Private/Piyp/2026/12/a_1234.heic"] == Data("saved".utf8))
    }

    @Test func withdrawsEveryEntryThatUsesTheSameFile() async throws {
        let old = try await placeSaved("old iPhone")
        let new = try await placeSaved("new iPhone")
        #expect(old.photo.sharesFile(with: new.photo))
        try await trash.add([new, old])
        #expect(try await catalog().1.isEmpty)
        #expect(await trashedFiles().count == 2)
        try await Task.sleep(for: .milliseconds(5))
        try await trash.restore(try #require(try await trash.items().first))
        #expect(try await catalog().1.count == 2)
    }

    @Test func putsEverythingBackWhenTheServerRefuses() async throws {
        let existing = await placeExisting()
        await server.refuseMoves(from: Self.mov.name)
        await #expect(throws: RemoteStoreError.accessDenied) { try await trash.add([existing]) }
        #expect(await otherFiles() == files)
        #expect(await trashedFiles().isEmpty)
    }

    @Test func survivesAnswersThatAreLost() async throws {
        let existing = await placeExisting()
        for _ in 0..<3 {
            await server.inject(.lostResponse, on: "MOVE")
            await server.inject(.lostResponse, on: "DELETE")
        }
        try await trash.add([existing])
        #expect(await otherFiles().isEmpty)
        for _ in 0..<2 { await server.inject(.lostResponse, on: "MOVE") }
        try await trash.restore(try #require(try await trash.items().first))
        #expect(await otherFiles() == files)
        #expect(await trashedFiles().isEmpty)
    }

    /// Both files get the same new name, so that they still make a Live Photo.
    @Test func neverReplacesAFileWhenRestoring() async throws {
        try await trash.add([placeExisting()])
        await server.place(Data("other".utf8), at: "/Private/Été/IMG 1.HEIC")
        let item = try #require(try await trash.items().first)
        try await trash.restore(item)
        let stem = "/Private/Été/IMG 1 \(item.id.suffix(8))"
        #expect(
            await otherFiles() == [
                "/Private/Été/IMG 1.HEIC": Data("other".utf8),
                "\(stem).HEIC": Data("photo".utf8), "\(stem).MOV": Data("video".utf8),
            ])
        let photos = try await catalog().1
        #expect(photos.map(\.id) == ["file:\(stem.dropFirst()).HEIC"])
        #expect(photos.first?.files.count == 2)
    }

    @Test func recreatesAFolderThatIsGone() async throws {
        try await trash.add([placeExisting()])
        await server.removeFolder("/Private/Été")
        try await trash.restore(try #require(try await trash.items().first))
        #expect(await otherFiles() == files)
    }

    @Test func forgetsAPhotoAlreadyDeletedElsewhere() async throws {
        let saved = try await placeSaved()
        await server.removeFolder("/Private/Piyp/2026")
        try await trash.add([saved])
        #expect(try await catalog().1.isEmpty)
        #expect(try await trash.items().isEmpty)
    }

    @Test func deletesForGoodOnlyWhatIsInTheTrash() async throws {
        let existing = await placeExisting()
        let saved = try await placeSaved()
        try await trash.add([existing])
        try await trash.add([saved])
        // Sent again from the iPhone, while the first copy waits in the trash.
        _ = try await placeSaved()
        for item in try await trash.items() { try await trash.delete(item) }
        #expect(await trashedFiles().isEmpty)
        #expect(await server.files["/Private/Piyp/2026/12/a_1234.heic"] == Data("saved".utf8))
        for path in [Self.heic, .backup(["_trash"]), .backup(["2026", "12"]), .backup(["_trash", "..", "2026"]), .backup([])] {
            await #expect(throws: RemoteStoreError.accessDenied) { try await store.remove(path) }
        }
    }

    @Test func failsToRestoreWhatIsGone() async throws {
        try await trash.add([placeExisting()])
        let item = try #require(try await trash.items().first)
        try await store.remove(item.folder)
        await #expect(throws: RemoteStoreError.missingFile) { try await trash.restore(item) }
    }

    @Test func readsKnownItemsOnce() async throws {
        try await trash.add([placeExisting()])
        let items = try await trash.items()
        await server.resetCounters()
        #expect(try await trash.items(known: items).count == 1)
        #expect(await server.count("GET") == 0)
    }

    @Test func itsFolderIsRecognisedAfterAReinstall() async throws {
        try await trash.add([placeExisting()])
        try await store.adopt()
    }
}
