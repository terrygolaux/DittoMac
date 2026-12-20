import CryptoKit
import Foundation
import SQLite3

/// The history on disk, in SQLite: one row per entry, so a copy writes a row or two
/// instead of the whole history.
///
/// Each row holds the entry encoded as JSON, so older entries keep decoding as `ClipItem` evolves,
/// then encrypted, and a `seq` that orders the history: the higher, the closer to the top. The database remembers
/// what it last wrote and `sync` only writes the difference.
final class HistoryDatabase {
    struct Failure: Error, CustomStringConvertible {
        let description: String
        var code: Int32 = SQLITE_ERROR
        var isWrongKey = false

        /// Retrying cannot help: the file is damaged, or was encrypted with another key.
        var isUnreadable: Bool { isWrongKey || code == SQLITE_CORRUPT || code == SQLITE_NOTADB }
    }

    /// 1 held plain JSON in `items`; 2 holds it encrypted in `entries`.
    private static let schemaVersion: Int32 = 2
    /// Sealed into `meta`, to tell a wrong key from damaged rows.
    private static let keyCheck = "key-check"
    /// SQLITE_TRANSIENT: SQLite copies the bound bytes.
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private var db: OpaquePointer?
    private let cipher: HistoryCipher
    /// What the file holds, as of the last successful `load` or `sync`.
    private var stored: [UUID: (item: ClipItem, seq: Int64)] = [:]
    private var maxSeq: Int64 = 0
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(url: URL, cipher: HistoryCipher) throws {
        self.cipher = cipher
        try open(url, flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
        do {
            // WAL: a write only appends to the log; NORMAL stays consistent after a crash.
            try execute("PRAGMA journal_mode = WAL")
            try execute("PRAGMA synchronous = NORMAL")
            // Deleted content is overwritten with zeros rather than left in free pages.
            try execute("PRAGMA secure_delete = ON")
            try migrate()
            try checkKey()
            try scrubIfNeeded()
            // Also empties a log left by a crash, which may hold what was deleted since.
            try execute("PRAGMA wal_checkpoint(TRUNCATE)")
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
    static func readItems(at url: URL, cipher: HistoryCipher) throws -> [ClipItem] {
        try HistoryDatabase(readingAt: url, cipher: cipher).readRows()
    }

    /// Whether the file holds an encrypted history, which only its key can read.
    static func isEncrypted(at url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        // The cipher is not used to read the version.
        let database = HistoryDatabase(cipher: HistoryCipher(key: .init(size: .bits256)))
        guard (try? database.open(url, flags: SQLITE_OPEN_READWRITE)) != nil else { return false }
        return (try? database.userVersion()) ?? 0 >= 2
    }

    private init(cipher: HistoryCipher) {
        self.cipher = cipher
    }

    private init(readingAt url: URL, cipher: HistoryCipher) throws {
        self.cipher = cipher
        // Not SQLITE_OPEN_READONLY, which cannot open a WAL database closed without its -wal file.
        // Without SQLITE_OPEN_CREATE a missing file stays missing, and query_only refuses any change.
        try open(url, flags: SQLITE_OPEN_READWRITE)
        try execute("PRAGMA query_only = ON")
        let version = try userVersion()
        guard version == Self.schemaVersion else {
            throw Failure(description: version < Self.schemaVersion
                ? "the history is not encrypted yet: open Ditto Mac once"
                : "unsupported schema version \(version)")
        }
        try checkKey()
    }

    var isEmpty: Bool { stored.isEmpty }

    /// Reads every entry, top of the history first. Rows that no longer decode are deleted.
    func load() throws -> [ClipItem] {
        let statement = try prepare("SELECT id, seq, data FROM entries ORDER BY seq DESC")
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
            let data = blob(statement, 2)
            maxSeq = max(maxSeq, seq)
            guard let item = try? decode(data, id: id), item.id.uuidString == id else {
                unreadable.append(id)
                continue
            }
            items.append(item)
            stored[item.id] = (item, seq)
        }
        if !unreadable.isEmpty {
            try transaction {
                let delete = try prepare("DELETE FROM entries WHERE id = ?")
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
                INSERT INTO entries (id, seq, data) VALUES (?, ?, ?)
                ON CONFLICT (id) DO UPDATE SET seq = excluded.seq, data = excluded.data
                """)
            defer { sqlite3_finalize(upsert) }
            for (item, seq) in upserts {
                let data = try cipher.seal(encoder.encode(item), context: item.id.uuidString)
                try run(upsert) {
                    bind(item.id.uuidString, at: 1, in: upsert)
                    sqlite3_bind_int64(upsert, 2, seq)
                    bind(data, at: 3, in: upsert)
                }
            }
            let delete = try prepare("DELETE FROM entries WHERE id = ?")
            defer { sqlite3_finalize(delete) }
            for id in deletions { try run(delete) { bind(id.uuidString, at: 1, in: delete) } }
        }
        stored = next
        maxSeq = nextMaxSeq
        return upserts.count + deletions.count
    }

    private func readRows() throws -> [ClipItem] {
        let statement = try prepare("SELECT id, data FROM entries ORDER BY seq DESC")
        defer { sqlite3_finalize(statement) }
        var items: [ClipItem] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { return items }
            guard result == SQLITE_ROW else { throw error() }
            let id = String(cString: sqlite3_column_text(statement, 0))
            if let item = try? decode(blob(statement, 1), id: id) { items.append(item) }
        }
    }

    private func decode(_ data: Data, id: String) throws -> ClipItem {
        try decoder.decode(ClipItem.self, from: cipher.open(data, context: id))
    }

    // MARK: SQLite

    private func open(_ url: URL, flags: Int32) throws {
        guard sqlite3_open_v2(url.path, &db, flags | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            let failure = error()
            sqlite3_close_v2(db)
            db = nil
            throw failure
        }
        // A second instance holding a write lock is waited for, not taken for a broken file.
        sqlite3_busy_timeout(db, 2000)
    }

    private func migrate() throws {
        guard try userVersion() < Self.schemaVersion else { return }
        try transaction {
            // Read again under the write lock: another instance may have migrated meanwhile.
            let version = try userVersion()
            guard version < Self.schemaVersion else { return }
            try execute("""
                CREATE TABLE entries (
                    id TEXT PRIMARY KEY NOT NULL,
                    seq INTEGER NOT NULL,
                    data BLOB NOT NULL
                ) WITHOUT ROWID
                """)
            try execute("CREATE INDEX entries_seq ON entries (seq)")
            try execute("CREATE TABLE meta (name TEXT PRIMARY KEY NOT NULL, value BLOB NOT NULL) WITHOUT ROWID")
            try setMeta(Self.keyCheck, cipher.seal(Data(), context: Self.keyCheck))
            if version == 1 {
                try encryptPlainRows()
                try execute("DROP TABLE items")
                // Cleared once the file has been rewritten, which cannot happen inside a transaction.
                try setMeta("scrub", Data())
            }
            try execute("PRAGMA user_version = \(Self.schemaVersion)")
        }
    }

    private func encryptPlainRows() throws {
        let select = try prepare("SELECT id, seq, data FROM items")
        defer { sqlite3_finalize(select) }
        let insert = try prepare("INSERT INTO entries (id, seq, data) VALUES (?, ?, ?)")
        defer { sqlite3_finalize(insert) }
        while true {
            let result = sqlite3_step(select)
            if result == SQLITE_DONE { return }
            guard result == SQLITE_ROW else { throw error() }
            let id = String(cString: sqlite3_column_text(select, 0))
            let data = try cipher.seal(blob(select, 2), context: id)
            try run(insert) {
                bind(id, at: 1, in: insert)
                sqlite3_bind_int64(insert, 2, sqlite3_column_int64(select, 1))
                bind(data, at: 3, in: insert)
            }
        }
    }

    private func checkKey() throws {
        let statement = try prepare("SELECT value FROM meta WHERE name = '\(Self.keyCheck)'")
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW,
              (try? cipher.open(blob(statement, 0), context: Self.keyCheck)) != nil else {
            throw Failure(description: "the history was encrypted with another key", isWrongKey: true)
        }
    }

    /// Rewrites the whole file after a migration, so no plain text is left in pages freed
    /// before `secure_delete`. A crash or a failure leaves it to the next launch.
    private func scrubIfNeeded() throws {
        let statement = try prepare("SELECT 1 FROM meta WHERE name = 'scrub'")
        let needed = sqlite3_step(statement) == SQLITE_ROW
        sqlite3_finalize(statement)
        guard needed else { return }
        try execute("VACUUM")
        try execute("DELETE FROM meta WHERE name = 'scrub'")
    }

    private func setMeta(_ name: String, _ value: Data) throws {
        let statement = try prepare("INSERT INTO meta (name, value) VALUES (?, ?)")
        defer { sqlite3_finalize(statement) }
        try run(statement) {
            bind(name, at: 1, in: statement)
            bind(value, at: 2, in: statement)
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

    private func bind(_ data: Data, at index: Int32, in statement: OpaquePointer?) {
        // An empty blob has no base address, which would bind NULL.
        if data.isEmpty {
            sqlite3_bind_zeroblob(statement, index, 0)
        } else {
            _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, index, $0.baseAddress, Int32($0.count), Self.transient) }
        }
    }

    private func blob(_ statement: OpaquePointer?, _ column: Int32) -> Data {
        guard let bytes = sqlite3_column_blob(statement, column) else { return Data() }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, column)))
    }

    private func error() -> Failure {
        Failure(description: db.map { String(cString: sqlite3_errmsg($0)) } ?? "no database",
                code: db.map { sqlite3_errcode($0) } ?? SQLITE_ERROR)
    }
}
