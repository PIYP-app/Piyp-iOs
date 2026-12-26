import Foundation

/// An asset and the date of its last change, as reported by the photo library.
public struct AssetVersion: Sendable, Hashable {
    public let id: String
    public let modified: Double

    public init(id: String, modified: Date?) {
        self.id = id
        self.modified = modified?.timeIntervalSinceReferenceDate ?? 0
    }
}

public enum BackupPlan {
    /// Assets that are new or that changed since their last backup, in the order given.
    public static func pending(library: [AssetVersion], backedUp: [String: Double]) -> [AssetVersion] {
        library.filter { backedUp[$0.id] != $0.modified }
    }
}
