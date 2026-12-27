import Foundation
import Observation
import PiypCore

/// The albums and the favourites, kept on this iPhone and copied to the server.
@MainActor
@Observable
final class CollectionStore {
    /// Photos to show together.
    enum Source: Hashable {
        case album(PhotoCollections.Album.ID)
        case favorites
        case category(MediaCategory)
        case trip(CollectionIndex.Trip.ID)
        case phoneAlbum(PhoneAlbum.ID)
    }

    struct Album: Identifiable {
        let id: String
        let name: String
        /// Of its photos in the library, newest first.
        let positions: [Int]
        fileprivate let photos: [PhotoReference]
    }

    private struct Saved: Codable {
        var collections = PhotoCollections()
        var known = RemoteCollections.Known()
    }

    private(set) var albums: [Album] = []
    /// Without the ones that were copied to an album of Piyp.
    var phoneAlbums: [PhoneAlbum] { allPhoneAlbums.filter { !isCopied($0) } }
    private var allPhoneAlbums: [PhoneAlbum] = []
    private(set) var favorites: [Int] = []
    /// Of the photos of the server. iOS keeps those of the iPhone.
    private(set) var favoriteIdentifiers: Set<String> = []
    private(set) var index = CollectionIndex.empty
    /// Changes with anything above.
    private(set) var version = 0
    /// Why the last copy to the server failed.
    private(set) var message: String?

    private var saved = Saved()
    private var lastRequest = 0
    private var syncing: Task<Void, Never>?
    private var nextSync: Task<Void, any Error>?
    private let url: URL
    private let syncDelay: Duration
    private let makeStore: @MainActor () -> (any RemoteStore)?

    init(
        directory: URL, syncDelay: Duration = .seconds(2), makeStore: @escaping @MainActor () -> (any RemoteStore)?
    ) {
        url = directory.appending(path: "collections.json")
        self.syncDelay = syncDelay
        self.makeStore = makeStore
        if let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            self.saved = saved
        }
        refresh()
    }

    /// Whether some changes exist only on this iPhone.
    var isWaitingForServer: Bool { saved.known.lacks(saved.collections) }

    // MARK: - Reading

    /// To call each time the library changes.
    func show(_ timeline: PhotoTimeline) async {
        lastRequest += 1
        let request = lastRequest
        let index = await CollectionIndex.make(timeline)
        let phoneAlbums = await PhoneAlbum.all(in: index)
        // Several changes may overlap. Only the last one counts.
        guard request == lastRequest else { return }
        self.index = index
        allPhoneAlbums = phoneAlbums
        refresh()
        followFavoritesOfTheIPhone()
    }

    /// The library does not say when an album changes in another app.
    func refreshPhoneAlbums() async {
        let request = lastRequest
        let albums = await PhoneAlbum.all(in: index)
        guard request == lastRequest, albums != allPhoneAlbums else { return }
        allPhoneAlbums = albums
        version += 1
    }

    func positions(of source: Source) -> [Int] {
        switch source {
        case .album(let id): album(id)?.positions ?? []
        case .favorites: favorites
        case .category(let category): index.categories[category] ?? []
        case .trip(let id): trip(id)?.positions ?? []
        case .phoneAlbum(let id): phoneAlbum(id)?.positions ?? []
        }
    }

    func album(_ id: Album.ID) -> Album? { albums.first { $0.id == id } }

    func trip(_ id: CollectionIndex.Trip.ID) -> CollectionIndex.Trip? { index.trips.first { $0.id == id } }

    func phoneAlbum(_ id: PhoneAlbum.ID) -> PhoneAlbum? { allPhoneAlbums.first { $0.id == id } }

    private func isCopied(_ phoneAlbum: PhoneAlbum) -> Bool {
        albums.contains { album in
            album.name == Self.cleaned(phoneAlbum.name) && Set(phoneAlbum.positions).isSubset(of: album.positions)
        }
    }

    func photos(of source: Source) async -> PhotoTimeline {
        let timeline = index.timeline
        return await timeline.subset(withIdentifiers: positions(of: source).map { timeline.item(at: $0).id })
    }

    /// The latest photo, which stands for the collection.
    func cover(of source: Source) -> PhotoItem? {
        positions(of: source).first.map { index.timeline.item(at: $0) }
    }

    func isFavorite(_ item: PhotoItem) -> Bool {
        switch item {
        case .local(let asset): asset.isFavorite
        case .remote(let photo): favoriteIdentifiers.contains(photo.id)
        }
    }

    /// Whether the album has all these photos.
    func contains(_ photos: [PhotoReference], in album: Album) -> Bool {
        let identifiers = Set(album.photos.map(\.id))
        let positions = Set(album.positions)
        return photos.allSatisfy { photo in
            identifiers.contains(photo.id) || index.position(of: photo).map { positions.contains($0) } == true
        }
    }

    private func refresh() {
        albums = saved.collections.albums.map { album in
            Album(
                id: album.id, name: album.name, positions: Set(album.photos.compactMap { index.position(of: $0) }).sorted(),
                photos: album.photos)
        }
        favoriteIdentifiers = saved.collections.favoriteIdentifiers
        let remote = favoriteIdentifiers.compactMap { index.position(ofIdentifier: $0) }.filter {
            if case .remote = index.timeline.item(at: $0) { true } else { false }
        }
        favorites = (index.localFavorites + remote).sorted()
        version += 1
    }

    // MARK: - Changes

    @discardableResult
    func createAlbum(named name: String, with photos: [PhotoReference] = []) -> Album.ID {
        change { $0.createAlbum(named: Self.cleaned(name), with: photos) }
    }

    /// Makes the same albums in Piyp, or completes those of the same name.
    func copy(_ phoneAlbums: [PhoneAlbum]) {
        for phoneAlbum in phoneAlbums {
            let photos = phoneAlbum.positions.map { index.timeline.item(at: $0).reference }
            if let album = albums.first(where: { $0.name == Self.cleaned(phoneAlbum.name) }) {
                add(photos, to: album.id)
            } else {
                createAlbum(named: phoneAlbum.name, with: photos)
            }
        }
    }

    func renameAlbum(_ id: Album.ID, to name: String) {
        change { $0.renameAlbum(id, to: Self.cleaned(name)) }
    }

    func deleteAlbum(_ id: Album.ID) {
        change { $0.deleteAlbum(id) }
    }

    func add(_ photos: [PhotoReference], to id: Album.ID) {
        guard let album = album(id) else { return }
        // Some may be there under the identifier that another iPhone gave them.
        let identifiers = Set(album.photos.map(\.id))
        let positions = Set(album.positions)
        let new = photos.filter { photo in
            !identifiers.contains(photo.id) && index.position(of: photo).map { positions.contains($0) } != true
        }
        change { $0.setPhotos(new, areIn: true, album: id) }
    }

    func remove(_ photos: [PhotoReference], from id: Album.ID) {
        guard let album = album(id) else { return }
        let identifiers = Set(photos.map(\.id))
        let positions = Set(photos.compactMap { index.position(of: $0) })
        let removed = album.photos.filter { photo in
            identifiers.contains(photo.id) || index.position(of: photo).map { positions.contains($0) } == true
        }
        change { $0.setPhotos(removed, areIn: false, album: id) }
    }

    func setFavorite(_ photo: RemotePhoto, _ isFavorite: Bool) {
        change { $0.setFavorite([photo.id], isFavorite) }
    }

    /// Remembers the favourites of iOS, for the day when these photos are only on the server. Leaves
    /// out the photos that are not there: nothing about them leaves the iPhone by itself.
    private func followFavoritesOfTheIPhone() {
        let undone = favoriteIdentifiers.filter { id in
            guard let position = index.position(ofIdentifier: id), case .local(let asset) = index.timeline.item(at: position)
            else { return false }
            return !asset.isFavorite
        }
        let new = index.savedFavorites.filter { !favoriteIdentifiers.contains($0) }
        guard !undone.isEmpty || !new.isEmpty else { return }
        change {
            $0.setFavorite(undone, false)
            $0.setFavorite(new, true)
        }
    }

    static func cleaned(_ name: String) -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Sans titre" : name
    }

    private func change<Value>(_ body: (inout PhotoCollections) -> Value) -> Value {
        let result = body(&saved.collections)
        save()
        refresh()
        nextSync?.cancel()
        nextSync = Task {
            // Several changes in a row make a single file on the server.
            try await Task.sleep(for: syncDelay)
            await sync()
        }
        return result
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(saved).write(to: url, options: .atomic)
        } catch {
            message = error.localizedDescription
        }
    }

    // MARK: - Server

    /// Exchanges the changes with the server. Does nothing without a storage.
    func sync() async {
        while let syncing { await syncing.value }
        let task = Task {
            await exchange()
            syncing = nil
        }
        syncing = task
        await task.value
    }

    /// Sends the last changes when the person leaves the app.
    func finishSync() {
        guard isWaitingForServer, makeStore() != nil else { return }
        let time = BackgroundTime()
        Task {
            await sync()
            time.end()
        }
    }

    private func exchange() async {
        guard let store = makeStore() else {
            message = nil
            return
        }
        do {
            let known = try await RemoteCollections(store: store).sync(saved.collections, known: saved.known)
            // Changes made in the meantime stay. They have planned another copy.
            let before = saved.collections
            saved.known = known
            saved.collections.merge(known.content)
            save()
            if saved.collections != before { refresh() }
            message = nil
        } catch {
            message = error.localizedDescription
        }
    }
}
