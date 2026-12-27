import Foundation

/// The list of saved photos and their thumbnails, readable without downloading the originals.
///
/// Each backup adds *segments* to the `_index` folder of the server. A segment is two files that
/// never change once written:
/// - `<id>.thumbs`: up to 128 thumbnails, one after the other;
/// - `<id>.json`: what the photos are, and where each thumbnail starts. It is written last, so a
///   segment whose upload was interrupted is simply not seen.
///
/// Opening the app costs one folder listing, plus the `.json` files that this iPhone has never
/// read. Thumbnails are then read in runs of 32, which is about one request per screen.
public actor RemoteCatalog {
    /// A photo that has just been saved, with its thumbnail if one could be made.
    public struct NewPhoto: Codable, Sendable {
        public let photo: RemotePhoto
        public let thumbnail: Data?

        public init(photo: RemotePhoto, thumbnail: Data?) {
            self.photo = photo
            self.thumbnail = thumbnail
        }
    }

    private struct Segment: Codable, Sendable {
        struct Entry: Codable, Sendable {
            let photo: RemotePhoto
            let thumbnailOffset: Int64
            /// Zero when there is no thumbnail.
            let thumbnailLength: Int64
        }

        var version = Segment.currentVersion
        let entries: [Entry]

        static let currentVersion = 1

        /// Bytes of a run of thumbnails.
        func range(ofBlock block: Int) -> Range<Int64> {
            let first = block * RemoteCatalog.blockSize
            let last = min(first + RemoteCatalog.blockSize, entries.count) - 1
            return entries[first].thumbnailOffset..<(entries[last].thumbnailOffset + entries[last].thumbnailLength)
        }
    }

    private struct Location {
        let segment: String
        let index: Int
    }

    private struct Block: Hashable {
        let segment: String
        let number: Int
        var fileName: String { "\(segment).\(number)" }
    }

    /// Photos per segment. Backups should publish that many at a time.
    public static let segmentSize = 128
    static let blockSize = 32
    private static let folder = RemotePath.backup(["_index"])
    private static let parallelDownloads = 6

    private let store: any RemoteStore
    private let indexDirectory: URL
    private let thumbnailDirectory: URL
    private var segments: [String: Segment] = [:]
    private var locations: [String: Location] = [:]
    private var loading: [Block: Task<Data, any Error>] = [:]

    /// - Parameters:
    ///   - indexDirectory: keeps the segments already read. Must be private to this destination.
    ///   - thumbnailDirectory: may be emptied by the system at any time.
    public init(store: any RemoteStore, indexDirectory: URL, thumbnailDirectory: URL) throws {
        self.store = store
        self.indexDirectory = indexDirectory
        self.thumbnailDirectory = thumbnailDirectory
        for directory in [indexDirectory, thumbnailDirectory] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    // MARK: - Writing

    /// Adds saved photos to the index of the server. Give them newest first: photos that are next
    /// to each other on screen are then read together.
    public static func publish(_ photos: [NewPhoto], to store: any RemoteStore) async throws {
        guard !photos.isEmpty else { return }
        var thumbnails = Data()
        var entries: [Segment.Entry] = []
        for item in photos {
            let thumbnail = item.thumbnail ?? Data()
            entries.append(
                Segment.Entry(
                    photo: item.photo, thumbnailOffset: Int64(thumbnails.count),
                    thumbnailLength: Int64(thumbnail.count)))
            thumbnails.append(thumbnail)
        }

        // Sorts by time, so that a photo saved again after an edit replaces the older entry.
        let time = Int64(Date.now.timeIntervalSince1970 * 1000)
        let id = "\(time)-\(UUID().uuidString.prefix(8))"
        if !thumbnails.isEmpty {
            try await upload(
                thumbnails, name: "\(id).thumbs", type: "application/octet-stream", to: folder.components, on: store)
        }
        let index = try JSONEncoder().encode(Segment(entries: entries))
        try await upload(index, name: "\(id).json", type: "application/json", to: folder.components, on: store)
    }

    /// Removes photos from the index of the server. Segments never change, so a newer one says that
    /// these photos have no file any more. Publishing them again brings them back.
    static func withdraw(_ photos: [RemotePhoto], from store: any RemoteStore) async throws {
        let withdrawn = photos.map {
            RemotePhoto(
                id: $0.id, date: nil, kind: $0.kind, width: 0, height: 0, duration: 0,
                latitude: nil, longitude: nil, files: [])
        }
        try await publish(withdrawn.map { NewPhoto(photo: $0, thumbnail: nil) }, to: store)
    }

    static func upload(
        _ data: Data, name: String, type: String, to folder: [String], on store: any RemoteStore
    ) async throws {
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString)-\(name)")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let file = BackupFile(localURL: url, name: name, folder: folder, mimeType: type, size: Int64(data.count))
        _ = try await store.upload(file) { _ in }
    }

    // MARK: - Reading

    /// What this iPhone already knows, without using the network.
    public func cachedPhotos() -> [RemotePhoto] {
        let files = (try? FileManager.default.contentsOfDirectory(at: indexDirectory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "json" {
            let id = file.deletingPathExtension().lastPathComponent
            guard segments[id] == nil else { continue }
            if let data = try? Data(contentsOf: file), let segment = Self.decode(data) {
                segments[id] = segment
            } else {
                // Damaged: `sync` will fetch it again.
                try? FileManager.default.removeItem(at: file)
            }
        }
        return photos()
    }

    /// Reads the segments added since the last time, and forgets the ones removed from the server.
    public func sync() async throws -> [RemotePhoto] {
        _ = cachedPhotos()
        let remote = Set(
            try await store.contents(of: Self.folder).map(\.name)
                .filter { $0.hasSuffix(".json") }
                .map { String($0.dropLast(".json".count)) })
        for id in segments.keys where !remote.contains(id) {
            segments[id] = nil
            try? FileManager.default.removeItem(at: indexFile(id))
        }

        var missing = remote.subtracting(segments.keys).sorted(by: >).makeIterator()
        try await withThrowingTaskGroup(of: (String, Data).self) { group in
            func startNext() {
                guard let id = missing.next() else { return }
                group.addTask { [store] in (id, try await store.read(Self.folder.appending("\(id).json"), range: nil)) }
            }
            for _ in 0..<Self.parallelDownloads { startNext() }
            while let (id, data) = try await group.next() {
                // An unreadable segment, or one from a newer version of Piyp, must not hide the others.
                if let segment = Self.decode(data) {
                    segments[id] = segment
                    try data.write(to: indexFile(id), options: .atomic)
                }
                startNext()
            }
        }
        return photos()
    }

    /// Whether the photo is listed, with or without a thumbnail.
    public func contains(_ id: String) -> Bool { locations[id] != nil }

    /// The encoded thumbnail, from the disk if it was already read. Nil when the photo has none.
    /// - Parameter usesNetwork: when false, a thumbnail that is not on the disk is also nil.
    public func thumbnail(for id: String, usesNetwork: Bool = true) async throws -> Data? {
        guard let location = locations[id], let segment = segments[location.segment] else { return nil }
        let entry = segment.entries[location.index]
        guard entry.thumbnailLength > 0 else { return nil }
        let block = Block(segment: location.segment, number: location.index / Self.blockSize)
        let range = segment.range(ofBlock: block.number)
        let data: Data
        if usesNetwork {
            data = try await load(block, range: range)
        } else {
            guard let saved = savedBlock(block, range: range) else { return nil }
            data = saved
        }
        let start = data.startIndex + Int(entry.thumbnailOffset - range.lowerBound)
        return data.subdata(in: start..<(start + Int(entry.thumbnailLength)))
    }

    /// Thumbnails of one screen ask for the same block at the same time and share one request.
    private func load(_ block: Block, range: Range<Int64>) async throws -> Data {
        if let task = loading[block] { return try await task.value }
        if let data = savedBlock(block, range: range) { return data }
        let file = thumbnailDirectory.appending(path: block.fileName)
        let task = Task { [store] in
            let data = try await store.read(Self.folder.appending("\(block.segment).thumbs"), range: range)
            guard data.count == range.count else { throw URLError(.cannotDecodeContentData) }
            try? data.write(to: file, options: .atomic)
            return data
        }
        loading[block] = task
        defer { loading[block] = nil }
        return try await task.value
    }

    private func savedBlock(_ block: Block, range: Range<Int64>) -> Data? {
        guard let data = try? Data(contentsOf: thumbnailDirectory.appending(path: block.fileName), options: .mappedIfSafe),
              data.count == range.count
        else { return nil }
        return data
    }

    private func indexFile(_ id: String) -> URL {
        indexDirectory.appending(path: "\(id).json")
    }

    private static func decode(_ data: Data) -> Segment? {
        guard let segment = try? JSONDecoder().decode(Segment.self, from: data),
              segment.version == Segment.currentVersion, !segment.entries.isEmpty
        else { return nil }
        return segment
    }

    /// Each photo once, newest first. The latest segment wins.
    private func photos() -> [RemotePhoto] {
        locations = [:]
        for (id, segment) in segments.sorted(by: { $0.key < $1.key }) {
            for (index, entry) in segment.entries.enumerated() {
                // Without a file, the photo was deleted, see `withdraw`.
                locations[entry.photo.id] = entry.photo.files.isEmpty ? nil : Location(segment: id, index: index)
            }
        }
        return locations.values
            .map { segments[$0.segment]!.entries[$0.index].photo }
            .sorted { ($0.date ?? .distantPast, $0.id) > ($1.date ?? .distantPast, $1.id) }
    }
}
