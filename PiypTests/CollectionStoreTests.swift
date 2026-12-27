import Foundation
import Photos
import PiypCore
import Testing

@testable import Piyp

/// Albums and favourites, on photos of the server alone so that the simulator stays as it is.
@MainActor
@Suite(.timeLimit(.minutes(2)))
struct CollectionStoreTests {
    private let server = MemoryStore()

    private func makeStore(on server: MemoryStore?) -> CollectionStore {
        CollectionStore(
            directory: .temporaryDirectory.appending(path: UUID().uuidString), syncDelay: .zero, makeStore: { server })
    }

    private func photo(
        _ id: String, second: Double, kind: RemotePhoto.Kind = .photo, traits: Set<RemotePhoto.Trait> = []
    ) -> RemotePhoto {
        RemotePhoto(
            id: id, date: Date(timeIntervalSince1970: 1_700_000_000 + second), kind: kind, width: 400, height: 300,
            duration: 0, latitude: nil, longitude: nil,
            files: [.init(role: .original, path: .backup(["2026", id]), size: 1)], traits: traits)
    }

    private func timeline(_ photos: [RemotePhoto]) async -> PhotoTimeline {
        await PhotoTimeline.make(assets: PHFetchResult<PHAsset>(), remote: photos)
    }

    private func identifiers(_ source: CollectionStore.Source, in store: CollectionStore) async -> [String] {
        let timeline = await store.photos(of: source)
        return (0..<timeline.count).map { timeline.item(at: $0).id }
    }

    @Test func sortsThePhotos() async {
        let store = makeStore(on: nil)
        let photos = [
            photo("c", second: 3, kind: .video), photo("b", second: 2, traits: [.selfie]), photo("a", second: 1),
        ]
        await store.show(await timeline(photos))
        #expect(await identifiers(.category(.videos), in: store) == ["c"])
        #expect(await identifiers(.category(.selfies), in: store) == ["b"])
        #expect(store.positions(of: .category(.panoramas)).isEmpty)

        store.setFavorite(photos[2], true)
        store.setFavorite(photos[0], true)
        #expect(await identifiers(.favorites, in: store) == ["c", "a"])
        #expect(store.cover(of: .favorites)?.id == "c")
    }

    @Test func findsTrips() async throws {
        let store = makeStore(on: nil)
        func photo(day: Int, latitude: Double) -> RemotePhoto {
            RemotePhoto(
                id: "\(day)", date: Date(timeIntervalSince1970: 1_780_000_000 + Double(day) * 86400), kind: .photo,
                width: 400, height: 300, duration: 0, latitude: latitude, longitude: 2, files: [])
        }
        let home = [1, 2, 3, 4, 20, 21].map { photo(day: $0, latitude: 48) }
        let away = [10, 11, 12].map { photo(day: $0, latitude: 43) }
        await store.show(await timeline((home + away).sorted { $0.date! > $1.date! }))
        let trip = try #require(store.index.trips.first)
        #expect(store.index.trips.count == 1)
        #expect(await identifiers(.trip(trip.id), in: store) == ["12", "11", "10"])
        #expect(trip.coordinate.latitude == 43)
    }

    @Test func copiesTheAlbumsOfTheIPhone() async throws {
        // Without the photos of the iPhone, there is no such album to find: this one is made up.
        let store = makeStore(on: nil)
        await store.show(await timeline([photo("b", second: 2), photo("a", second: 1)]))
        store.copy([PhoneAlbum(id: "x", name: "Chats", positions: [0])])
        store.copy([PhoneAlbum(id: "x", name: "Chats", positions: [0, 1])])
        #expect(store.albums.map(\.name) == ["Chats"])
        #expect(store.albums.map(\.positions) == [[0, 1]])
    }

    @Test func survivesAReinstallation() async throws {
        let photos = [photo("b", second: 2), photo("a", second: 1)]
        let library = await timeline(photos)
        let store = makeStore(on: server)
        await store.show(library)
        let id = store.createAlbum(named: "  Vacances ", with: [library.item(at: 1).reference])
        store.setFavorite(photos[0], true)
        #expect(store.isWaitingForServer)
        await store.sync()
        #expect(!store.isWaitingForServer)
        #expect(store.message == nil)

        let reinstalled = makeStore(on: server)
        await reinstalled.sync()
        await reinstalled.show(library)
        #expect(reinstalled.albums.map(\.name) == ["Vacances"])
        #expect(await identifiers(.album(id), in: reinstalled) == ["a"])
        #expect(await identifiers(.favorites, in: reinstalled) == ["b"])
    }

    @Test func findsAPhotoThatHasAnotherIdentifier() async throws {
        let store = makeStore(on: nil)
        let before = await timeline([photo("old", second: 1)])
        await store.show(before)
        let id = store.createAlbum(named: "A", with: [before.item(at: 0).reference])

        let after = await timeline([photo("other", second: 2), photo("new", second: 1)])
        await store.show(after)
        #expect(await identifiers(.album(id), in: store) == ["new"])
        let reference = after.item(at: 1).reference
        let album = try #require(store.album(id))
        #expect(store.contains([reference], in: album))
        store.remove([reference], from: id)
        #expect(store.positions(of: .album(id)).isEmpty)
    }

    /// The album remembers it, in case it comes back from the trash.
    @Test func hidesADeletedPhoto() async {
        let store = makeStore(on: nil)
        let photos = [photo("b", second: 2), photo("a", second: 1)]
        let library = await timeline(photos)
        await store.show(library)
        let id = store.createAlbum(named: "A", with: [library.item(at: 0).reference, library.item(at: 1).reference])
        await store.show(await timeline([photos[1]]))
        #expect(await identifiers(.album(id), in: store) == ["a"])
        await store.show(library)
        #expect(await identifiers(.album(id), in: store) == ["b", "a"])
    }

    @Test func keepsTheChangesTheServerRefused() async {
        let store = makeStore(on: server)
        await server.fail(with: .storageFull)
        store.createAlbum(named: "A")
        await store.sync()
        #expect(store.message != nil)
        #expect(store.isWaitingForServer)
        await server.fail(with: nil)
        await store.sync()
        #expect(store.message == nil)
        #expect(!store.isWaitingForServer)
    }
}
