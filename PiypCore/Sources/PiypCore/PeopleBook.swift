import Foundation

extension GroupedFace {
    /// Recognises this face again after a new analysis, whatever group it lands in.
    public var key: String {
        "\(photoID)#\(Int((bounds.midX * 50).rounded())),\(Int((bounds.midY * 50).rounded()))"
    }
}

/// Someone in the photos: one or more groups of faces.
public struct Person: Sendable, Equatable, Identifiable {
    /// Followed by the key of a face, it makes the identifier of someone never named nor merged.
    public static let groupPrefix = "group:"

    public let id: String
    public let name: String?
    /// The groups made by iOS, largest first. More than one if they were merged by hand.
    public let groups: [[GroupedFace]]

    public var faces: [GroupedFace] { groups.flatMap(\.self) }
    public var photoIDs: Set<String> { Set(groups.joined().map(\.photoID)) }
}

/// The names and merges made by hand.
///
/// iOS does not promise that a group keeps its identifier when photos are added. So a person is
/// remembered by faces, and finds back the groups that hold these faces.
public struct PeopleBook: Codable, Sendable, Equatable {
    private struct Entry: Codable, Sendable, Equatable {
        let id: String
        var name: String?
        var faces: Set<String>
    }

    private var entries: [Entry] = []

    public init() {}

    /// Puts the groups together into people: those with a name first, then those in the most photos.
    public mutating func people(in faces: [GroupedFace]) -> [Person] {
        let groups = Dictionary(grouping: faces, by: \.groupID).values
            .map { group in group.sorted { $0.key < $1.key } }
            .sorted { ($0.count, $1[0].key) > ($1.count, $0[0].key) }
        let present = Set(faces.map(\.key))
        var owners: [String: [Int]] = [:]
        for (index, entry) in entries.enumerated() {
            for face in entry.faces.intersection(present) { owners[face, default: []].append(index) }
        }
        let presentCounts = entries.map { $0.faces.intersection(present).count }

        var found: [Int: [[GroupedFace]]] = [:]
        var people: [Person] = []
        for group in groups {
            var votes: [Int: Int] = [:]
            for face in group { for owner in owners[face.key] ?? [] { votes[owner, default: 0] += 1 } }
            let winner = votes.max { ($0.value, $1.key) < ($1.value, $0.key) }
            // A single face put in the wrong group must not bring the whole group with it.
            if let winner, winner.value * 2 >= min(group.count, presentCounts[winner.key]) {
                found[winner.key, default: []].append(group)
            } else {
                people.append(Person(id: Person.groupPrefix + group[0].key, name: nil, groups: [group]))
            }
        }
        for (index, groups) in found {
            // Learns the new faces, and forgets those that went to someone else. Faces that are missing are
            // kept: their photos may not have been analyzed again yet.
            entries[index].faces = entries[index].faces.subtracting(present).union(groups.joined().map(\.key))
            people.append(Person(id: entries[index].id, name: entries[index].name, groups: groups))
        }
        return people
            .map { (person: $0, count: $0.photoIDs.count) }
            .sorted {
                let (first, second) = ($0.person.name != nil, $1.person.name != nil)
                if first != second { return first }
                return ($0.count, $1.person.id) > ($1.count, $0.person.id)
            }
            .map(\.person)
    }

    /// An empty name removes the name.
    /// - Returns: the identifier of the person from now on.
    @discardableResult
    public mutating func rename(_ person: Person, to name: String) -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let index = entry(for: person)
        entries[index].name = name.isEmpty ? nil : name
        return entries[index].id
    }

    /// Says that two people are the same one. The name of the first wins.
    /// - Returns: the identifier of the person from now on.
    @discardableResult
    public mutating func merge(_ person: Person, with other: Person) -> String {
        let index = entry(for: person)
        let id = entries[index].id
        guard other.id != id else { return id }
        entries[index].name = person.name ?? other.name
        entries[index].faces.formUnion(other.faces.map(\.key))
        entries.removeAll { $0.id == other.id }
        return id
    }

    /// Undoes the merges. The largest group keeps the name.
    public mutating func split(_ person: Person) {
        guard person.groups.count > 1, let index = entries.firstIndex(where: { $0.id == person.id }) else { return }
        entries[index].faces = Set(person.groups[0].map(\.key))
    }

    private mutating func entry(for person: Person) -> Int {
        if let index = entries.firstIndex(where: { $0.id == person.id }) { return index }
        entries.append(Entry(id: UUID().uuidString, name: person.name, faces: Set(person.faces.map(\.key))))
        return entries.count - 1
    }
}
