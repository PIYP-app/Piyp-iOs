import Photos
import PiypCore

/// Where the photos of each collection are in the library. Positions follow its order, newest first.
struct CollectionIndex: @unchecked Sendable {
    struct Trip: Identifiable {
        /// The day it starts and the day it ends.
        let id: String
        let positions: [Int]
        let start: Date
        let end: Date
        /// Where most of its photos were taken.
        let coordinate: CLLocationCoordinate2D

        var dates: String { (start..<end).formatted(.interval.day().month(.abbreviated).year()) }
    }

    static let empty = CollectionIndex(
        timeline: .empty, positions: [:], fingerprints: [:], categories: [:], localFavorites: [], savedFavorites: [],
        trips: [])

    let timeline: PhotoTimeline
    private let positions: [String: Int]
    private let fingerprints: [PhotoTimeline.Fingerprint: Int]
    let categories: [MediaCategory: [Int]]
    /// Favourites of iOS.
    let localFavorites: [Int]
    /// Identifiers of those that are also on the server.
    let savedFavorites: [String]
    /// The latest one first.
    let trips: [Trip]

    /// Reads every photo, so it runs off the main thread.
    @concurrent
    static func make(_ timeline: PhotoTimeline) async -> CollectionIndex {
        var positions: [String: Int] = [:]
        positions.reserveCapacity(timeline.count)
        var fingerprints: [PhotoTimeline.Fingerprint: Int] = [:]
        var categories: [MediaCategory: [Int]] = [:]
        var localFavorites: [Int] = []
        var savedFavorites: [String] = []
        var located: [Int] = []
        var points: [TripFinder.Point] = []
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
                if let date = item.date, let coordinate = item.coordinate, CLLocationCoordinate2DIsValid(coordinate) {
                    located.append(position)
                    points.append(
                        TripFinder.Point(date: date, latitude: coordinate.latitude, longitude: coordinate.longitude))
                }
                if case .local(let asset) = item, asset.isFavorite {
                    localFavorites.append(position)
                    if saved.contains(asset.localIdentifier) { savedFavorites.append(asset.localIdentifier) }
                }
            }
        }
        let trips = TripFinder().trips(in: points).map { trip in
            let (start, end) = (points[trip.points.last!].date, points[trip.points[0]].date)
            let main = points[trip.main]
            return Trip(
                id: "\(start.formatted(.iso8601.year().month().day()))/\(end.formatted(.iso8601.year().month().day()))",
                positions: trip.points.map { located[$0] }, start: start, end: end,
                coordinate: CLLocationCoordinate2D(latitude: main.latitude, longitude: main.longitude))
        }
        return CollectionIndex(
            timeline: timeline, positions: positions, fingerprints: fingerprints, categories: categories,
            localFavorites: localFavorites, savedFavorites: savedFavorites, trips: trips)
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
