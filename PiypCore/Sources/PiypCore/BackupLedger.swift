import Foundation
import SQLite3

/// Local record of what has been backed up. The remote copy stays the reference: losing this
/// database only costs a new comparison, never a duplicate upload.
public actor BackupLedger {
    public struct LedgerError: Error, LocalizedError {
        public let message: String
        public var errorDescription: String? { "Historique de sauvegarde illisible : \(message)" }
    }

    private enum Value {
        case text(String)
        case real(Double)
    }

    /// Only touched from the actor, and closed once nobody can reach it any more.
    private nonisolated(unsafe) let database: OpaquePointer

    public init(url: URL) throws {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(url.path(percentEncoded: false), &handle, flags, nil) == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "ouverture impossible"
            sqlite3_close(handle)
            throw LedgerError(message: message)
        }
        database = handle
        let schema = """
            PRAGMA journal_mode = WAL;
            CREATE TABLE IF NOT EXISTS backed_up (
                destination TEXT NOT NULL,
                asset_id TEXT NOT NULL,
                modified REAL NOT NULL,
                PRIMARY KEY (destination, asset_id)
            ) WITHOUT ROWID;
            """
        guard sqlite3_exec(handle, schema, nil, nil, nil) == SQLITE_OK else {
            let message = String(cString: sqlite3_errmsg(handle))
            throw LedgerError(message: message)
        }
    }

    deinit { sqlite3_close(database) }

    public func markBackedUp(_ asset: AssetVersion, destination: String) throws {
        try execute(
            "INSERT OR REPLACE INTO backed_up (destination, asset_id, modified) VALUES (?, ?, ?)",
            [.text(destination), .text(asset.id), .real(asset.modified)])
    }

    /// Makes the next backup send this asset again, if it is still on the iPhone.
    public func forget(_ assetID: String, destination: String) throws {
        try execute("DELETE FROM backed_up WHERE destination = ? AND asset_id = ?", [.text(destination), .text(assetID)])
    }

    /// Modification date of each asset at the time of its last backup, by asset identifier.
    public func backedUp(destination: String) throws -> [String: Double] {
        var result: [String: Double] = [:]
        try execute(
            "SELECT asset_id, modified FROM backed_up WHERE destination = ?", [.text(destination)]
        ) { statement in
            result[String(cString: sqlite3_column_text(statement, 0))] = sqlite3_column_double(statement, 1)
        }
        return result
    }

    /// Follows the backup folder when it moves.
    public func move(from old: String, to new: String) throws {
        try execute("UPDATE OR REPLACE backed_up SET destination = ? WHERE destination = ?", [.text(new), .text(old)])
    }

    private func execute(_ sql: String, _ values: [Value], row: (OpaquePointer) -> Void = { _ in }) throws {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw LedgerError(message: String(cString: sqlite3_errmsg(database)))
        }
        // SQLite must copy the text: the Swift string is gone when the statement runs.
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in values.enumerated() {
            let position = Int32(index + 1)
            let status = switch value {
            case .text(let text): sqlite3_bind_text(statement, position, text, -1, transient)
            case .real(let number): sqlite3_bind_double(statement, position, number)
            }
            guard status == SQLITE_OK else { throw LedgerError(message: String(cString: sqlite3_errmsg(database))) }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: row(statement)
            case SQLITE_DONE: return
            default: throw LedgerError(message: String(cString: sqlite3_errmsg(database)))
            }
        }
    }
}
