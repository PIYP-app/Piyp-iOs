import CoreGraphics
import Foundation

/// An animal at its place in a photo.
public struct SeenAnimal: Sendable, Hashable, Identifiable {
    public let photoID: String
    public let sighting: AnimalSighting

    public var id: String {
        "\(photoID)#\(Int((sighting.bounds.midX * 100).rounded())),\(Int((sighting.bounds.midY * 100).rounded()))"
    }

    public init(photoID: String, sighting: AnimalSighting) {
        self.photoID = photoID
        self.sighting = sighting
    }
}

/// An animal with a name, and where it was seen.
public struct NamedAnimal: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let name: String
    public let kind: AnimalSighting.Kind
    public let seen: [SeenAnimal]

    public var photoIDs: Set<String> { Set(seen.map(\.photoID)) }
}

/// Who is who among the animals, as said by hand.
///
/// iOS finds animals but does not tell them apart. So nothing gets a name by itself: `suggestions` only
/// compares how animals look, and someone has to confirm.
public struct AnimalBook: Codable, Sendable, Equatable {
    /// A place in a photo. The analysis may be made again later, and find the animal a few pixels away.
    private struct Mark: Codable, Sendable, Equatable {
        let photoID: String
        let bounds: CGRect

        init(_ animal: SeenAnimal) {
            photoID = animal.photoID
            bounds = animal.sighting.bounds
        }

        func matches(_ animal: SeenAnimal) -> Bool {
            guard photoID == animal.photoID else { return false }
            let shared = bounds.intersection(animal.sighting.bounds)
            guard !shared.isNull else { return false }
            let sharedArea = shared.width * shared.height
            let other = animal.sighting.bounds
            return sharedArea * 2 >= bounds.width * bounds.height + other.width * other.height - sharedArea
        }
    }

    private struct Entry: Codable, Sendable, Equatable {
        let id: UUID
        var name: String
        let kind: AnimalSighting.Kind
        var confirmed: [Mark]
        /// Said not to be this animal.
        var refused: [Mark] = []
    }

    /// Everything a screen needs, worked out at once because it compares many pictures.
    public struct Content: Sendable {
        /// Those with the most photos first.
        public fileprivate(set) var animals: [NamedAnimal] = []
        /// Animals without a name, in the order they were given.
        public fileprivate(set) var unnamed: [SeenAnimal] = []
        /// Those that look like an animal with a name, the most alike first.
        public fileprivate(set) var suggestions: [NamedAnimal.ID: [SeenAnimal]] = [:]

        public init() {}
    }

    /// Measured on public photos of 34 cats and 45 dogs, starting from three pictures of each, among hundreds of
    /// pictures of others. The suggestions find 95 % of the pictures of a cat, and 70 % of those of a dog.
    private static let minimumSimilarity: Float = 0.25
    /// The few closest pictures count: an animal does not look the same from the front and from the back.
    private static let comparedCount = 3

    private var entries: [Entry] = []

    public init() {}

    public func content(of seen: [SeenAnimal]) -> Content {
        let positions = Dictionary(grouping: seen.indices) { seen[$0].photoID }
        func find(_ marks: [Mark]) -> [Int] {
            marks.compactMap { mark in positions[mark.photoID]?.first { mark.matches(seen[$0]) } }
        }
        let confirmed = entries.map { Set(find($0.confirmed)).sorted() }
        let refused = entries.map { Set(find($0.refused)) }
        let named = Set(confirmed.joined())
        let looks = seen.map { $0.sighting.print.distinctive(among: $0.sighting.kind) }

        var content = Content()
        var scores: [Int: [(position: Int, score: Float)]] = [:]
        for position in seen.indices where !named.contains(position) {
            content.unnamed.append(seen[position])
            var best: (entry: Int, score: Float)?
            for entry in entries.indices where entries[entry].kind == seen[position].sighting.kind {
                guard !refused[entry].contains(position) else { continue }
                let known = confirmed[entry].map { looks[$0].similarity(to: looks[position]) }.sorted(by: >)
                    .prefix(Self.comparedCount)
                guard let closest = known.first else { continue }
                // Looks more like a picture that was refused than like any of the right ones.
                if refused[entry].contains(where: { looks[$0].similarity(to: looks[position]) > closest }) { continue }
                let score = known.reduce(0, +) / Float(known.count)
                if score > best?.score ?? 0 { best = (entry, score) }
            }
            guard let best, best.score >= Self.minimumSimilarity else { continue }
            scores[best.entry, default: []].append((position, best.score))
        }
        for (entry, scores) in scores {
            content.suggestions[entries[entry].id] = scores
                .sorted { ($0.score, $1.position) > ($1.score, $0.position) }
                .map { seen[$0.position] }
        }
        content.animals = entries.indices
            .map { index in
                NamedAnimal(
                    id: entries[index].id, name: entries[index].name, kind: entries[index].kind,
                    seen: confirmed[index].map { seen[$0] })
            }
            .sorted { ($0.photoIDs.count, $1.name) > ($1.photoIDs.count, $0.name) }
        return content
    }

    // MARK: - Changes

    /// Gives a name to an animal seen in these pictures, or adds them to the one of that kind that already has it.
    @discardableResult
    public mutating func name(_ seen: [SeenAnimal], _ name: String, kind: AnimalSighting.Kind) -> NamedAnimal.ID? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !seen.isEmpty else { return nil }
        let id: UUID
        if let entry = entries.first(where: { $0.kind == kind && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            id = entry.id
        } else {
            id = UUID()
            entries.append(Entry(id: id, name: name, kind: kind, confirmed: []))
        }
        confirm(seen, as: id)
        return id
    }

    public mutating func confirm(_ seen: [SeenAnimal], as id: NamedAnimal.ID) {
        guard let entry = entries.firstIndex(where: { $0.id == id }) else { return }
        let marks = Self.matcher(of: seen)
        for other in entries.indices { entries[other].confirmed.removeAll(where: marks) }
        entries[entry].refused.removeAll(where: marks)
        entries[entry].confirmed += seen.map(Mark.init)
    }

    /// Says that these are not this animal. They are not suggested for it again.
    public mutating func refuse(_ seen: [SeenAnimal], as id: NamedAnimal.ID) {
        guard let entry = entries.firstIndex(where: { $0.id == id }) else { return }
        let marks = Self.matcher(of: seen)
        entries[entry].confirmed.removeAll(where: marks)
        entries[entry].refused.removeAll(where: marks)
        entries[entry].refused += seen.map(Mark.init)
    }

    private static func matcher(of seen: [SeenAnimal]) -> (Mark) -> Bool {
        let animals = Dictionary(grouping: seen, by: \.photoID)
        return { mark in animals[mark.photoID]?.contains { mark.matches($0) } == true }
    }

    /// An empty name changes nothing.
    public mutating func rename(_ id: NamedAnimal.ID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let entry = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[entry].name = name
    }

    /// Its photos stay. Its animals lose their name.
    public mutating func delete(_ id: NamedAnimal.ID) {
        entries.removeAll { $0.id == id }
    }
}
