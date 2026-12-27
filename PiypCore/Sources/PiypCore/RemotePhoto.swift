import Foundation

/// A photo or video saved on the server, as described by the index next to the originals.
public struct RemotePhoto: Codable, Sendable, Identifiable, Equatable {
    public enum Kind: String, Codable, Sendable {
        case photo, livePhoto, video
    }

    /// What iOS knows about a photo, and that its file does not say.
    public enum Trait: String, Sendable, CaseIterable {
        case selfie, portrait, panorama, screenshot, slowMotion, timelapse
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
    /// Names of `Trait`. As text, so that a trait added later does not make the index unreadable.
    /// Nil for a photo saved before they were recorded.
    private let traits: [String]?

    public init(
        id: String, date: Date?, kind: Kind, width: Int, height: Int, duration: Double,
        latitude: Double?, longitude: Double?, files: [File],
        traits: Set<Trait> = []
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
        self.traits = traits.isEmpty ? nil : traits.map(\.rawValue).sorted()
    }

    public func has(_ trait: Trait) -> Bool { traits?.contains(trait.rawValue) == true }

    private var knownTraits: Set<Trait> { Set((traits ?? []).compactMap(Trait.init)) }

    /// True for a photo that was already on the server, see `ExistingPhotos`.
    public var isExisting: Bool { id.hasPrefix(ExistingPhotos.identifierPrefix) }

    /// Whether deleting one of them would break the other.
    public func sharesFile(with other: RemotePhoto) -> Bool {
        files.contains { file in other.files.contains { $0.path == file.path } }
    }

    /// The same photo with its files at their new places. Files without one are gone.
    func moved(to paths: [RemotePath: RemotePath]) -> RemotePhoto? {
        let files = files.compactMap { file in
            paths[file.path].map { File(role: file.role, path: $0, size: file.size) }
        }
        guard let first = files.first else { return nil }
        return RemotePhoto(
            id: isExisting ? ExistingPhotos.identifier(for: first.path) : id, date: date, kind: kind,
            width: width, height: height, duration: duration, latitude: latitude, longitude: longitude, files: files,
            traits: knownTraits)
    }

    /// The file to show: the edited version if there is one.
    public var displayFile: File? {
        files.first { $0.role == .edited } ?? files.first { $0.role == .original } ?? files.first
    }
}
