import Observation
import PiypCore
import UIKit

/// The cats and dogs of the library, and the names given to them. Everything stays on this iPhone.
@MainActor
@Observable
final class AnimalLibrary {
    /// What the animals are read from.
    struct Source: Equatable {
        let analysis: Int
        let collections: Int
    }

    private(set) var content = AnimalBook.Content()
    /// False until the animals found so far have been read.
    private(set) var isLoaded = false
    private(set) var message: String?

    private let file: URL
    private let analysis: PhotoAnalysis
    private let collections: CollectionStore
    private var book = AnimalBook()
    /// Names that cannot be read must not be replaced by an empty list.
    private var isReadable = true
    private var seen: [SeenAnimal] = []
    private var seenSource: Source?
    private var isOutdated = false
    private var refreshing: Task<Void, Never>?
    private let pictures: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 500
        return cache
    }()

    init(directory: URL, analysis: PhotoAnalysis, collections: CollectionStore) {
        file = directory.appending(path: "Animals/names.json")
        self.analysis = analysis
        self.collections = collections
        guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else { return }
        do {
            book = try JSONDecoder().decode(AnimalBook.self, from: Data(contentsOf: file))
        } catch {
            isReadable = false
            message = "Les noms des animaux n'ont pas pu être lus. \(error.localizedDescription)"
        }
    }

    var source: Source { Source(analysis: analysis.version, collections: collections.version) }

    /// Analyzes the photos that are new since the last time.
    func start() {
        let timeline = collections.index.timeline
        if timeline.count > 0 { analysis.start(timeline) }
    }

    func animal(_ id: NamedAnimal.ID) -> NamedAnimal? { content.animals.first { $0.id == id } }

    func unnamed(_ kind: AnimalSighting.Kind) -> [SeenAnimal] { content.unnamed.filter { $0.sighting.kind == kind } }

    func suggestions(for id: NamedAnimal.ID) -> [SeenAnimal] { content.suggestions[id] ?? [] }

    /// Reads the animals again. Several changes in a row only cost one or two readings.
    func refresh() async {
        isOutdated = true
        if refreshing == nil {
            refreshing = Task {
                while isOutdated {
                    isOutdated = false
                    await read()
                }
                refreshing = nil
            }
        }
        await refreshing?.value
    }

    private func read() async {
        let source = source
        if source != seenSource {
            seen = await Self.animals(in: collections.index.timeline, findings: analysis.findings)
            seenSource = source
        }
        content = await Self.sort(seen, with: book)
        isLoaded = true
    }

    @concurrent
    private nonisolated static func animals(
        in timeline: PhotoTimeline, findings: [String: PhotoFindings]
    ) async -> [SeenAnimal] {
        guard findings.contains(where: { $0.value.animals?.isEmpty == false }) else { return [] }
        return (0..<timeline.count).flatMap { position in
            autoreleasepool {
                let id = timeline.item(at: position).id
                return (findings[id]?.animals ?? []).map { SeenAnimal(photoID: id, sighting: $0) }
            }
        }
    }

    @concurrent
    private nonisolated static func sort(_ seen: [SeenAnimal], with book: AnimalBook) async -> AnimalBook.Content {
        book.content(of: seen)
    }

    // MARK: - Changes made by hand

    func name(_ seen: [SeenAnimal], _ name: String, kind: AnimalSighting.Kind) async {
        await change { $0.name(seen, name, kind: kind) }
    }

    /// The answer to « is it this one? » for several pictures at once.
    func answer(for id: NamedAnimal.ID, confirmed: [SeenAnimal], refused: [SeenAnimal]) async {
        await change {
            $0.confirm(confirmed, as: id)
            $0.refuse(refused, as: id)
        }
    }

    func rename(_ id: NamedAnimal.ID, to name: String) async { await change { $0.rename(id, to: name) } }

    func delete(_ id: NamedAnimal.ID) async { await change { $0.delete(id) } }

    private func change(_ edit: (inout AnimalBook) -> Void) async {
        guard isReadable else { return }
        edit(&book)
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(book).write(to: file, options: .atomic)
            message = nil
        } catch {
            message = "Les noms n'ont pas pu être enregistrés. \(error.localizedDescription)"
        }
        await refresh()
    }

    // MARK: - Pictures

    /// The animal, cut out of the thumbnail of its photo.
    func picture(of animal: SeenAnimal) async -> UIImage? {
        if let image = pictures.object(forKey: animal.id as NSString) { return image }
        guard let position = collections.index.position(ofIdentifier: animal.photoID),
              let photo = await analysis.picture(of: collections.index.timeline.item(at: position)),
              let image = await Self.cut(animal.sighting.bounds, out: photo)
        else { return nil }
        pictures.setObject(image, forKey: animal.id as NSString)
        return image
    }

    @concurrent
    private nonisolated static func cut(_ bounds: CGRect, out photo: CGImage) async -> UIImage? {
        photo.square(around: bounds, margin: 1.1).map { UIImage(cgImage: $0) }
    }
}
