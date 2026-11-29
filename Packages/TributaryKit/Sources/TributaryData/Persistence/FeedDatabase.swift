import Foundation
import SQLite3
import TributaryModel

/// The on-disk feed: every loaded feed window (the "All" timeline and per-source ones), its paging
/// state, and a small key-value area. Plain SQLite (WAL) with JSON-encoded posts: reads are cheap
/// enough to run synchronously at launch, so the first frame can show last session's feed.
final class FeedDatabase: @unchecked Sendable {
    struct WindowState: Equatable {
        /// There may be posts between the newest stored post and the present.
        var hasNewer: Bool
        /// There may be posts older than the oldest stored post.
        var hasOlder: Bool
        /// Newest post date the reader has scrolled past (drives the "new posts" count).
        var newestSeen: Date?
    }

    private var db: OpaquePointer?
    private let lock = NSRecursiveLock()
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if sqlite3_open_v2(url.path(percentEncoded: false), &db,
                           SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) != SQLITE_OK {
            // A corrupt cache is not worth failing over: start from scratch.
            sqlite3_close(db)
            try? FileManager.default.removeItem(at: url)
            sqlite3_open_v2(url.path(percentEncoded: false), &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        }
        execute("PRAGMA journal_mode = WAL")
        execute("PRAGMA synchronous = NORMAL")
        execute("""
            CREATE TABLE IF NOT EXISTS posts (
                scope TEXT NOT NULL, chat_id INTEGER NOT NULL, post_key INTEGER NOT NULL, is_album INTEGER NOT NULL,
                sort_date INTEGER NOT NULL, sort_message INTEGER NOT NULL, payload BLOB NOT NULL,
                PRIMARY KEY (scope, chat_id, post_key, is_album))
            """)
        execute("CREATE INDEX IF NOT EXISTS posts_order ON posts (scope, sort_date DESC, chat_id DESC, sort_message DESC)")
        execute("""
            CREATE TABLE IF NOT EXISTS windows (
                scope TEXT PRIMARY KEY, has_newer INTEGER NOT NULL, has_older INTEGER NOT NULL, newest_seen REAL)
            """)
        execute("CREATE TABLE IF NOT EXISTS kv (key TEXT PRIMARY KEY, value BLOB NOT NULL)")
        logFootprint(url)
    }

    deinit { sqlite3_close(db) }

    // MARK: Windows

    /// Posts of a scope, newest first.
    func posts(scope: String) -> [Post] {
        lock.withLock {
            var result: [Post] = []
            query("SELECT payload FROM posts WHERE scope = ? ORDER BY sort_date DESC, chat_id DESC, sort_message DESC",
                  [.text(scope)]) { statement in
                if let data = Self.blob(statement, 0), let post = try? decoder.decode(Post.self, from: data) {
                    result.append(post)
                }
            }
            return result
        }
    }

    func windowState(scope: String) -> WindowState? {
        lock.withLock {
            var state: WindowState?
            query("SELECT has_newer, has_older, newest_seen FROM windows WHERE scope = ?", [.text(scope)]) { statement in
                let seen = sqlite3_column_type(statement, 2) == SQLITE_NULL ? nil
                    : Date(timeIntervalSince1970: sqlite3_column_double(statement, 2))
                state = WindowState(hasNewer: sqlite3_column_int(statement, 0) != 0,
                                    hasOlder: sqlite3_column_int(statement, 1) != 0, newestSeen: seen)
            }
            return state
        }
    }

    /// Applies one window change atomically.
    func commit(scope: String, upserting posts: [Post], deleting ids: [Post.ID], state: WindowState?, replacingAll: Bool = false) {
        lock.withLock {
            execute("BEGIN IMMEDIATE")
            if replacingAll { run("DELETE FROM posts WHERE scope = ?", [.text(scope)]) }
            for id in ids {
                run("DELETE FROM posts WHERE scope = ? AND chat_id = ? AND post_key = ? AND is_album = ?",
                    [.text(scope), .int(id.chatID), .int(id.key), .int(id.isAlbum ? 1 : 0)])
            }
            for post in posts {
                guard let payload = try? encoder.encode(post) else { continue }
                run("""
                    INSERT OR REPLACE INTO posts (scope, chat_id, post_key, is_album, sort_date, sort_message, payload)
                    VALUES (?, ?, ?, ?, ?, ?, ?)
                    """,
                    [.text(scope), .int(post.id.chatID), .int(post.id.key), .int(post.id.isAlbum ? 1 : 0),
                     .int(Int64(post.date.timeIntervalSince1970)), .int(post.anchorMessageID), .blob(payload)])
            }
            if let state {
                run("INSERT OR REPLACE INTO windows (scope, has_newer, has_older, newest_seen) VALUES (?, ?, ?, ?)",
                    [.text(scope), .int(state.hasNewer ? 1 : 0), .int(state.hasOlder ? 1 : 0),
                     state.newestSeen.map { Value.double($0.timeIntervalSince1970) } ?? Value.null])
            }
            execute("COMMIT")
        }
    }

    func removeScopes(except keep: Set<String>) {
        lock.withLock {
            var scopes: [String] = []
            query("SELECT scope FROM windows", []) { statement in
                if let text = sqlite3_column_text(statement, 0) { scopes.append(String(cString: text)) }
            }
            for scope in scopes where !keep.contains(scope) {
                run("DELETE FROM posts WHERE scope = ?", [.text(scope)])
                run("DELETE FROM windows WHERE scope = ?", [.text(scope)])
            }
        }
    }

    // MARK: Key-value

    func value<T: Decodable>(_ type: T.Type, forKey key: String) -> T? {
        lock.withLock {
            var data: Data?
            query("SELECT value FROM kv WHERE key = ?", [.text(key)]) { data = Self.blob($0, 0) }
            return data.flatMap { try? decoder.decode(T.self, from: $0) }
        }
    }

    func setValue<T: Encodable>(_ value: T?, forKey key: String) {
        lock.withLock {
            if let value, let data = try? encoder.encode(value) {
                run("INSERT OR REPLACE INTO kv (key, value) VALUES (?, ?)", [.text(key), .blob(data)])
            } else {
                run("DELETE FROM kv WHERE key = ?", [.text(key)])
            }
        }
    }

    /// Forget everything (logging out).
    func wipe() {
        lock.withLock {
            execute("DELETE FROM posts")
            execute("DELETE FROM windows")
            execute("DELETE FROM kv")
        }
    }

    // MARK: SQLite plumbing

    private enum Value {
        case text(String), int(Int64), double(Double), blob(Data), null
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func execute(_ sql: String) {
        sqlite3_exec(db, sql, nil, nil, nil)
    }

    private func prepare(_ sql: String, _ values: [Value]) -> OpaquePointer? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        for (index, value) in values.enumerated() {
            let position = Int32(index + 1)
            switch value {
            case .text(let text): sqlite3_bind_text(statement, position, text, -1, Self.transient)
            case .int(let int): sqlite3_bind_int64(statement, position, int)
            case .double(let double): sqlite3_bind_double(statement, position, double)
            case .blob(let data):
                _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, position, $0.baseAddress, Int32($0.count), Self.transient) }
            case .null: sqlite3_bind_null(statement, position)
            }
        }
        return statement
    }

    private func run(_ sql: String, _ values: [Value]) {
        guard let statement = prepare(sql, values) else { return }
        sqlite3_step(statement)
        sqlite3_finalize(statement)
    }

    private func query(_ sql: String, _ values: [Value], row: (OpaquePointer) -> Void) {
        guard let statement = prepare(sql, values) else { return }
        while sqlite3_step(statement) == SQLITE_ROW { row(statement) }
        sqlite3_finalize(statement)
    }

    private static func blob(_ statement: OpaquePointer, _ column: Int32) -> Data? {
        guard let bytes = sqlite3_column_blob(statement, column) else { return nil }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, column)))
    }

    /// Audit: per-source windows are never removed, so the cache may only grow.
    private func logFootprint(_ url: URL) {
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))[.size] as? Int) ?? 0
        let wal = (try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false) + "-wal")[.size] as? Int) ?? 0
        var statement: OpaquePointer?
        var scopes = 0, posts = 0
        if sqlite3_prepare_v2(db, "SELECT COUNT(DISTINCT scope), COUNT(*) FROM posts", -1, &statement, nil) == SQLITE_OK,
           sqlite3_step(statement) == SQLITE_ROW {
            scopes = Int(sqlite3_column_int64(statement, 0))
            posts = Int(sqlite3_column_int64(statement, 1))
        }
        sqlite3_finalize(statement)
        AuditLog.logger.notice("[db-growth] feed cache: \(bytes / 1024) KB (+\(wal / 1024) KB WAL), \(scopes) timelines, \(posts) stored posts")
    }
}
