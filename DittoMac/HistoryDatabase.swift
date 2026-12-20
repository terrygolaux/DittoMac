import Foundation
import SQLite3

/// The history on disk, in SQLite: one row per entry, so a copy writes a row or two
/// instead of the whole history.
///
/// Each row holds the entry encoded as JSON, so older entries keep decoding as `ClipItem` evolves,
/// and a `seq` that orders the history: the higher, the closer to the top. The database remembers
/// what it last wrote and `sync` only writes the difference.
final class HistoryDatabase {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    private static let schemaVersion: Int32 = 1
    /// SQLITE_TRANSIENT: SQLite copies the bound bytes.
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private var db: OpaquePointer?
    /// What the file holds, as of the last successful `load` or `sync`.
    private var stored: [UUID: (item: ClipItem, seq: Int64)] = [:]
    private var maxSeq: Int64 = 0
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(url: URL) throws {
        try open(url, flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
        do {
            // WAL: a write only appends to the log; NORMAL stays consistent after a crash.
            try execute("PRAGMA journal_mode = WAL")
            try execute("PRAGMA synchronous = NORMAL")
            try migrate()
        } catch {
            sqlite3_close_v2(db)
            db = nil
            throw error
        }
    }

    deinit {
        sqlite3_close_v2(db)
    }

    /// Reads every entry, top of the history first, without ever writing: no migration, and rows
    /// that no longer decode are skipped, not deleted. For other processes, while the app runs or not.
    static func readItems(at url: URL) throws -> [ClipItem] {
        try HistoryDatabase(readingAt: url).readRows()
    }

    private init(readingAt url: URL) throws {
        // Not SQLITE_OPEN_READONLY, which cannot open a WAL database closed without its -wal file.
        // Without SQLITE_OPEN_CREATE a missing file stays missing, and query_only refuses any change.
        try open(url, flags: SQLITE_OPEN_READWRITE)
        try execute("PRAGMA query_only = ON")
        let version = try userVersion()
        guard version == Self.schemaVersion else {
            throw Failure(description: "unsupported schema version \(version)")
        }
    }

    var isEmpty: Bool { stored.isEmpty }

    /// Reads every entry, top of the history first. Rows that no longer decode are deleted.
    func load() throws -> [ClipItem] {
        let statement = try prepare("SELECT id, seq, data FROM items ORDER BY seq DESC")
        defer { sqlite3_finalize(statement) }
        var items: [ClipItem] = []
        var unreadable: [String] = []
        stored = [:]
        maxSeq = 0
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { break }
            guard result == SQLITE_ROW else { throw error() }
            let id = String(cString: sqlite3_column_text(statement, 0))
            let seq = sqlite3_column_int64(statement, 1)
            let data = Data(bytes: sqlite3_column_blob(statement, 2), count: Int(sqlite3_column_bytes(statement, 2)))
            maxSeq = max(maxSeq, seq)
            guard let item = try? decoder.decode(ClipItem.self, from: data), item.id.uuidString == id else {
                unreadable.append(id)
                continue
            }
            items.append(item)
            stored[item.id] = (item, seq)
        }
        if !unreadable.isEmpty {
            try transaction {
                let delete = try prepare("DELETE FROM items WHERE id = ?")
                defer { sqlite3_finalize(delete) }
                for id in unreadable { try run(delete) { bind(id, at: 1, in: delete) } }
            }
        }
        return items
    }

    /// Writes what changed since the last `load` or `sync` so the file holds `items`, in that order,
    /// in one transaction. On failure nothing is written and the next call tries again.
    /// Returns the number of rows written or deleted.
    @discardableResult
    func sync(_ items: [ClipItem]) throws -> Int {
        var next: [UUID: (item: ClipItem, seq: Int64)] = [:]
        next.reserveCapacity(items.count)
        var nextMaxSeq = maxSeq
        var upserts: [(item: ClipItem, seq: Int64)] = []
        // From the bottom up, an entry keeps its seq while it stays above the one below it;
        // one moved to the top takes a new seq, the others are left alone.
        var below = Int64.min
        for item in items.reversed() {
            let old = stored[item.id]
            let seq: Int64
            if let old, old.seq > below {
                seq = old.seq
            } else {
                nextMaxSeq += 1
                seq = nextMaxSeq
            }
            below = seq
            next[item.id] = (item, seq)
            if old?.seq != seq || old?.item != item { upserts.append((item, seq)) }
        }
        let deletions = stored.keys.filter { next[$0] == nil }
        guard !upserts.isEmpty || !deletions.isEmpty else { return 0 }

        try transaction {
            let upsert = try prepare("""
                INSERT INTO items (id, seq, data) VALUES (?, ?, ?)
                ON CONFLICT (id) DO UPDATE SET seq = excluded.seq, data = excluded.data
                """)
            defer { sqlite3_finalize(upsert) }
            for (item, seq) in upserts {
                let data = try encoder.encode(item)
                try run(upsert) {
                    bind(item.id.uuidString, at: 1, in: upsert)
                    sqlite3_bind_int64(upsert, 2, seq)
                    _ = data.withUnsafeBytes { sqlite3_bind_blob(upsert, 3, $0.baseAddress, Int32($0.count), Self.transient) }
                }
            }
            let delete = try prepare("DELETE FROM items WHERE id = ?")
            defer { sqlite3_finalize(delete) }
            for id in deletions { try run(delete) { bind(id.uuidString, at: 1, in: delete) } }
        }
        stored = next
        maxSeq = nextMaxSeq
        return upserts.count + deletions.count
    }

    private func readRows() throws -> [ClipItem] {
        let statement = try prepare("SELECT data FROM items ORDER BY seq DESC")
        defer { sqlite3_finalize(statement) }
        var items: [ClipItem] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { return items }
            guard result == SQLITE_ROW else { throw error() }
            let data = Data(bytes: sqlite3_column_blob(statement, 0), count: Int(sqlite3_column_bytes(statement, 0)))
            if let item = try? decoder.decode(ClipItem.self, from: data) { items.append(item) }
        }
    }

    // MARK: SQLite

    private func open(_ url: URL, flags: Int32) throws {
        guard sqlite3_open_v2(url.path, &db, flags | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            let failure = Failure(description: db.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed")
            sqlite3_close_v2(db)
            db = nil
            throw failure
        }
        // A second instance holding a write lock is waited for, not taken for a broken file.
        sqlite3_busy_timeout(db, 2000)
    }

    private func migrate() throws {
        let version = try userVersion()
        guard version < Self.schemaVersion else { return }
        try transaction {
            if version < 1 {
                try execute("""
                    CREATE TABLE IF NOT EXISTS items (
                        id TEXT PRIMARY KEY NOT NULL,
                        seq INTEGER NOT NULL,
                        data BLOB NOT NULL
                    ) WITHOUT ROWID
                    """)
                try execute("CREATE INDEX IF NOT EXISTS items_seq ON items (seq)")
            }
            try execute("PRAGMA user_version = \(Self.schemaVersion)")
        }
    }

    private func userVersion() throws -> Int32 {
        let statement = try prepare("PRAGMA user_version")
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { throw error() }
        return sqlite3_column_int(statement, 0)
    }

    private func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try body()
            try execute("COMMIT")
        } catch {
            sqlite3_exec(db, "ROLLBACK", nil, nil, nil)
            throw error
        }
    }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw error() }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw error() }
        return statement
    }

    /// Binds with `bindings`, runs the statement once and resets it for the next run.
    private func run(_ statement: OpaquePointer?, _ bindings: () -> Void) throws {
        defer {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
        }
        bindings()
        guard sqlite3_step(statement) == SQLITE_DONE else { throw error() }
    }

    private func bind(_ text: String, at index: Int32, in statement: OpaquePointer?) {
        sqlite3_bind_text(statement, index, text, -1, Self.transient)
    }

    private func error() -> Failure {
        Failure(description: db.map { String(cString: sqlite3_errmsg($0)) } ?? "no database")
    }
}
