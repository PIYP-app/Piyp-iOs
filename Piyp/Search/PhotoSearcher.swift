import CoreLocation
import Observation
import PiypCore

/// Finds photos by what they show, where and when they were taken, their kind, their albums and their people.
@MainActor
@Observable
final class PhotoSearcher {
    struct Suggestion: Identifiable {
        let title: String
        let count: Int
        var id: String { title }
    }

    struct Results {
        let timeline: PhotoTimeline
        let unknownWords: [String]
        fileprivate let identifiers: Set<String>
        fileprivate let collectionsVersion: Int

        /// Whether showing one instead of the other would change nothing.
        func isSame(as other: Results) -> Bool {
            identifiers == other.identifiers && collectionsVersion == other.collectionsVersion
                && unknownWords == other.unknownWords
        }
    }

    private struct Index: Sendable {
        var search = PhotoSearch()
        let timeline: PhotoTimeline
        let collectionsVersion: Int
        var places: [Suggestion] = []
        var subjects: [Suggestion] = []
    }

    private struct Album: Sendable {
        let name: String
        let positions: [Int]
    }

    private struct NamedPerson: Sendable {
        let name: String
        let photoIDs: Set<String>
    }

    private static let usedKey = "searchIsUsed"
    /// True of nearly any photo.
    private nonisolated static let vagueLabels: Set<String> = [
        "adult", "container", "conveyance", "land", "liquid", "machine", "material", "people", "structure", "textile",
    ]

    /// Changes when a search may give another result.
    private(set) var version = 0
    var placeSuggestions: [Suggestion] { index?.places ?? [] }
    var subjectSuggestions: [Suggestion] { index?.subjects ?? [] }

    /// Nil until the search opens for the first time.
    private var index: Index?
    private var isOutdated = false
    private var rebuilding: Task<Void, Never>?
    private let collections: CollectionStore
    private let analysis: PhotoAnalysis
    private let places: PlaceNames
    private let people: AnyObject?
    private let animals: AnimalLibrary?
    private let remote: RemoteLibrary
    private var naming: Task<Void, Never>?

    init(
        collections: CollectionStore, analysis: PhotoAnalysis, places: PlaceNames, people: AnyObject?, remote: RemoteLibrary,
        animals: AnimalLibrary? = nil
    ) {
        self.collections = collections
        self.analysis = analysis
        self.places = places
        self.people = people
        self.animals = animals
        self.remote = remote
    }

    private var namedAnimals: [NamedPerson] {
        (animals?.content.animals ?? []).map { NamedPerson(name: $0.name, photoIDs: $0.photoIDs) }
    }

    // MARK: - Work

    /// Everything a search depends on. The index is made again when it changes.
    struct Content: Equatable {
        let collections: Int
        let analysis: Int
        let places: Int
        /// Number of photos by name, animals included.
        let people: [String: Int]
    }

    var content: Content {
        Content(
            collections: collections.version, analysis: analysis.version, places: places.places.count,
            people: Dictionary((namedPeople + namedAnimals).map { ($0.name, $0.photoIDs.count) }, uniquingKeysWith: +))
    }

    /// To call when the search opens. Nothing is analyzed for someone who never searches.
    func open() {
        UserDefaults.standard.set(true, forKey: Self.usedKey)
        resume()
        loadPeople()
    }

    /// Goes on with the photos that are new, if the search has already been used.
    func resume() {
        let timeline = collections.index.timeline
        guard UserDefaults.standard.bool(forKey: Self.usedKey), timeline.count > 0 else { return }
        analysis.start(timeline)
        // Fast enough to never overlap, except when the library has just changed twice.
        guard naming == nil else { return }
        naming = Task {
            await places.load(await Self.coordinates(in: timeline))
            naming = nil
        }
    }

    /// iOS does not let an app analyze photos in the background.
    func stop() {
        analysis.stop()
        stopPeople()
    }

    @concurrent
    private nonisolated static func coordinates(in timeline: PhotoTimeline) async -> [CLLocationCoordinate2D] {
        (0..<timeline.count).compactMap { position in
            autoreleasepool { timeline.item(at: position).coordinate.flatMap { CLLocationCoordinate2DIsValid($0) ? $0 : nil } }
        }
    }

    // MARK: - Search

    /// Nil when the text holds nothing to search for.
    func photos(matching text: String) async -> Results? {
        guard let index, let result = index.search.photos(matching: text) else { return nil }
        let identifiers = result.photos.map { index.timeline.item(at: $0).id }
        return Results(
            timeline: await index.timeline.subset(withIdentifiers: identifiers), unknownWords: result.unknownWords,
            identifiers: Set(identifiers), collectionsVersion: index.collectionsVersion)
    }

    /// To call when the content changes. The first analysis changes it many times in a row, and each time costs a
    /// reading of the whole library.
    func contentChanged() {
        isOutdated = true
        guard rebuilding == nil else { return }
        rebuilding = Task {
            while isOutdated {
                isOutdated = false
                await rebuild()
                try? await Task.sleep(for: .seconds(2))
            }
            rebuilding = nil
        }
    }

    func rebuild() async {
        await animals?.refresh()
        var albums = [Album(name: "Favoris", positions: collections.favorites)]
        albums += collections.albums.map { Album(name: $0.name, positions: $0.positions) }
        albums += collections.phoneAlbums.map { Album(name: $0.name, positions: $0.positions) }
        index = await Self.makeIndex(
            collections.index, version: collections.version, findings: analysis.findings, places: places.places,
            albums: albums, people: namedPeople + namedAnimals)
        version += 1
    }

    @concurrent
    private nonisolated static func makeIndex(
        _ collections: CollectionIndex, version: Int, findings: [String: PhotoFindings],
        places: [String: PlaceNames.Place], albums: [Album], people: [NamedPerson]
    ) async -> Index {
        let timeline = collections.timeline
        var labels: [String: [Int]] = [:]
        var located: [String: [Int]] = [:]
        var months: [DateComponents: [Int]] = [:]
        let calendar = Calendar(identifier: .gregorian)
        for position in 0..<timeline.count {
            autoreleasepool {
                let item = timeline.item(at: position)
                for label in findings[item.id]?.labels ?? [] { labels[label, default: []].append(position) }
                if let coordinate = item.coordinate { located[PlaceNames.key(coordinate), default: []].append(position) }
                if let date = item.date {
                    months[calendar.dateComponents([.year, .month], from: date), default: []].append(position)
                }
            }
        }

        var index = Index(timeline: timeline, collectionsVersion: version)
        for (label, positions) in labels { index.search.add(label: label, photos: positions) }
        var titles: [String: Int] = [:]
        for (key, positions) in located {
            guard let place = places[key] else { continue }
            for word in place.words { index.search.add(name: word, photos: positions) }
            if !place.title.isEmpty { titles[place.title, default: 0] += positions.count }
        }
        let monthNames = DateFormatter()
        monthNames.locale = Locale(identifier: "fr_FR")
        for (month, positions) in months {
            guard let year = month.year, let number = month.month else { continue }
            index.search.add(subject: String(year), photos: positions)
            index.search.add(subject: monthNames.standaloneMonthSymbols[number - 1], photos: positions)
        }
        for (category, positions) in collections.categories { index.search.add(subject: category.title, photos: positions) }
        for album in albums { index.search.add(name: album.name, photos: album.positions) }
        for person in people {
            index.search.add(name: person.name, photos: person.photoIDs.compactMap { collections.position(ofIdentifier: $0) })
        }

        index.places = suggestions(titles)
        // The same word may stand for several labels. The one with the most photos counts.
        let subjects = labels.filter { !vagueLabels.contains($0.key) && $0.value.count * 3 < timeline.count }
            .compactMap { label, positions in PhotoSearch.title(ofLabel: label).map { ($0.localizedCapitalizedFirst, positions.count) } }
        index.subjects = suggestions(Dictionary(subjects, uniquingKeysWith: max))
        return index
    }

    private nonisolated static func suggestions(_ counts: [String: Int]) -> [Suggestion] {
        counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(8).map { Suggestion(title: $0.key, count: $0.value) }
    }
}

extension String {
    fileprivate var localizedCapitalizedFirst: String { prefix(1).localizedUppercase + dropFirst() }
}

// MARK: - People

extension PhotoSearcher {
    #if canImport(MediaIntelligence)
    private var namedPeople: [NamedPerson] {
        guard #available(iOS 27, *), let people = people as? PeopleLibrary else { return [] }
        return people.people.compactMap { person in person.name.map { NamedPerson(name: $0, photoIDs: person.photoIDs) } }
    }

    /// Reads the names given in « Personnes ». Without any, there is no reason to look for faces.
    private func loadPeople() {
        guard #available(iOS 27, *), let people = people as? PeopleLibrary, !people.isLoaded,
              let storage = remote.storageName
        else { return }
        let names = URL.applicationSupportDirectory.appending(path: "People/\(storage)/names.json")
        if FileManager.default.fileExists(atPath: names.path(percentEncoded: false)) { people.start() }
    }

    private func stopPeople() {
        if #available(iOS 27, *), let people = people as? PeopleLibrary { people.stop() }
    }
    #else
    private var namedPeople: [NamedPerson] { [] }
    private func loadPeople() {}
    private func stopPeople() {}
    #endif
}
