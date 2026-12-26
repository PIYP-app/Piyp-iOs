import Foundation

/// Proves that the server holds the same bytes as the iPhone, before the iPhone lets go of them.
public struct CopyCheck: Sendable {
    /// A file of the photo library, described before it is compared.
    public struct LocalFile: Sendable {
        public let role: RemotePhoto.File.Role
        public let size: Int64
        public let sha256: String

        public init(role: RemotePhoto.File.Role, size: Int64, sha256: String) {
            self.role = role
            self.size = size
            self.sha256 = sha256
        }
    }

    public enum Failure: Error, Equatable, LocalizedError {
        /// A file is missing or cut short. Backing the photo up again sends it again.
        case incomplete
        /// The size is right but not the content, which a new backup would not notice.
        case different

        public var errorDescription: String? {
            switch self {
            case .incomplete: "La copie est incomplète. La prochaine sauvegarde la renverra."
            case .different: "La copie est abîmée sur le stockage. L'original reste sur l'iPhone."
            }
        }
    }

    private let store: any RemoteStore

    public init(store: any RemoteStore) {
        self.store = store
    }

    /// Returns only if every file has an identical copy. WebDAV gives no checksum, so the copies are
    /// downloaded, one at a time.
    public func verify(_ files: [LocalFile], against photo: RemotePhoto) async throws {
        guard !files.isEmpty else { throw Failure.incomplete }
        for file in files {
            try Task.checkCancellation()
            guard let remote = photo.files.first(where: { $0.role == file.role && $0.size == file.size }) else {
                throw Failure.incomplete
            }
            let copy = URL.temporaryDirectory.appending(path: "check-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: copy) }
            do {
                try await store.download(remote.path, to: copy)
            } catch RemoteStoreError.server(status: 404) {
                throw Failure.incomplete
            }
            guard try copy.resourceValues(forKeys: [.fileSizeKey]).fileSize.map(Int64.init) == file.size else {
                throw Failure.incomplete
            }
            guard try ContentHash.sha256(of: copy) == file.sha256 else {
                // Only the names given by Piyp make a backup trust what is already there.
                throw remote.path.base == .backup ? Failure.different : Failure.incomplete
            }
        }
    }

    /// The identifiers of the photos whose files are all still in place, with the right size. Costs
    /// one listing per folder: enough for copies that were verified a moment ago.
    public func present(among photos: [RemotePhoto]) async throws -> Set<String> {
        func folder(of file: RemotePhoto.File) -> RemotePath {
            RemotePath(base: file.path.base, components: file.path.components.dropLast())
        }
        var sizes: [RemotePath: Int64] = [:]
        for folder in Set(photos.flatMap(\.files).map(folder)) {
            for entry in try await store.contents(of: folder) where !entry.isFolder {
                sizes[folder.appending(entry.name)] = entry.size
            }
        }
        return Set(
            photos.filter { photo in
                !photo.files.isEmpty && photo.files.allSatisfy { sizes[$0.path] == $0.size }
            }.map(\.id))
    }
}
