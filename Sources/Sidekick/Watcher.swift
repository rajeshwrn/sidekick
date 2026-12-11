import Foundation
import SQLite3

// ---------------------------------------------------------------------------
// NotificationWatcher: polls the macOS Notification Center database locally
// (~/Library/Group Containers/group.com.apple.usernoted/db2/db) and extracts
// new messages from watched apps (Teams, browser chat PWAs, ...).
//
// The system DB is copied to a temp dir before reading so we never touch it.
// Reading it requires the app to have Full Disk Access (granted once in
// System Settings → Privacy & Security → Full Disk Access).
// ---------------------------------------------------------------------------

final class NotificationWatcher {
    static var usernotedDBURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers/group.com.apple.usernoted/db2/db")
    }

    private let tempDir: URL

    init() {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SidekickNotifCopy-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: tempDir) }

    /// Quick check whether the notification DB is readable (FDA granted).
    func canRead() -> Bool {
        guard FileManager.default.fileExists(atPath: Self.usernotedDBURL.path) else { return false }
        guard let con = openCopy() else { return false }
        sqlite3_close(con)
        return true
    }

    /// Highest rec_id currently in the system DB (used to seed the watermark).
    func latestRecID() -> Int64 {
        guard let con = openCopy() else { return 0 }
        defer { sqlite3_close(con) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(con, "SELECT MAX(rec_id) FROM record", -1, &stmt, nil) == SQLITE_OK,
              sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
        let value = sqlite3_column_int64(stmt, 0)
        sqlite3_finalize(stmt)
        return value
    }

    /// Returns notifications newer than `sinceRecID` from watched apps.
    func pollNew(sinceRecID: Int64, watchList: Set<String>, limit: Int = 200) -> [CapturedMessage] {
        guard let con = openCopy() else { return [] }
        defer { sqlite3_close(con) }

        var stmt: OpaquePointer?
        let sql = """
            SELECT r.rec_id, a.identifier, r.data
            FROM record r JOIN app a ON r.app_id = a.app_id
            WHERE r.rec_id > ?
            ORDER BY r.rec_id ASC
            LIMIT ?
            """
        guard sqlite3_prepare_v2(con, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, sinceRecID)
        sqlite3_bind_int(stmt, 2, Int32(limit))

        var results: [CapturedMessage] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let recID = sqlite3_column_int64(stmt, 0)
            guard let appPtr = sqlite3_column_text(stmt, 1) else { continue }
            let appID = String(cString: appPtr)
            guard watchList.contains(appID) else { continue }
            guard let dataPtr = sqlite3_column_blob(stmt, 2),
                  sqlite3_column_bytes(stmt, 2) > 0 else { continue }
            let data = Data(bytes: dataPtr, count: Int(sqlite3_column_bytes(stmt, 2)))
            guard let msg = parse(recordData: data, appID: appID, recID: recID) else { continue }
            results.append(msg)
        }
        return results
    }

    // MARK: - Parsing

    private func parse(recordData: Data, appID: String, recID: Int64) -> CapturedMessage? {
        guard let plist = (try? PropertyListSerialization.propertyList(from: recordData, options: [], format: nil)) as? [String: Any],
              let req = plist["req"] as? [String: Any] else { return nil }

        let title = (req["titl"] as? String) ?? ""
        let subtitle = req["subt"] as? String
        var body = req["body"] as? String ?? ""
        if body.isEmpty, let bodyData = req["body"] as? Data {
            body = String(data: bodyData, encoding: .utf8) ?? ""
        }
        guard !title.isEmpty || !body.isEmpty else { return nil }

        // Apple reference date (2001-01-01) → Unix epoch
        let appleDate = (plist["date"] as? Double) ?? 0
        let ts = Date(timeIntervalSinceReferenceDate: appleDate - 978_307_200)

        var uuid: String
        if let uuidData = plist["uuid"] as? Data, !uuidData.isEmpty {
            uuid = uuidData.map { String(format: "%02x", $0) }.joined()
        } else {
            uuid = "\(appID)|\(appleDate)|\(title)|\(body.prefix(80))"
        }
        return CapturedMessage(recID: recID, uuid: uuid, appID: appID, ts: ts,
                               title: title, subtitle: subtitle, body: body)
    }

    // MARK: - DB copy

    private func openCopy() -> OpaquePointer? {
        let src = Self.usernotedDBURL
        guard FileManager.default.fileExists(atPath: src.path) else { return nil }
        let dst = tempDir.appendingPathComponent("db")
        try? FileManager.default.removeItem(at: dst)
        do {
            try FileManager.default.copyItem(at: src, to: dst)
        } catch {
            return nil
        }
        // Copy WAL/SHM too if present, so recent (un-checkpointed) rows are visible.
        // Note: sidecar files are named "db-wal"/"db-shm" (dashes, not extensions).
        for suffix in ["-wal", "-shm"] {
            let s = URL(fileURLWithPath: src.path + suffix)
            let d = URL(fileURLWithPath: dst.path + suffix)
            if FileManager.default.fileExists(atPath: s.path) {
                try? FileManager.default.removeItem(at: d)
                try? FileManager.default.copyItem(at: s, to: d)
            }
        }
        var con: OpaquePointer?
        // Read-write on our private copy: SQLite may need to create -shm or
        // recover the WAL, which a read-only open cannot do.
        guard sqlite3_open_v2(dst.path, &con, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            sqlite3_close(con)
            return nil
        }
        return con
    }
}