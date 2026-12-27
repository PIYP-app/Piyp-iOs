#if canImport(MediaIntelligence)
import ImageIO
import Observation
import PiypCore
import UIKit

/// The people in the photos of the server, found from their thumbnails.
@available(iOS 27, *)
@MainActor
@Observable
final class PeopleLibrary {
    private static let batchSize = 32
    /// The groups show up little by little during the first analysis, which can take minutes.
    private static let photosBetweenUpdates = 512

    private(set) var people: [Person] = []
    /// False until the groups of the last time have been read.
    private(set) var isLoaded = false
    private(set) var message: String?
    /// Photos whose thumbnail is not on this iPhone, and that wait for Wi-Fi.
    private(set) var waitingCount = 0
    private(set) var pendingCount = 0
    private(set) var completedCount = 0
    var isRunning: Bool { run != nil }

    private let directory: URL
    private let remote: RemoteLibrary
    private let allowsCellular: @MainActor () -> Bool
    private var storage: String?
    private var gallery: FaceGallery?
    private var book = PeopleBook()
    private var faces: [GroupedFace] = []
    private var run: Task<Void, Never>?
    private let portraits: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 300
        return cache
    }()

    init(directory: URL, remote: RemoteLibrary, allowsCellular: @escaping @MainActor () -> Bool) {
        self.directory = directory
        self.remote = remote
        self.allowsCellular = allowsCellular
    }

    /// Never on cellular, unless that was allowed: a whole library of thumbnails is heavy.
    private var usesNetwork: Bool { allowsCellular() || !NetworkStatus.isCellular }

    // MARK: - Analysis

    /// Looks for faces in the photos that are new since the last time.
    func start() {
        guard run == nil else { return }
        message = nil
        run = Task {
            do {
                try await update()
            } catch {
                if !Task.isCancelled { message = error.localizedDescription }
            }
            (pendingCount, completedCount) = (0, 0)
            run = nil
        }
    }

    /// What has been analyzed so far is kept.
    func stop() { run?.cancel() }

    private func update() async throws {
        guard let gallery = try open() else { return }
        if !isLoaded {
            try await regroup(gallery)
            isLoaded = true
        }
        let photos = remote.readPhotos.filter { $0.kind != .video }
        let analyzed = await gallery.analyzed

        // A list that may be incomplete does not tell that a photo is gone.
        if !remote.isSyncing, remote.message == nil, !remote.photos.isEmpty {
            let gone = analyzed.subtracting(remote.photos.map(\.id))
            if !gone.isEmpty {
                try await gallery.remove(gone)
                try await regroup(gallery)
            }
        }

        let pending = photos.filter { !analyzed.contains($0.id) }
        (pendingCount, completedCount, waitingCount) = (pending.count, 0, 0)
        var batch: [FaceGallery.Picture] = []
        var sinceUpdate = 0
        for (index, photo) in pending.enumerated() {
            try Task.checkCancellation()
            guard remote.storageName == storage else { return }
            let usesNetwork = usesNetwork
            let thumbnail = try await remote.thumbnailData(for: photo, usesNetwork: usesNetwork)
            if thumbnail == nil, !usesNetwork {
                waitingCount += 1
            } else {
                batch.append(.init(photoID: photo.id, thumbnail: thumbnail))
            }
            if batch.count == Self.batchSize || (index == pending.count - 1 && !batch.isEmpty) {
                try await gallery.add(batch)
                sinceUpdate += batch.count
                batch = []
            }
            completedCount = index + 1
            if sinceUpdate >= Self.photosBetweenUpdates {
                try await regroup(gallery)
                sinceUpdate = 0
            }
        }
        if sinceUpdate > 0 { try await regroup(gallery) }
    }

    private func regroup(_ gallery: FaceGallery) async throws {
        let faces = try await gallery.faces()
        guard gallery === self.gallery else { return }
        self.faces = faces
        show()
    }

    /// Nil when no storage is connected.
    private func open() throws -> FaceGallery? {
        guard let name = remote.storageName else {
            close()
            return nil
        }
        if let gallery, name == storage { return gallery }
        close()
        let folder = directory.appending(path: "People/\(name)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let gallery = try FaceGallery(directory: folder)
        let file = folder.appending(path: "names.json")
        if FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) {
            // Names that cannot be read must not be replaced by an empty list.
            book = try JSONDecoder().decode(PeopleBook.self, from: Data(contentsOf: file))
        }
        (storage, self.gallery) = (name, gallery)
        return gallery
    }

    private func close() {
        (storage, gallery, book, faces, people) = (nil, nil, PeopleBook(), [], [])
        (isLoaded, waitingCount) = (false, 0)
        portraits.removeAllObjects()
    }

    // MARK: - Changes made by hand

    func person(_ id: String) -> Person? {
        if let person = people.first(where: { $0.id == id }) { return person }
        // A group without a name is known by one of its faces, and may have grown or been merged since.
        guard id.hasPrefix(Person.groupPrefix) else { return nil }
        let key = id.dropFirst(Person.groupPrefix.count)
        return people.first { $0.faces.contains { $0.key == key } }
    }

    func rename(_ person: Person, to name: String) -> String {
        let id = book.rename(person, to: name)
        show()
        return id
    }

    func merge(_ person: Person, with other: Person) -> String {
        let id = book.merge(person, with: other)
        show()
        return id
    }

    func split(_ person: Person) {
        book.split(person)
        show()
    }

    private func show() {
        people = book.people(in: faces)
        guard let storage else { return }
        do {
            try JSONEncoder().encode(book).write(
                to: directory.appending(path: "People/\(storage)/names.json"), options: .atomic)
        } catch {
            message = "Les noms n'ont pas pu être enregistrés. \(error.localizedDescription)"
        }
    }

    // MARK: - Portraits

    /// The largest face of the person, cut out of a thumbnail.
    func portrait(of person: Person) async -> UIImage? {
        let photos = Dictionary(remote.photos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let faces = person.faces.sorted { $0.bounds.width * $0.bounds.height > $1.bounds.width * $1.bounds.height }
        // Some thumbnails may have left this iPhone since the analysis.
        for face in faces.prefix(5) {
            if let image = portraits.object(forKey: face.key as NSString) { return image }
            guard let photo = photos[face.photoID],
                  let data = try? await remote.thumbnailData(for: photo, usesNetwork: usesNetwork),
                  let image = await Self.cut(face.bounds, from: data)
            else { continue }
            portraits.setObject(image, forKey: face.key as NSString)
            return image
        }
        return nil
    }

    @concurrent
    private nonisolated static func cut(_ bounds: CGRect, from data: Data) async -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        return image.square(around: bounds).map { UIImage(cgImage: $0) }
    }
}
#endif
