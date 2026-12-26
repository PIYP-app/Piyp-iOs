import Foundation

/// Photos deleted from the server, kept in the `_trash` folder of Piyp until someone empties it.
///
/// Whether a server keeps what a WebDAV client deletes is up to that server, and kDrive does not
/// say. So nothing is deleted here at first, only moved:
/// - `<id>.json`: what the photos are, and where their files were. It is written first, so a
///   deletion that is interrupted can always be undone;
/// - `<id>/`: the files.
public struct RemoteTrash: Sendable {
    /// One deletion.
    public struct Item: Codable, Sendable, Identifiable {
        public let id: String
        public let deleted: Date
        /// The first one is the photo that was deleted. The others are older entries of the index
        /// that use the same files.
        public let photos: [RemoteCatalog.NewPhoto]

        public var photo: RemotePhoto { photos[0].photo }
        public var thumbnail: Data? { photos.lazy.compactMap(\.thumbnail).first }
        public var size: Int64 { files.reduce(0) { $0 + $1.size } }

        var files: [RemotePhoto.File] {
            var seen: Set<RemotePath> = []
            return photos.flatMap(\.photo.files).filter { seen.insert($0.path).inserted }
        }

        /// Numbered, because files that come from different folders may share a name.
        func location(ofFile index: Int) -> RemotePath {
            folder.appending("\(index)-\(files[index].path.name)")
        }

        var folder: RemotePath { RemoteTrash.folder.appending(id) }
        var description: RemotePath { RemoteTrash.folder.appending("\(id).json") }
    }

    static let folderName = "_trash"
    private static let folder = RemotePath.backup([folderName])
    private static let parallelDownloads = 6

    private let store: any RemoteStore

    public init(store: any RemoteStore) {
        self.store = store
    }

    /// The deleted photos, last one first.
    /// - Parameter known: items already read, which never change.
    public func items(known: [Item] = []) async throws -> [Item] {
        let ids = Set(
            try await store.contents(of: Self.folder)
                .filter { !$0.isFolder && $0.name.hasSuffix(".json") }
                .map { String($0.name.dropLast(".json".count)) })
        var items = known.filter { ids.contains($0.id) }
        var missing = ids.subtracting(items.map(\.id)).makeIterator()
        try await withThrowingTaskGroup(of: Item?.self) { group in
            func startNext() {
                guard let id = missing.next() else { return }
                group.addTask { [store] in
                    let data = try await store.read(Self.folder.appending("\(id).json"), range: nil)
                    // One damaged file must not hide the others.
                    let item = try? JSONDecoder().decode(Item.self, from: data)
                    return item?.id == id && item?.photos.isEmpty == false ? item : nil
                }
            }
            for _ in 0..<Self.parallelDownloads { startNext() }
            while let item = try await group.next() {
                if let item { items.append(item) }
                startNext()
            }
        }
        return items.sorted { ($0.deleted, $0.id) > ($1.deleted, $1.id) }
    }

    /// Moves photos that share files to the trash, and removes them from the index. If the server
    /// refuses, everything goes back to its place.
    public func add(_ photos: [RemoteCatalog.NewPhoto]) async throws {
        guard !photos.isEmpty else { return }
        let id = "\(Int64(Date.now.timeIntervalSince1970 * 1000))-\(UUID().uuidString.prefix(8))"
        let item = Item(id: id, deleted: .now, photos: photos)
        try await RemoteCatalog.upload(
            try JSONEncoder().encode(item), name: item.description.name, type: "application/json",
            to: [Self.folderName], on: store)
        do {
            // Photos that Piyp did not send disappear with their files.
            try await RemoteCatalog.withdraw(photos.map(\.photo).filter { !$0.isExisting }, from: store)
            var movedCount = 0
            for (index, file) in item.files.enumerated() {
                do {
                    try await store.move(file.path, to: item.location(ofFile: index))
                    movedCount += 1
                } catch RemoteStoreError.server(status: 404) {
                    // Already deleted by another app.
                }
            }
            // Nothing to bring back.
            if movedCount == 0 { try await delete(item) }
        } catch {
            // A new task, because this one may have been cancelled. If that fails too, the photo
            // stays in the trash, from where it can still be restored.
            try? await Task { _ = try await restore(item) }.value
            throw error
        }
    }

    /// Puts the files back, and the photos in the index. Never replaces a file that took the place
    /// in the meantime: the restored one then gets another name.
    public func restore(_ item: Item) async throws {
        let files = item.files
        let trashed = Set(try await store.contents(of: item.folder).map(\.name))
        var waiting: Set<Int> = []
        var paths: [RemotePath: RemotePath] = [:]
        var needsNewName = false
        for (index, file) in files.enumerated() {
            let current = try await store.entry(at: file.path)
            guard trashed.contains(item.location(ofFile: index).name) else {
                // Never moved, or put back by an attempt that was interrupted.
                let renamed = Self.renamed(file.path, for: item)
                if try await store.entry(at: renamed) != nil {
                    paths[file.path] = renamed
                } else if current != nil {
                    paths[file.path] = file.path
                }
                continue
            }
            if let current {
                // The names that Piyp gives contain a hash: this is the same file, sent again.
                if file.path.base == .backup, current.size == file.size {
                    paths[file.path] = file.path
                    continue
                }
                needsNewName = true
            }
            waiting.insert(index)
        }
        guard !waiting.isEmpty || !paths.isEmpty else { throw RemoteStoreError.missingFile }

        for index in waiting.sorted() {
            let path = files[index].path
            // The same change for all the files: a Live Photo is recognised by its two equal names.
            let target = needsNewName ? Self.renamed(path, for: item) : path
            try await store.move(item.location(ofFile: index), to: target)
            paths[path] = target
        }

        let restored = item.photos.compactMap { entry -> RemoteCatalog.NewPhoto? in
            // Never read yet. It will be when it comes on screen.
            if entry.photo.isExisting, entry.thumbnail == nil { return nil }
            guard let photo = entry.photo.moved(to: paths) else { return nil }
            return RemoteCatalog.NewPhoto(photo: photo, thumbnail: entry.thumbnail)
        }
        try await RemoteCatalog.publish(restored, to: store)
        try await delete(item)
    }

    /// Deletes the files for good. Only touches what is in the trash.
    public func delete(_ item: Item) async throws {
        try await store.remove(item.folder)
        // Last, so that an interrupted deletion can be started again.
        try await store.remove(item.description)
    }

    private static func renamed(_ path: RemotePath, for item: Item) -> RemotePath {
        let name = path.name as NSString
        let stem = "\(name.deletingPathExtension) \(item.id.suffix(8))"
        let newName = name.pathExtension.isEmpty ? stem : "\(stem).\(name.pathExtension)"
        return RemotePath(base: path.base, components: path.components.dropLast() + [newName])
    }
}
