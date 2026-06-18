import Foundation
import SQLite3
import AppKit

/// Reads the macOS Notification Center delivery log so filter can see every
/// banner the OS shows, from any app, with no per-source integration.
///
/// macOS records each delivered notification in a SQLite database inside a
/// system group container. There is **no public API** for one app to observe
/// another app's notifications, so — exactly as the pitch called out — filter
/// reads that store directly. It only ever **reads**; it never writes to or
/// mutates the store.
///
/// Two honest caveats live here, both flagged in the pitch:
///
///  - **Full Disk Access.** The store sits under another app group's container,
///    which the TCC subsystem gates behind Full Disk Access. Without it the
///    open fails and `requiresFullDiskAccess` becomes true so the UI can walk
///    the user through granting it.
///  - **The schema is undocumented and shifts between macOS releases.** The
///    query below targets the `record`/`app` tables and the binary-plist `data`
///    blob's `req` dictionary that Big Sur through current macOS use. Every
///    field access is defensive (missing keys tolerated), and if the query
///    can't run we surface that rather than crash — and the on-Mac audit is
///    where a schema drift would first show up.
final class NotificationStore {

    /// The candidate paths to the delivered-notification store, newest layout
    /// first. The modern (Big Sur+) location is the group container; we keep the
    /// older DARWIN_USER_DIR path as a fallback for resilience.
    static func candidatePaths() -> [String] {
        var paths: [String] = []
        let home = NSHomeDirectory()
        paths.append("\(home)/Library/Group Containers/group.com.apple.usernoted/db2/db")
        // Older layout, resolved via the per-user Darwin temp dir.
        if let darwin = darwinUserDir() {
            paths.append("\(darwin)com.apple.notificationcenter/db2/db")
        }
        return paths
    }

    private static func darwinUserDir() -> String? {
        var buffer = [CChar](repeating: 0, count: 1024)
        let len = confstr(_CS_DARWIN_USER_DIR, &buffer, buffer.count)
        guard len > 0 else { return nil }
        return String(cString: buffer)
    }

    /// The first candidate path that exists on disk, or nil.
    var storePath: String? {
        Self.candidatePaths().first { FileManager.default.fileExists(atPath: $0) }
    }

    /// True when a store file exists but we can't read it — the signature of a
    /// missing Full Disk Access grant.
    private(set) var requiresFullDiskAccess = false

    /// The highest `rec_id` we've already handed out, so each poll returns only
    /// notifications delivered since the last one. Seeded on first successful
    /// read to the current maximum, so filter never replays history.
    private var watermark: Int64 = -1
    private var seeded = false

    private var appNameCache: [String: String] = [:]

    /// Pull every notification delivered since the last call, oldest-first.
    /// Returns an empty array (and sets `requiresFullDiskAccess`) when the store
    /// can't be opened. Safe to call on a poll timer.
    func newNotifications() -> [IncomingNotification] {
        guard let path = storePath else {
            requiresFullDiskAccess = false   // no store at all ≠ a permission problem
            return []
        }

        var db: OpaquePointer?
        // Read-only, and don't take the file lock other readers/writers hold.
        let uri = "file:\(path)?mode=ro&immutable=1"
        guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
            // Couldn't even open it: a store exists but we were refused → FDA.
            requiresFullDiskAccess = true
            sqlite3_close(db)
            return []
        }
        defer { sqlite3_close(db) }

        // Probe access with a trivial read; permission failures surface here.
        if !tableExists(db, "record") {
            requiresFullDiskAccess = true
            return []
        }
        requiresFullDiskAccess = false

        if !seeded {
            watermark = currentMaxRecID(db)
            seeded = true
            return []   // don't replay everything already on screen at launch
        }

        return fetchSince(db, after: watermark)
    }

    // MARK: - Queries

    private func tableExists(_ db: OpaquePointer?, _ name: String) -> Bool {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = "SELECT name FROM sqlite_master WHERE type='table' AND name=?"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return false }
        sqlite3_bind_text(stmt, 1, name, -1, SQLITE_TRANSIENT)
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    private func currentMaxRecID(_ db: OpaquePointer?) -> Int64 {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT MAX(rec_id) FROM record", -1, &stmt, nil) == SQLITE_OK
        else { return -1 }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return -1 }
        return sqlite3_column_type(stmt, 0) == SQLITE_NULL ? -1 : sqlite3_column_int64(stmt, 0)
    }

    private func fetchSince(_ db: OpaquePointer?, after id: Int64) -> [IncomingNotification] {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = """
            SELECT record.rec_id, app.identifier, record.data, record.delivered_date
            FROM record JOIN app ON record.app_id = app.app_id
            WHERE record.rec_id > ?
            ORDER BY record.rec_id ASC
            """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        sqlite3_bind_int64(stmt, 1, id)

        var out: [IncomingNotification] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let recID = sqlite3_column_int64(stmt, 0)
            watermark = max(watermark, recID)

            let bundleID = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""

            guard let blob = sqlite3_column_blob(stmt, 2) else { continue }
            let bytes = Int(sqlite3_column_bytes(stmt, 2))
            let data = Data(bytes: blob, count: bytes)

            let deliveredSeconds = sqlite3_column_double(stmt, 3)
            let date = deliveredSeconds > 0
                ? Date(timeIntervalSinceReferenceDate: deliveredSeconds)
                : Date()

            guard let fields = Self.decode(data: data) else { continue }
            // A notification with neither title nor body is noise (a badge-only
            // ping); skip it — there's nothing to match or re-raise.
            if fields.title.isEmpty && fields.body.isEmpty && fields.subtitle.isEmpty { continue }

            out.append(IncomingNotification(
                id: "\(recID)",
                appName: appName(forBundleID: bundleID),
                appBundleID: bundleID,
                title: fields.title,
                subtitle: fields.subtitle,
                body: fields.body,
                date: date
            ))
        }
        return out
    }

    // MARK: - Blob decoding

    private struct Fields { let title: String; let subtitle: String; let body: String }

    /// The `data` column is a binary property list. The delivered request lives
    /// under the top-level `req` key, whose `titl`/`subt`/`body` fields are the
    /// banner's title, subtitle and body. Every lookup is optional so a schema
    /// the OS tweaks degrades to "missing field", never a crash.
    private static func decode(data: Data) -> Fields? {
        guard let plist = try? PropertyListSerialization.propertyList(
            from: data, options: [], format: nil
        ) else { return nil }
        guard let root = plist as? [String: Any] else { return nil }
        // Most records nest the content under "req"; a few put it at the root.
        let req = (root["req"] as? [String: Any]) ?? root
        let title = (req["titl"] as? String) ?? ""
        let subtitle = (req["subt"] as? String) ?? ""
        let body = (req["body"] as? String) ?? ""
        return Fields(title: title, subtitle: subtitle, body: body)
    }

    // MARK: - App display names

    /// Map a bundle id to a human app name ("com.apple.mail" → "Mail"), cached.
    /// Falls back to the last dotted component when the app can't be located.
    private func appName(forBundleID bundleID: String) -> String {
        guard !bundleID.isEmpty else { return "Unknown" }
        if let cached = appNameCache[bundleID] { return cached }

        var name = bundleID.split(separator: ".").last.map(String.init) ?? bundleID
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
           let bundle = Bundle(url: url) {
            let display = (bundle.localizedInfoDictionary?["CFBundleDisplayName"] as? String)
                ?? (bundle.infoDictionary?["CFBundleDisplayName"] as? String)
                ?? (bundle.infoDictionary?["CFBundleName"] as? String)
                ?? url.deletingPathExtension().lastPathComponent
            name = display
        }
        appNameCache[bundleID] = name
        return name
    }
}

// SQLite wants to know our string buffers are transient (it should copy them).
private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
