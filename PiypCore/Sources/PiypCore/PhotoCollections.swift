import Foundation

/// What an album keeps about a photo, to find it again.
public struct PhotoReference: Codable, Sendable, Hashable {
    /// Identifier of the photo on the iPhone, or in the index of the server.
    public let id: String
    /// With the dimensions, recognises the photo once a new iPhone has given it another identifier.
    public let date: Date?
    public let width: Int
    public let height: Int

    public init(id: String, date: Date?, width: Int, height: Int) {
        self.id = id
        self.date = date
        self.width = width
        self.height = height
    }
}

/// The albums, and the favourites among the photos of the server.
///
/// Every value carries the time of its last change, and the latest one wins. Merging is therefore
/// possible in any order and any number of times: two iPhones can change albums without a network
/// and agree afterwards. Nothing is ever removed from here, only marked as such, because the other
/// iPhone has to learn about it.
public struct PhotoCollections: Codable, Sendable, Equatable {
    struct Mark: Codable, Sendable, Equatable {
        var isOn: Bool
        /// In milliseconds since 1970.
        var time: Int64
    }

    struct Member: Codable, Sendable, Equatable {
        var photo: PhotoReference
        var mark: Mark
    }

    struct Record: Codable, Sendable, Equatable {
        var name: String
        var nameTime: Int64
        var created: Int64
        /// For good: a deleted album never comes back.
        var isDeleted = false
        var members: [String: Member] = [:]
    }

    public struct Album: Sendable, Identifiable, Equatable {
        public let id: String
        public let name: String
        public let created: Date
        public let photos: [PhotoReference]
    }

    private(set) var records: [String: Record] = [:]
    private var favorites: [String: Mark] = [:]

    public init() {}

    public var isEmpty: Bool { records.isEmpty && favorites.isEmpty }

    /// The latest one first.
    public var albums: [Album] {
        records.filter { !$0.value.isDeleted }
            .sorted { ($0.value.created, $0.key) > ($1.value.created, $1.key) }
            .map { id, record in
                Album(
                    id: id, name: record.name, created: Date(timeIntervalSince1970: Double(record.created) / 1000),
                    photos: record.members.values.filter(\.mark.isOn).map(\.photo))
            }
    }

    public var favoriteIdentifiers: Set<String> { Set(favorites.filter(\.value.isOn).keys) }

    /// Nil for a photo that was never marked in either way.
    public func isFavorite(_ id: String) -> Bool? { favorites[id]?.isOn }

    // MARK: - Changes

    public mutating func createAlbum(
        named name: String, with photos: [PhotoReference] = [], at date: Date = .now
    ) -> Album.ID {
        let (id, time) = (UUID().uuidString, Self.milliseconds(date))
        records[id] = Record(name: name, nameTime: time, created: time)
        setPhotos(photos, areIn: true, album: id, at: date)
        return id
    }

    public mutating func renameAlbum(_ id: Album.ID, to name: String, at date: Date = .now) {
        guard let record = records[id], record.name != name else { return }
        records[id]?.name = name
        records[id]?.nameTime = Self.time(date, after: record.nameTime)
    }

    /// The photos themselves are not concerned.
    public mutating func deleteAlbum(_ id: Album.ID) {
        records[id]?.isDeleted = true
        records[id]?.members = [:]
    }

    public mutating func setPhotos(
        _ photos: [PhotoReference], areIn isIncluded: Bool, album id: Album.ID, at date: Date = .now
    ) {
        guard var record = records[id], !record.isDeleted else { return }
        for photo in photos {
            let current = record.members[photo.id]?.mark
            guard (current?.isOn ?? false) != isIncluded else { continue }
            record.members[photo.id] = Member(
                photo: photo, mark: Mark(isOn: isIncluded, time: Self.time(date, after: current?.time)))
        }
        records[id] = record
    }

    public mutating func setFavorite(_ ids: some Sequence<String>, _ isFavorite: Bool, at date: Date = .now) {
        for id in ids where (favorites[id]?.isOn ?? false) != isFavorite {
            favorites[id] = Mark(isOn: isFavorite, time: Self.time(date, after: favorites[id]?.time))
        }
    }

    private static func milliseconds(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }

    /// Later than the value being replaced, even if that one comes from an iPhone whose clock is ahead.
    private static func time(_ date: Date, after previous: Int64?) -> Int64 {
        max(milliseconds(date), (previous ?? .min) + (previous == nil ? 0 : 1))
    }

    // MARK: - Merging

    public mutating func merge(_ other: PhotoCollections) {
        records.merge(other.records, uniquingKeysWith: Self.latest)
        favorites.merge(other.favorites, uniquingKeysWith: Self.latest)
    }

    /// What `other` does not know yet. Merging the result into it is enough to bring it up to date.
    func changes(since other: PhotoCollections) -> PhotoCollections {
        var changes = PhotoCollections()
        for (id, record) in records {
            guard let known = other.records[id] else {
                changes.records[id] = record
                continue
            }
            var merged = Self.latest(known, record)
            guard merged != known else { continue }
            merged.members = merged.members.filter { known.members[$0.key] != $0.value }
            changes.records[id] = merged
        }
        for (id, mark) in favorites {
            let merged = other.favorites[id].map { Self.latest($0, mark) } ?? mark
            if merged != other.favorites[id] { changes.favorites[id] = merged }
        }
        return changes
    }

    // For equal times, any choice will do as long as every iPhone makes the same one.

    private static func latest(_ first: Mark, _ second: Mark) -> Mark {
        if first.time != second.time { return first.time > second.time ? first : second }
        return first.isOn ? first : second
    }

    private static func latest(_ first: Member, _ second: Member) -> Member {
        if first.mark == second.mark {
            // The same photo, described twice.
            return (first.photo.width, first.photo.height, first.photo.date ?? .distantPast)
                >= (second.photo.width, second.photo.height, second.photo.date ?? .distantPast) ? first : second
        }
        return latest(first.mark, second.mark) == first.mark ? first : second
    }

    private static func latest(_ first: Record, _ second: Record) -> Record {
        var result = (first.nameTime, first.name) >= (second.nameTime, second.name) ? first : second
        result.created = min(first.created, second.created)
        result.isDeleted = first.isDeleted || second.isDeleted
        result.members = result.isDeleted ? [:] : first.members.merging(second.members, uniquingKeysWith: latest)
        return result
    }
}
