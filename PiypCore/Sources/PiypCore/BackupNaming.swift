import Foundation

/// Builds remote names that are the same every time for the same content.
public enum BackupNaming {
    private static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    /// Year and month folders. UTC keeps the path identical when the phone changes time zone.
    public static func folder(for date: Date) -> [String] {
        let parts = utc.dateComponents([.year, .month], from: date)
        return [String(format: "%04d", parts.year!), String(format: "%02d", parts.month!)]
    }

    /// For example `2026-12-26_06-43-28_IMG_0042_edit_1a2b3c4d5e6f.HEIC`.
    /// The hash prefix separates two photos that share a name and a date.
    public static func fileName(originalName: String, date: Date, isEdited: Bool, sha256: String) -> String {
        let p = utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let stamp = String(
            format: "%04d-%02d-%02d_%02d-%02d-%02d",
            p.year!, p.month!, p.day!, p.hour!, p.minute!, p.second!)
        let original = originalName as NSString
        let stem = sanitized(original.deletingPathExtension)
        let suffix = isEdited ? "_edit" : ""
        let name = "\(stamp)_\(stem)\(suffix)_\(sha256.prefix(12))"
        return original.pathExtension.isEmpty ? name : "\(name).\(sanitized(original.pathExtension))"
    }

    private static func sanitized(_ text: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|%#").union(.controlCharacters)
        let cleaned = text.components(separatedBy: forbidden).joined(separator: "-")
        return String(cleaned.prefix(80))
    }
}
