import Foundation

/// Keeps the albums and the favourites on the server, in the `_collections` folder of Piyp, so that
/// they survive the app and are the same on every iPhone.
///
/// Like the index of the photos, this folder holds files that never change: each one says what is
/// new since the others. Once there are too many of them, one file that says everything replaces them.
public struct RemoteCollections: Sendable {
    /// What this iPhone has already read. To keep between two launches.
    public struct Known: Codable, Sendable, Equatable {
        fileprivate(set) var destination = ""
        fileprivate(set) var files: Set<String> = []
        public fileprivate(set) var content = PhotoCollections()

        public init() {}

        /// Whether the server lacks some of these changes, as far as this iPhone knows.
        public func lacks(_ collections: PhotoCollections) -> Bool {
            !collections.changes(since: content).isEmpty
        }
    }

    private struct File: Codable {
        var version = File.currentVersion
        let content: PhotoCollections

        static let currentVersion = 1
    }

    static let folderName = "_collections"
    static let maximumFileCount = 40
    private static let folder = RemotePath.backup([folderName])
    private static let parallelDownloads = 6

    private let store: any RemoteStore

    public init(store: any RemoteStore) {
        self.store = store
    }

    /// Reads what is new on the server, then sends what it does not have. Costs one folder listing
    /// when there is nothing to do.
    /// - Returns: what the server holds now, to merge into the collections of this iPhone.
    public func sync(_ collections: PhotoCollections, known: Known) async throws -> Known {
        let names = Set(
            try await store.contents(of: Self.folder)
                .filter { !$0.isFolder && $0.name.hasSuffix(".json") }.map(\.name))
        var known = known
        // Another server, or files that were replaced by another iPhone, or lost: starts again, which
        // sends again what is missing.
        if known.destination != store.destinationID || !known.files.isSubset(of: names) {
            known = Known()
            known.destination = store.destinationID
        }
        for (name, content) in try await read(names.subtracting(known.files)) {
            known.files.insert(name)
            known.content.merge(content)
        }

        let changes = collections.changes(since: known.content)
        if !changes.isEmpty {
            known.files.insert(try await publish(changes))
            known.content.merge(changes)
        }
        if known.files.count > Self.maximumFileCount { try await replaceFiles(of: &known) }
        return known
    }

    /// Leaves out the files that cannot be read, for example from a newer version of Piyp.
    private func read(_ names: Set<String>) async throws -> [(String, PhotoCollections)] {
        var contents: [(String, PhotoCollections)] = []
        var remaining = names.makeIterator()
        try await withThrowingTaskGroup(of: (String, PhotoCollections)?.self) { group in
            func startNext() {
                guard let name = remaining.next() else { return }
                group.addTask { [store] in
                    let data = try await store.read(Self.folder.appending(name), range: nil)
                    guard let file = try? JSONDecoder().decode(File.self, from: data),
                          file.version == File.currentVersion
                    else { return nil }
                    return (name, file.content)
                }
            }
            for _ in 0..<Self.parallelDownloads { startNext() }
            while let content = try await group.next() {
                if let content { contents.append(content) }
                startNext()
            }
        }
        return contents
    }

    private func publish(_ content: PhotoCollections) async throws -> String {
        let name = "\(Int64(Date.now.timeIntervalSince1970 * 1000))-\(UUID().uuidString.prefix(8)).json"
        try await RemoteCatalog.upload(
            try JSONEncoder().encode(File(content: content)), name: name, type: "application/json",
            to: [Self.folderName], on: store)
        return name
    }

    /// Writes the new file first: an interruption leaves too many files, and loses nothing. Only
    /// deletes the files whose content is in the new one.
    private func replaceFiles(of known: inout Known) async throws {
        let old = known.files
        known.files.insert(try await publish(known.content))
        for name in old {
            // The changes are safe on the server. What remains is removed the next time.
            guard (try? await store.remove(Self.folder.appending(name))) != nil else { return }
            known.files.remove(name)
        }
    }
}
