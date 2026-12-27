import Foundation
import Testing

@testable import PiypCore

@Suite struct PhotoCollectionsTests {
    private let server = FakeWebDAVServer()
    private let store: WebDAVStore
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    init() {
        store = Self.makeStore(server)
    }

    private static func makeStore(_ server: FakeWebDAVServer) -> WebDAVStore {
        WebDAVStore(
            client: WebDAVClient(
                account: WebDAVAccount(serverURL: URL(string: "https://dav.example.com/")!, username: "alex@example.com"),
                password: "secret", transport: server),
            folder: ["Private", "Piyp"], backoff: Backoff(maximumAttempts: 3) { _ in })
    }

    private func photo(_ n: Int) -> PhotoReference {
        PhotoReference(id: "photo-\(n)", date: start, width: 40, height: 30)
    }

    private func files() async throws -> [String] {
        try await store.contents(of: .backup(["_collections"])).map(\.name)
    }

    /// An iPhone: what it shows, and what it has read.
    private struct Phone {
        var collections = PhotoCollections()
        var known = RemoteCollections.Known()

        mutating func sync(with store: WebDAVStore) async throws {
            known = try await RemoteCollections(store: store).sync(collections, known: known)
            collections.merge(known.content)
        }
    }

    @Test func addsAndRemovesPhotos() {
        var collections = PhotoCollections()
        let id = collections.createAlbum(named: "Vacances", with: [photo(1), photo(2)])
        collections.setPhotos([photo(1)], areIn: false, album: id)
        collections.renameAlbum(id, to: "Été")
        #expect(collections.albums.map(\.name) == ["Été"])
        #expect(collections.albums[0].photos == [photo(2)])

        collections.setFavorite(["photo-1"], true)
        #expect(collections.favoriteIdentifiers == ["photo-1"])
        collections.setFavorite(["photo-1"], false)
        #expect(collections.favoriteIdentifiers.isEmpty)
        #expect(collections.isFavorite("photo-1") == false)
        #expect(collections.isFavorite("photo-2") == nil)
    }

    @Test func mergesInAnyOrder() {
        var first = PhotoCollections()
        let shared = first.createAlbum(named: "A", with: [photo(1), photo(2)], at: start)
        let deleted = first.createAlbum(named: "B", with: [photo(1)], at: start)
        var second = first

        first.setPhotos([photo(1)], areIn: false, album: shared, at: start + 10)
        first.renameAlbum(shared, to: "First", at: start + 10)
        first.deleteAlbum(deleted)
        first.setFavorite(["photo-1"], true, at: start + 10)
        second.setPhotos([photo(3)], areIn: true, album: shared, at: start + 5)
        second.renameAlbum(shared, to: "Second", at: start + 20)
        second.setPhotos([photo(4)], areIn: true, album: deleted, at: start + 30)
        second.setFavorite(["photo-1"], true, at: start + 5)
        second.setFavorite(["photo-1"], false, at: start + 20)

        var one = first, other = second
        one.merge(second)
        other.merge(first)
        #expect(one == other)
        #expect(one.albums.map(\.name) == ["Second"])
        #expect(Set(one.albums[0].photos.map(\.id)) == ["photo-2", "photo-3"])
        #expect(one.favoriteIdentifiers.isEmpty)

        // What is new is enough to catch up.
        var late = first
        late.merge(one.changes(since: first))
        #expect(late == one)
        #expect(one.changes(since: one).isEmpty)
    }

    /// The change was made after the other one was seen, whatever the clock says.
    @Test func aLaterChangeWinsDespiteASlowClock() {
        var collections = PhotoCollections()
        let id = collections.createAlbum(named: "A", with: [photo(1)], at: start + 1000)
        var other = collections
        other.setPhotos([photo(1)], areIn: false, album: id, at: start)
        other.renameAlbum(id, to: "B", at: start)
        collections.merge(other)
        #expect(collections.albums[0].photos.isEmpty)
        #expect(collections.albums[0].name == "B")
    }

    @Test func twoIPhonesAgree() async throws {
        var one = Phone(), two = Phone()
        let id = one.collections.createAlbum(named: "Chats", with: [photo(1)])
        try await one.sync(with: store)
        try await two.sync(with: store)
        #expect(two.collections == one.collections)

        one.collections.setPhotos([photo(2)], areIn: true, album: id)
        two.collections.setPhotos([photo(3)], areIn: true, album: id)
        #expect(two.known.lacks(two.collections))
        try await one.sync(with: store)
        try await two.sync(with: store)
        try await one.sync(with: store)
        #expect(!two.known.lacks(two.collections))
        #expect(two.collections == one.collections)
        #expect(Set(one.collections.albums[0].photos.map(\.id)) == ["photo-1", "photo-2", "photo-3"])
    }

    @Test func costsOneListingWhenNothingIsNew() async throws {
        var phone = Phone()
        try await phone.sync(with: store)
        #expect(try await files().isEmpty)
        _ = phone.collections.createAlbum(named: "A")
        try await phone.sync(with: store)
        await server.resetCounters()
        try await phone.sync(with: store)
        #expect(await server.requests.count == 1)
    }

    @Test func replacesTheFilesOnceThereAreTooMany() async throws {
        var phone = Phone(), late = Phone()
        let id = phone.collections.createAlbum(named: "A")
        for n in 0..<RemoteCollections.maximumFileCount {
            phone.collections.setPhotos([photo(n)], areIn: true, album: id)
            try await phone.sync(with: store)
            if n == 5 { try await late.sync(with: store) }
        }
        #expect(try await files().count == RemoteCollections.maximumFileCount)
        phone.collections.setPhotos([photo(1)], areIn: false, album: id)
        try await phone.sync(with: store)
        #expect(try await files().count == 1)

        // One that had read the old files, and one that knows nothing.
        try await late.sync(with: store)
        #expect(late.collections == phone.collections)
        var new = Phone()
        try await new.sync(with: store)
        #expect(new.collections == phone.collections)
        #expect(try await files().count == 1)
    }

    @Test func sendsEverythingAgainWhenTheServerHasLostIt() async throws {
        var phone = Phone()
        _ = phone.collections.createAlbum(named: "A", with: [photo(1)])
        try await phone.sync(with: store)
        await server.removeFolder("/Private/Piyp/_collections")
        // The app makes a new store each time. This one would take the folder for granted.
        let store = Self.makeStore(server)
        try await phone.sync(with: store)
        var new = Phone()
        try await new.sync(with: store)
        #expect(new.collections == phone.collections)
        #expect(new.collections.albums.count == 1)
    }

    @Test func leavesFilesFromANewerVersionAlone() async throws {
        await server.place(Data(#"{"version": 2}"#.utf8), at: "/Private/Piyp/_collections/9-new.json")
        var phone = Phone()
        let id = phone.collections.createAlbum(named: "A")
        for n in 0...RemoteCollections.maximumFileCount {
            phone.collections.setPhotos([photo(n)], areIn: true, album: id)
            try await phone.sync(with: store)
        }
        #expect(try await files().contains("9-new.json"))
    }

    @Test func onlyRemovesItsOwnFiles() async throws {
        for path in [
            RemotePath.server(["_collections", "a.json"]), .backup(["_collections"]), .backup(["2026", "a.json"]),
            .backup(["_collections", "..", "a.json"]), .backup(["_collections", "a.jpg"]),
        ] {
            await #expect(throws: RemoteStoreError.accessDenied) { try await store.remove(path) }
        }
    }

    @Test func readsAnIndexWithoutTraits() throws {
        let old = #"{"id":"a","kind":"photo","width":1,"height":1,"duration":0,"files":[]}"#
        let photo = try JSONDecoder().decode(RemotePhoto.self, from: Data(old.utf8))
        #expect(!photo.has(.selfie))
        let new = RemotePhoto(
            id: "a", date: nil, kind: .photo, width: 1, height: 1, duration: 0, latitude: nil, longitude: nil,
            files: [], traits: [.selfie])
        #expect(try JSONDecoder().decode(RemotePhoto.self, from: JSONEncoder().encode(new)).has(.selfie))
    }
}
