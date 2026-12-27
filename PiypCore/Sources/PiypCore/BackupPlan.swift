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
    /// Unfinished attempts after which an asset has to let the others go first. More than one, because
    /// an interruption is rarely the fault of the assets that were being sent.
    private static let toleratedAttempts = 1

    /// Assets that are new or that changed since their last backup, in the order given. The ones that
    /// keep failing come last: a few of them would otherwise stop every backup at the same place.
    /// - Parameter attempts: how many times each asset was started without being saved.
    public static func pending(
        library: [AssetVersion], backedUp: [String: Double], attempts: [String: Int] = [:]
    ) -> [AssetVersion] {
        let pending = library.filter { backedUp[$0.id] != $0.modified }
        func count(_ asset: AssetVersion) -> Int { attempts[asset.id] ?? 0 }
        let difficult = pending.enumerated()
            .filter { count($0.element) > toleratedAttempts }
            .sorted { (count($0.element), $0.offset) < (count($1.element), $1.offset) }
        return pending.filter { count($0) <= toleratedAttempts } + difficult.map(\.element)
    }
}
