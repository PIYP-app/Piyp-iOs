import CryptoKit
import Foundation

public enum ContentHash {
    /// Hashes a file without loading it in memory: a 4K video can weigh several gigabytes.
    public static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let reachedEnd = try autoreleasepool {
                guard let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty else { return true }
                hasher.update(data: chunk)
                return false
            }
            if reachedEnd { break }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
