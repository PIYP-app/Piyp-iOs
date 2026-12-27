import Foundation

/// What the analysis found in a photo.
public struct PhotoFindings: Codable, Sendable, Equatable {
    /// To increase when the analysis finds more than before: every photo is then analyzed again.
    public static let currentVersion = 2

    public let version: Int
    /// Identifiers of the Vision framework, such as "beach".
    public let labels: [String]
    /// Cats and dogs. Nil when they have not been looked for.
    public let animals: [AnimalSighting]?

    public init(labels: [String], animals: [AnimalSighting] = []) {
        version = Self.currentVersion
        self.labels = labels
        self.animals = animals
    }

    public var isCurrent: Bool { version == Self.currentVersion }
}

/// Keeps the findings on this iPhone, by photo identifier.
///
/// Each photo is a line of JSON added to the end of a file, so saving a few photos does not write the others
/// again. For a photo with several lines, the last one counts.
public actor FindingsFile {
    private struct Line: Codable {
        let id: String
        let findings: PhotoFindings
    }

    private let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func load() -> [String: PhotoFindings] {
        guard let data = try? Data(contentsOf: url) else { return [:] }
        let decoder = JSONDecoder()
        var findings: [String: PhotoFindings] = [:]
        var lineCount = 0
        for line in data.split(separator: UInt8(ascii: "\n")) {
            lineCount += 1
            // The last line may be cut, if the app was killed while writing it.
            guard let line = try? decoder.decode(Line.self, from: line) else { continue }
            findings[line.id] = line.findings
        }
        if lineCount > findings.count * 2 { try? Self.encode(findings).write(to: url, options: .atomic) }
        return findings
    }

    public func append(_ findings: [String: PhotoFindings]) throws {
        guard !findings.isEmpty else { return }
        let data = try Self.encode(findings)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            return try data.write(to: url, options: .atomic)
        }
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try file.seekToEnd()
        try file.write(contentsOf: data)
    }

    /// Starts with an empty line, which ends one that would have been cut.
    private static func encode(_ findings: [String: PhotoFindings]) throws -> Data {
        let encoder = JSONEncoder()
        var data = Data("\n".utf8)
        for (id, findings) in findings {
            data += try encoder.encode(Line(id: id, findings: findings))
            data.append(UInt8(ascii: "\n"))
        }
        return data
    }
}
