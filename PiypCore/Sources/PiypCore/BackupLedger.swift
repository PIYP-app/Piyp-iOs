import Foundation
import SQLite3

/// Local record of what has been backed up. The remote copy stays the reference: losing this
/// database only costs a new comparison, never a duplicate upload.
public actor BackupLedger {
    public struct LedgerError: Error, LocalizedError {
        public let message: String
        public var errorDescription: String? { "Historique de sauvegarde illisible : \(message)" }
    }

    /// How the last backups ended, which has to be known after the app was closed.
    public struct LastRun: Sendable, Equatable {
        /// End of the last backup that saved everything.
        public let completed: Date?
        /// What went wrong since then.
        public let problem: String?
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
            CREATE TABLE IF NOT EXISTS attempts (
                destination TEXT NOT NULL,
                asset_id TEXT NOT NULL,
                count INTEGER NOT NULL,
                PRIMARY KEY (destination, asset_id)
            ) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS last_run (
                destination TEXT NOT NULL PRIMARY KEY,
                completed REAL NOT NULL,
                problem TEXT NOT NULL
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
        for table in ["backed_up", "attempts", "last_run"] {
            try execute("UPDATE OR REPLACE \(table) SET destination = ? WHERE destination = ?", [.text(new), .text(old)])
        }
    }

    // MARK: - Attempts

    /// To call before sending an asset, so that one that crashes the app counts too.
    public func recordAttempt(_ assetID: String, destination: String) throws {
        try execute(
            """
            INSERT INTO attempts (destination, asset_id, count) VALUES (?, ?, 1)
            ON CONFLICT (destination, asset_id) DO UPDATE SET count = count + 1
            """, [.text(destination), .text(assetID)])
    }

    public func clearAttempts(_ assetID: String, destination: String) throws {
        try execute("DELETE FROM attempts WHERE destination = ? AND asset_id = ?", [.text(destination), .text(assetID)])
    }

    /// How many times each asset was started without being saved.
    public func attempts(destination: String) throws -> [String: Int] {
        var result: [String: Int] = [:]
        try execute("SELECT asset_id, count FROM attempts WHERE destination = ?", [.text(destination)]) { statement in
            result[String(cString: sqlite3_column_text(statement, 0))] = Int(sqlite3_column_int64(statement, 1))
        }
        return result
    }

    // MARK: - Last run

    /// - Parameter problem: nil when everything was saved.
    public func recordRun(at date: Date, problem: String?, destination: String) throws {
        if let problem {
            try execute(
                """
                INSERT INTO last_run (destination, completed, problem) VALUES (?, 0, ?)
                ON CONFLICT (destination) DO UPDATE SET problem = excluded.problem
                """, [.text(destination), .text(problem)])
        } else {
            try execute(
                "INSERT OR REPLACE INTO last_run (destination, completed, problem) VALUES (?, ?, '')",
                [.text(destination), .real(date.timeIntervalSinceReferenceDate)])
        }
    }

    public func lastRun(destination: String) throws -> LastRun? {
        var result: LastRun?
        try execute("SELECT completed, problem FROM last_run WHERE destination = ?", [.text(destination)]) { statement in
            let completed = sqlite3_column_double(statement, 0)
            let problem = String(cString: sqlite3_column_text(statement, 1))
            result = LastRun(
                completed: completed == 0 ? nil : Date(timeIntervalSinceReferenceDate: completed),
                problem: problem.isEmpty ? nil : problem)
        }
        return result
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
