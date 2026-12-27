import Foundation

/// A file exported from the photo library, ready to be sent.
public struct BackupFile: Sendable {
    public let localURL: URL
    /// Remote name. It contains the content hash, see `BackupNaming`.
    public let name: String
    /// Folder components below the backup root, e.g. ["2026", "12"].
    public let folder: [String]
    public let mimeType: String
    public let size: Int64

    public init(localURL: URL, name: String, folder: [String], mimeType: String, size: Int64) {
        self.localURL = localURL
        self.name = name
        self.folder = folder
        self.mimeType = mimeType
        self.size = size
    }
}

/// Where a file or a folder is on the server.
public struct RemotePath: Codable, Sendable, Hashable {
    public enum Base: String, Codable, Sendable {
        /// The folder that Piyp created. Its content survives a move of that folder.
        case backup
        /// The top of the server, for photos that Piyp did not send.
        case server
    }

    public let base: Base
    public let components: [String]

    public static func backup(_ components: [String]) -> RemotePath { RemotePath(base: .backup, components: components) }
    public static func server(_ components: [String]) -> RemotePath { RemotePath(base: .server, components: components) }

    public func appending(_ component: String) -> RemotePath {
        RemotePath(base: base, components: components + [component])
    }

    public var name: String { components.last ?? "" }

    /// Below the folder of the trash, and not that folder itself.
    public var isInTrash: Bool {
        base == .backup && components.count > 1 && components[0] == RemoteTrash.folderName
            && !components.contains { ["", ".", ".."].contains($0) }
    }

    /// One of the files that describe the albums, see `RemoteCollections`.
    var isCollectionFile: Bool {
        base == .backup && components.count == 2 && components[0] == RemoteCollections.folderName
            && name.hasSuffix(".json") && !name.contains("/")
    }

    /// Whether Piyp may delete it. Everything else, photos first of all, can only be moved to the trash.
    public var isRemovable: Bool { isInTrash || isCollectionFile }
}

public struct RemoteEntry: Sendable, Hashable {
    public let name: String
    public let isFolder: Bool
    /// Nil for folders, and when the server does not say.
    public let size: Int64?
    public let modified: Date?

    public init(name: String, isFolder: Bool, size: Int64?, modified: Date?) {
        self.name = name
        self.isFolder = isFolder
        self.size = size
        self.modified = modified
    }
}

public enum UploadOutcome: Sendable, Equatable {
    case uploaded
    case alreadyPresent
}

/// Where originals are backed up. The rest of the app only knows this protocol, so another
/// provider (the kDrive API for instance) can be added without touching the backup engine.
public protocol RemoteStore: Sendable {
    /// Stable identifier of the account and location. Backup history is kept per destination.
    var destinationID: String { get }

    /// The folder that Piyp created, from the top of the server.
    var backupFolder: [String] { get }

    /// Creates the backup folder if needed, which proves that this account can write there.
    func prepare() async throws

    /// Uploads the file and returns only once the server reports a complete copy.
    /// Calling it again with the same file never creates a duplicate.
    /// - Parameter progress: receives the number of bytes sent so far.
    func upload(_ file: BackupFile, progress: @escaping @Sendable (Int64) -> Void) async throws -> UploadOutcome

    /// What is directly inside a folder. Empty when the folder does not exist.
    func contents(of folder: RemotePath) async throws -> [RemoteEntry]

    /// Reads a file, or only some of its bytes.
    func read(_ path: RemotePath, range: Range<Int64>?) async throws -> Data

    /// False when the server always sends whole files. Reading a long video in pieces would then
    /// download it again for each piece.
    func supportsPartialReads(of path: RemotePath) async throws -> Bool

    /// Nil when there is nothing at this path.
    func entry(at path: RemotePath) async throws -> RemoteEntry?

    /// Moves a file on the server itself, and creates the folders on the way. Never replaces
    /// another file. Calling it again after a move that worked does nothing.
    func move(_ source: RemotePath, to destination: RemotePath) async throws

    /// Deletes what `RemotePath.isRemovable` allows, and refuses any other path. Succeeds when there
    /// is nothing left to delete.
    func remove(_ path: RemotePath) async throws

    /// Downloads a file to disk. `destination` must not exist yet.
    func download(_ path: RemotePath, to destination: URL) async throws
}

public enum RemoteStoreError: Error, Equatable {
    case notSignedIn
    case accessDenied
    case storageFull
    case emptyFile
    case notWebDAV
    case folderInUse
    case fileExists(name: String)
    case missingFile
    case verificationFailed(name: String)
    case server(status: Int)

    /// The next file would fail the same way, so the whole backup has to stop.
    public var stopsBackup: Bool {
        switch self {
        case .notSignedIn, .accessDenied, .storageFull, .notWebDAV, .folderInUse: true
        case .emptyFile, .fileExists, .missingFile, .verificationFailed, .server: false
        }
    }
}

extension RemoteStoreError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .notSignedIn: "Identifiant ou mot de passe refusé."
        case .accessDenied: "Le serveur refuse l'accès à ce dossier. Choisis-en un autre ou vérifie ton offre."
        case .storageFull: "L'espace de stockage distant est plein."
        case .emptyFile: "Le fichier exporté est vide."
        case .notWebDAV: "Cette adresse ne répond pas en WebDAV."
        case .folderInUse: "Un dossier de ce nom contient déjà autre chose. Choisis un autre nom."
        case .fileExists(let name): "Un autre fichier s'appelle déjà \(name)."
        case .missingFile: "Le fichier n'est plus sur le serveur."
        case .verificationFailed(let name): "La copie distante de \(name) est incomplète."
        case .server(let status): "Erreur du serveur (code \(status))."
        }
    }
}
