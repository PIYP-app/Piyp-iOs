import Photos
import PiypCore

/// Where the photos of each collection are in the library. Positions follow its order, newest first.
struct CollectionIndex: @unchecked Sendable {
    static let empty = CollectionIndex(
        timeline: .empty, positions: [:], fingerprints: [:], categories: [:], localFavorites: [], savedFavorites: [])

    let timeline: PhotoTimeline
    private let positions: [String: Int]
    private let fingerprints: [PhotoTimeline.Fingerprint: Int]
    let categories: [MediaCategory: [Int]]
    /// Favourites of iOS.
    let localFavorites: [Int]
    /// Identifiers of those that are also on the server.
    let savedFavorites: [String]

    /// Reads every photo, so it runs off the main thread.
    @concurrent
    static func make(_ timeline: PhotoTimeline) async -> CollectionIndex {
        var positions: [String: Int] = [:]
        positions.reserveCapacity(timeline.count)
        var fingerprints: [PhotoTimeline.Fingerprint: Int] = [:]
        var categories: [MediaCategory: [Int]] = [:]
        var localFavorites: [Int] = []
        var savedFavorites: [String] = []
        let saved = Set(timeline.remote.lazy.map(\.id))
        let systemAlbums = systemAlbums()

        for position in 0..<timeline.count {
            autoreleasepool {
                let item = timeline.item(at: position)
                positions[item.id] = position
                if let fingerprint = PhotoTimeline.Fingerprint(item.reference), fingerprints[fingerprint] == nil {
                    fingerprints[fingerprint] = position
                }
                for category in MediaCategory.allCases {
                    let isInside = switch item {
                    case .local(let asset):
                        category.contains(asset) || systemAlbums[category]?.contains(asset.localIdentifier) == true
                    case .remote(let photo): category.contains(photo)
                    }
                    if isInside { categories[category, default: []].append(position) }
                }
                if case .local(let asset) = item, asset.isFavorite {
                    localFavorites.append(position)
                    if saved.contains(asset.localIdentifier) { savedFavorites.append(asset.localIdentifier) }
                }
            }
        }
        return CollectionIndex(
            timeline: timeline, positions: positions, fingerprints: fingerprints, categories: categories,
            localFavorites: localFavorites, savedFavorites: savedFavorites)
    }

    private static func systemAlbums() -> [MediaCategory: Set<String>] {
        guard PhotoLibrary.isReadable else { return [:] }
        var albums: [MediaCategory: Set<String>] = [:]
        for category in MediaCategory.allCases {
            guard let album = category.systemAlbum, let assets = MediaCategory.assets(in: album) else { continue }
            var identifiers: Set<String> = []
            assets.enumerateObjects { asset, _, _ in identifiers.insert(asset.localIdentifier) }
            albums[category] = identifiers
        }
        return albums
    }

    func position(ofIdentifier id: String) -> Int? { positions[id] }

    /// Nil when the photo is neither on this iPhone nor on the server any more.
    func position(of photo: PhotoReference) -> Int? {
        // The identifier first: two photos taken in a burst can look the same.
        positions[photo.id] ?? PhotoTimeline.Fingerprint(photo).flatMap { fingerprints[$0] }
    }
}

extension PhotoTimeline.Fingerprint {
    init?(_ photo: PhotoReference) {
        self.init(date: photo.date, width: photo.width, height: photo.height)
    }
}
