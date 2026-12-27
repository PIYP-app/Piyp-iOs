import Foundation
import Testing

@testable import PiypCore

@Suite struct WebDAVAccountTests {
    @Test func expandsAKDriveIdentifier() {
        let account = WebDAVAccount(address: " 123456 ", username: "alex@example.com")
        #expect(account?.serverURL.absoluteString == "https://123456.connect.kdrive.infomaniak.com/")
    }

    @Test(arguments: ["", "http://nas.example.com/dav", "nas.example.com"])
    func refusesAnUnsafeAddress(address: String) {
        #expect(WebDAVAccount(address: address, username: "alex") == nil)
    }
}

@Suite struct BackupNamingTests {
    /// 2026-12-31 23:30:05 UTC, already 2027 in Paris.
    private let date = Date(timeIntervalSince1970: 1_798_759_805)

    @Test func usesUTCFolders() {
        #expect(BackupNaming.folder(for: date) == ["2026", "12"])
    }

    @Test func buildsAStableName() {
        let hash = String(repeating: "ab", count: 32)
        #expect(
            BackupNaming.fileName(originalName: "IMG_1.HEIC", date: date, isEdited: false, sha256: hash)
                == "2026-12-31_23-30-05_IMG_1_abababababab.HEIC")
        #expect(
            BackupNaming.fileName(originalName: "a/b:c", date: date, isEdited: true, sha256: hash)
                == "2026-12-31_23-30-05_a-b-c_edit_abababababab")
    }
}

@Suite struct BackupHistoryTests {
    @Test func hashesAFile() throws {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try Data("abc".utf8).write(to: url)
        #expect(
            try ContentHash.sha256(of: url)
                == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test func plansNewAndChangedAssets() {
        let old = Date(timeIntervalSinceReferenceDate: 1)
        let new = Date(timeIntervalSinceReferenceDate: 2)
        let library = [
            AssetVersion(id: "saved", modified: old),
            AssetVersion(id: "edited", modified: new),
            AssetVersion(id: "new", modified: new),
        ]
        let pending = BackupPlan.pending(library: library, backedUp: ["saved": 1, "edited": 1])
        #expect(pending.map(\.id) == ["edited", "new"])
    }

    @Test func letsOthersGoBeforeAssetsThatKeepFailing() {
        let library = ["a", "b", "c", "d"].map { AssetVersion(id: $0, modified: nil) }
        let pending = BackupPlan.pending(library: library, backedUp: [:], attempts: ["a": 5, "b": 1, "c": 2])
        #expect(pending.map(\.id) == ["b", "d", "c", "a"])
    }

    @Test func remembersAttemptsAndTheLastRun() async throws {
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).sqlite")
        let ledger = try BackupLedger(url: url)
        for id in ["x", "x", "y"] { try await ledger.recordAttempt(id, destination: "a") }
        try await ledger.clearAttempts("y", destination: "a")
        #expect(try await ledger.lastRun(destination: "a") == nil)
        try await ledger.recordRun(at: .now, problem: "plein", destination: "a")
        #expect(try await ledger.lastRun(destination: "a") == .init(completed: nil, problem: "plein"))
        let date = Date(timeIntervalSinceReferenceDate: 1000)
        try await ledger.recordRun(at: date, problem: nil, destination: "a")
        #expect(try await ledger.lastRun(destination: "a") == .init(completed: date, problem: nil))
        try await ledger.recordRun(at: .now, problem: "coupure", destination: "a")

        let reopened = try BackupLedger(url: url)
        try await reopened.move(from: "a", to: "b")
        #expect(try await reopened.attempts(destination: "b") == ["x": 2])
        #expect(try await reopened.lastRun(destination: "b") == .init(completed: date, problem: "coupure"))
        #expect(try await reopened.lastRun(destination: "a") == nil)
    }

    @Test func remembersBackupsPerDestination() async throws {
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).sqlite")
        let asset = AssetVersion(id: "é/L0/001", modified: Date(timeIntervalSinceReferenceDate: 12.345678))
        try await BackupLedger(url: url).markBackedUp(asset, destination: "a")

        let reopened = try BackupLedger(url: url)
        let saved = try await reopened.backedUp(destination: "a")
        #expect(BackupPlan.pending(library: [asset], backedUp: saved).isEmpty)
        #expect(try await reopened.backedUp(destination: "b").isEmpty)

        try await reopened.move(from: "a", to: "b")
        #expect(try await reopened.backedUp(destination: "a").isEmpty)
        #expect(try await reopened.backedUp(destination: "b") == saved)

        try await reopened.forget(asset.id, destination: "a")
        #expect(try await reopened.backedUp(destination: "b") == saved)
        try await reopened.forget(asset.id, destination: "b")
        #expect(try await reopened.backedUp(destination: "b").isEmpty)
    }
}
