import Foundation
import SQLite3

// ---------------------------------------------------------------------------
// Minimal SQLite wrapper + Sidekick's own database (notes, checklists,
// captured notifications, sync log, key-values). Everything stays on disk.
// ---------------------------------------------------------------------------

final class SidekickDB {
    private var handle: OpaquePointer?
    let path: String

    init(path: String) throws {
        self.path = path
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK else {
            let msg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            sqlite3_close(handle)
            throw NSError(domain: "SidekickDB", code: 1, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        run("PRAGMA journal_mode=WAL;")
        run("PRAGMA synchronous=NORMAL;")
        migrate()
    }

    deinit { sqlite3_close(handle) }

    // MARK: - Low level

    @discardableResult
    private func run(_ sql: String, _ bindings: [Any?] = []) -> Bool {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else {
            Log.error("sqlite prepare failed: \(sql) — \(String(cString: sqlite3_errmsg(handle)))")
            return false
        }
        defer { sqlite3_finalize(stmt) }
        for (i, value) in bindings.enumerated() {
            let idx = Int32(i + 1)
            switch value {
            case nil:            sqlite3_bind_null(stmt, idx)
            case let v as Int:   sqlite3_bind_int64(stmt, idx, Int64(v))
            case let v as Int64: sqlite3_bind_int64(stmt, idx, v)
            case let v as Double: sqlite3_bind_double(stmt, idx, v)
            case let v as Bool:  sqlite3_bind_int(stmt, idx, v ? 1 : 0)
            case let v as String:
                v.withCString { ptr in _ = sqlite3_bind_text(stmt, idx, ptr, -1, SQLITE_TRANSIENT) }
            case let v as Date:  sqlite3_bind_double(stmt, idx, v.timeIntervalSince1970)
            default:             sqlite3_bind_null(stmt, idx)
            }
        }
        return sqlite3_step(stmt) == SQLITE_DONE
    }

    private func rows(_ sql: String, _ bindings: [Any?] = []) -> [[String: Any]] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else {
            Log.error("sqlite prepare failed: \(sql)")
            return []
        }
        defer { sqlite3_finalize(stmt) }
        for (i, value) in bindings.enumerated() {
            let idx = Int32(i + 1)
            switch value {
            case nil:             sqlite3_bind_null(stmt, idx)
            case let v as Int:    sqlite3_bind_int64(stmt, idx, Int64(v))
            case let v as Int64:  sqlite3_bind_int64(stmt, idx, v)
            case let v as Double: sqlite3_bind_double(stmt, idx, v)
            case let v as Bool:   sqlite3_bind_int(stmt, idx, v ? 1 : 0)
            case let v as String:
                v.withCString { ptr in _ = sqlite3_bind_text(stmt, idx, ptr, -1, SQLITE_TRANSIENT) }
            case let v as Date:   sqlite3_bind_double(stmt, idx, v.timeIntervalSince1970)
            default:              sqlite3_bind_null(stmt, idx)
            }
        }
        var result: [[String: Any]] = []
        let cols = sqlite3_column_count(stmt)
        while sqlite3_step(stmt) == SQLITE_ROW {
            var row: [String: Any] = [:]
            for c in 0..<cols {
                let name = String(cString: sqlite3_column_name(stmt, c))
                switch sqlite3_column_type(stmt, c) {
                case SQLITE_INTEGER: row[name] = Int(sqlite3_column_int64(stmt, c))
                case SQLITE_FLOAT:   row[name] = sqlite3_column_double(stmt, c)
                case SQLITE_TEXT:
                    let n = Int(sqlite3_column_bytes(stmt, c))
                    if let p = sqlite3_column_text(stmt, c) {
                        row[name] = String(decoding: UnsafeBufferPointer(start: p, count: n), as: UTF8.self)
                    } else {
                        row[name] = ""
                    }
                default:             row[name] = nil
                }
            }
            result.append(row)
        }
        return result
    }

    // MARK: - Migrations

    private func migrate() {
        run("""
        CREATE TABLE IF NOT EXISTS notifications (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            uuid TEXT UNIQUE,
            app_id TEXT,
            ts REAL,
            title TEXT,
            subtitle TEXT,
            body TEXT,
            processed INTEGER DEFAULT 0
        );
        """)
        run("""
        CREATE TABLE IF NOT EXISTS notes (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            notification_id INTEGER,
            ts REAL,
            app_id TEXT,
            source TEXT,
            summary TEXT,
            raw TEXT,
            actionable INTEGER DEFAULT 1,
            event_ref TEXT
        );
        """)
        run("""
        CREATE TABLE IF NOT EXISTS checklist (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            note_id INTEGER,
            text TEXT,
            done INTEGER DEFAULT 0,
            pos INTEGER DEFAULT 0
        );
        """)
        run("""
        CREATE TABLE IF NOT EXISTS sync_log (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            ts REAL,
            kind TEXT,
            detail TEXT
        );
        """)
        run("""
        CREATE TABLE IF NOT EXISTS kv (
            key TEXT PRIMARY KEY,
            value TEXT
        );
        """)
        run("CREATE INDEX IF NOT EXISTS idx_notes_ts ON notes(ts DESC);")
        run("CREATE INDEX IF NOT EXISTS idx_checklist_note ON checklist(note_id);")
    }

    // MARK: - Key/value

    func kv(_ key: String) -> String? {
        rows("SELECT value FROM kv WHERE key = ?", [key]).first?["value"] as? String
    }

    func setKV(_ key: String, _ value: String) {
        run("INSERT INTO kv(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", [key, value])
    }

    // MARK: - Captured notifications

    /// Returns row id, or nil when the uuid was already stored.
    func insertNotification(uuid: String, appID: String, ts: Date, title: String, subtitle: String?, body: String) -> Int64? {
        let existing = rows("SELECT id FROM notifications WHERE uuid = ?", [uuid])
        if let id = existing.first?["id"] as? Int { return Int64(id) }
        guard run("INSERT INTO notifications(uuid,app_id,ts,title,subtitle,body) VALUES(?,?,?,?,?,?)",
                  [uuid, appID, ts.timeIntervalSince1970, title, subtitle, body]) else { return nil }
        return Int64(lastInsertRowID())
    }

    func unprocessedNotifications(limit: Int = 20) -> [[String: Any]] {
        rows("SELECT * FROM notifications WHERE processed = 0 ORDER BY ts ASC LIMIT ?", [limit])
    }

    func markNotificationsProcessed(_ ids: [Int64]) {
        guard !ids.isEmpty else { return }
        let placeholders = ids.map { _ in "?" }.joined(separator: ",")
        run("UPDATE notifications SET processed = 1 WHERE id IN (\(placeholders))", ids.map { $0 as Any? })
    }

    func notificationCountSince(_ date: Date) -> Int {
        rows("SELECT COUNT(*) AS c FROM notifications WHERE ts >= ?", [date.timeIntervalSince1970])
            .first?["c"] as? Int ?? 0
    }

    // MARK: - Notes & checklists

    struct CheckItem: Identifiable, Hashable {
        let id: Int
        var text: String
        var done: Bool
    }

    struct NoteRow: Identifiable, Hashable {
        let id: Int
        let ts: Date
        let appID: String
        let source: String
        let summary: String
        let raw: String
        let actionable: Bool
        let eventRef: String?
        var checklist: [CheckItem]
    }

    @discardableResult
    func insertNote(notificationID: Int64?, ts: Date, appID: String, source: String,
                    summary: String, raw: String, actionable: Bool,
                    eventRef: String?, checklist: [String]) -> Int64? {
        guard run("""
            INSERT INTO notes(notification_id,ts,app_id,source,summary,raw,actionable,event_ref)
            VALUES(?,?,?,?,?,?,?,?)
            """,
            [notificationID as Any?, ts.timeIntervalSince1970, appID, source, summary, raw,
             actionable ? 1 : 0, eventRef as Any?]) else { return nil }
        let noteID = Int64(lastInsertRowID())
        for (i, item) in checklist.enumerated() {
            run("INSERT INTO checklist(note_id,text,done,pos) VALUES(?,?,0,?)", [noteID, item, i])
        }
        return noteID
    }

    func addChecklistItems(noteID: Int64, items: [String]) {
        let start = rows("SELECT COALESCE(MAX(pos)+1,0) AS p FROM checklist WHERE note_id = ?", [noteID])
            .first?["p"] as? Int ?? 0
        for (i, item) in items.enumerated() {
            run("INSERT INTO checklist(note_id,text,done,pos) VALUES(?,?,0,?)", [noteID, item, start + i])
        }
    }

    func setChecklistDone(_ id: Int, done: Bool) {
        run("UPDATE checklist SET done = ? WHERE id = ?", [done ? 1 : 0, id])
    }

    func deleteChecklistItem(_ id: Int) {
        run("DELETE FROM checklist WHERE id = ?", [id])
    }

    func deleteNote(_ id: Int64) {
        run("DELETE FROM checklist WHERE note_id = ?", [id])
        run("DELETE FROM notes WHERE id = ?", [id])
    }

    /// Deletes captured data older than `cutoff`; returns rows removed.
    /// Calendar events live in EventKit, not here, and are never touched.
    func cleanup(before cutoff: Date) -> Int {
        let ts = cutoff.timeIntervalSince1970
        let notifs = rows("SELECT COUNT(*) AS c FROM notifications WHERE ts < ?", [ts])
            .first?["c"] as? Int ?? 0
        let oldNoteIDs = rows("SELECT id FROM notes WHERE ts < ?", [ts])
            .compactMap { $0["id"] as? Int }
        var items = 0
        var notes = rows("SELECT COUNT(*) AS c FROM notes WHERE ts < ?", [ts])
            .first?["c"] as? Int ?? 0
        if !oldNoteIDs.isEmpty {
            let placeholders = oldNoteIDs.map { _ in "?" }.joined(separator: ",")
            items = rows("SELECT COUNT(*) AS c FROM checklist WHERE note_id IN (\(placeholders))",
                         oldNoteIDs.map { $0 as Any? })
                .first?["c"] as? Int ?? 0
            run("DELETE FROM checklist WHERE note_id IN (\(placeholders))",
                oldNoteIDs.map { $0 as Any? })
        }
        let logs = rows("SELECT COUNT(*) AS c FROM sync_log WHERE ts < ?", [ts])
            .first?["c"] as? Int ?? 0
        run("DELETE FROM notifications WHERE ts < ?", [ts])
        run("DELETE FROM notes WHERE ts < ?", [ts])
        run("DELETE FROM sync_log WHERE ts < ?", [ts])
        if notes == 0 { notes = oldNoteIDs.count }
        return notifs + items + notes + logs
    }

    func notes(search: String = "", appFilter: String? = nil, limit: Int = 200) -> [NoteRow] {
        var sql = "SELECT * FROM notes WHERE 1=1"
        var bindings: [Any?] = []
        if !search.isEmpty {
            sql += " AND (summary LIKE ? OR raw LIKE ? OR source LIKE ?)"
            let pat = "%\(search)%"
            bindings += [pat, pat, pat]
        }
        if let appFilter, appFilter != "all" {
            sql += " AND app_id = ?"
            bindings.append(appFilter)
        }
        sql += " ORDER BY ts DESC LIMIT \(limit)"
        let noteRows = rows(sql, bindings)
        return noteRows.map { r in
            let id = r["id"] as? Int ?? 0
            let items = rows("SELECT * FROM checklist WHERE note_id = ? ORDER BY pos", [id]).map { c in
                CheckItem(id: c["id"] as? Int ?? 0,
                          text: c["text"] as? String ?? "",
                          done: (c["done"] as? Int ?? 0) == 1)
            }
            return NoteRow(
                id: id,
                ts: Date(timeIntervalSince1970: r["ts"] as? Double ?? 0),
                appID: r["app_id"] as? String ?? "",
                source: r["source"] as? String ?? "",
                summary: r["summary"] as? String ?? "",
                raw: r["raw"] as? String ?? "",
                actionable: (r["actionable"] as? Int ?? 1) == 1,
                eventRef: r["event_ref"] as? String,
                checklist: items)
        }
    }

    func distinctApps() -> [String] {
        rows("SELECT DISTINCT app_id FROM notes ORDER BY app_id").compactMap { $0["app_id"] as? String }
    }

    // MARK: - Sync log

    func logSync(kind: String, detail: String) {
        run("INSERT INTO sync_log(ts,kind,detail) VALUES(?,?,?)", [Date().timeIntervalSince1970, kind, detail])
        // keep the log small
        run("""
            DELETE FROM sync_log WHERE id NOT IN (
                SELECT id FROM sync_log ORDER BY id DESC LIMIT 500
            )
            """)
    }

    func syncLog(limit: Int = 50) -> [(ts: Date, kind: String, detail: String)] {
        rows("SELECT * FROM sync_log ORDER BY id DESC LIMIT ?", [limit]).map {
            (ts: Date(timeIntervalSince1970: $0["ts"] as? Double ?? 0),
             kind: $0["kind"] as? String ?? "",
             detail: $0["detail"] as? String ?? "")
        }
    }

    private func lastInsertRowID() -> Int64 {
        sqlite3_last_insert_rowid(handle)
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)