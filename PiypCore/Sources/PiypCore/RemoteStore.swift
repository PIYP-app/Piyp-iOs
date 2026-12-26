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

public struct RemoteFile: Sendable, Equatable {
    public let name: String
    public let size: Int64?

    public init(name: String, size: Int64?) {
        self.name = name
        self.size = size
    }
}

public enum UploadOutcome: Sendable, Equatable {
    case uploaded
    case alreadyPresent
}

/// Where originals are backed up. Paths are relative to the backup folder. The rest of the app only knows this protocol, so another
/// provider (the kDrive API for instance) can be added without touching the backup engine.
public protocol RemoteStore: Sendable {
    /// Stable identifier of the account and location. Backup history is kept per destination.
    var destinationID: String { get }

    /// Creates the backup folder if needed, which proves that this account can write there.
    func prepare() async throws

    /// Uploads the file and returns only once the server reports a complete copy.
    /// Calling it again with the same file never creates a duplicate.
    /// - Parameter progress: receives the number of bytes sent so far.
    func upload(_ file: BackupFile, progress: @escaping @Sendable (Int64) -> Void) async throws -> UploadOutcome

    /// Files directly inside a folder. Empty when the folder does not exist yet.
    func files(in folder: [String]) async throws -> [RemoteFile]

    /// Reads a file, or only some of its bytes.
    func read(_ path: [String], range: Range<Int64>?) async throws -> Data

    /// Downloads a file to disk. `destination` must not exist yet.
    func download(_ path: [String], to destination: URL) async throws
}

public enum RemoteStoreError: Error, Equatable {
    case notSignedIn
    case accessDenied
    case storageFull
    case emptyFile
    case notWebDAV
    case verificationFailed(name: String)
    case server(status: Int)

    /// The next file would fail the same way, so the whole backup has to stop.
    public var stopsBackup: Bool {
        switch self {
        case .notSignedIn, .accessDenied, .storageFull, .notWebDAV: true
        case .emptyFile, .verificationFailed, .server: false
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
        case .verificationFailed(let name): "La copie distante de \(name) est incomplète."
        case .server(let status): "Erreur du serveur (code \(status))."
        }
    }
}
