import Foundation

/// A photo or video saved on the server, as described by the index next to the originals.
public struct RemotePhoto: Codable, Sendable, Identifiable, Equatable {
    public enum Kind: String, Codable, Sendable {
        case photo, livePhoto, video
    }

    public struct File: Codable, Sendable, Equatable {
        public enum Role: String, Codable, Sendable {
            case original, raw, pairedVideo, edited, editedPairedVideo
        }

        public let role: Role
        public let path: RemotePath
        public let size: Int64

        public init(role: Role, path: RemotePath, size: Int64) {
            self.role = role
            self.path = path
            self.size = size
        }
    }

    /// Identifier the photo had on the iPhone that saved it, or its path if Piyp did not send it.
    public let id: String
    /// Nil when the photo has no date.
    public let date: Date?
    public let kind: Kind
    public let width: Int
    public let height: Int
    public let duration: Double
    public let latitude: Double?
    public let longitude: Double?
    public let files: [File]

    public init(
        id: String, date: Date?, kind: Kind, width: Int, height: Int, duration: Double,
        latitude: Double?, longitude: Double?, files: [File]
    ) {
        self.id = id
        self.date = date
        self.kind = kind
        self.width = width
        self.height = height
        self.duration = duration
        self.latitude = latitude
        self.longitude = longitude
        self.files = files
    }

    /// True for a photo that was already on the server, see `ExistingPhotos`.
    public var isExisting: Bool { id.hasPrefix(ExistingPhotos.identifierPrefix) }

    /// The file to show: the edited version if there is one.
    public var displayFile: File? {
        files.first { $0.role == .edited } ?? files.first { $0.role == .original } ?? files.first
    }
}
