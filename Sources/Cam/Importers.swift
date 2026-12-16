import AppKit
import Foundation
import SQLite3
import UniformTypeIdentifiers

// Import bookmarks and history from other browsers. Runs only when the user clicks Import.
// Databases are copied to a temp folder first (the other browser may have them open/locked).
// Safari's files need Full Disk Access; without it Cam says so and offers the HTML-export route.

enum SourceBrowser: String, CaseIterable, Identifiable {
    case safari, chrome, arc, dia, helium, brave, edge, opera, vivaldi, chromium, firefox, zen
    var id: String { rawValue }
    var name: String {
        switch self {
        case .safari: return "Safari"
        case .chrome: return "Google Chrome"
        case .arc: return "Arc"
        case .dia: return "Dia"
        case .helium: return "Helium"
        case .brave: return "Brave"
        case .edge: return "Microsoft Edge"
        case .opera: return "Opera"
        case .vivaldi: return "Vivaldi"
        case .chromium: return "Chromium"
        case .firefox: return "Firefox"
        case .zen: return "Zen"
        }
    }

    static let appSupport = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")

    var isChromium: Bool { chromiumBase != nil }
    var isFirefoxFamily: Bool { self == .firefox || self == .zen }

    /// Chromium-family "User Data" folder (profiles are Default, Profile 1, … inside it; Opera keeps one profile in it).
    var chromiumBase: URL? {
        let rel: String
        switch self {
        case .chrome: rel = "Google/Chrome"
        case .arc: rel = "Arc/User Data"
        case .dia: rel = "Dia/User Data"
        case .helium: rel = "net.imput.helium"
        case .brave: rel = "BraveSoftware/Brave-Browser"
        case .edge: rel = "Microsoft Edge"
        case .opera: rel = "com.operasoftware.Opera"
        case .vivaldi: rel = "Vivaldi"
        case .chromium: rel = "Chromium"
        default: return nil
        }
        return Self.appSupport.appendingPathComponent(rel)
    }

    /// The profile with data that was used most recently (Default, Profile 1, …, or the base itself).
    var chromiumProfile: URL? {
        guard let base = chromiumBase else { return nil }
        let fm = FileManager.default
        var candidates = [base]
        if let list = try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil) {
            candidates += list.filter { $0.lastPathComponent == "Default" || $0.lastPathComponent.hasPrefix("Profile ") }
        }
        func lastUse(_ dir: URL) -> Date? {
            ["History", "Bookmarks"].compactMap {
                try? dir.appendingPathComponent($0).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            }.max()
        }
        return candidates.compactMap { d in lastUse(d).map { (d, $0) } }.max { $0.1 < $1.1 }?.0
    }

    /// Firefox-family profile with the newest places.sqlite.
    var firefoxProfile: URL? {
        let rel: String
        switch self {
        case .firefox: rel = "Firefox/Profiles"
        case .zen: rel = "zen/Profiles"
        default: return nil
        }
        let dir = Self.appSupport.appendingPathComponent(rel)
        let list = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        func date(_ u: URL) -> Date {
            (try? u.appendingPathComponent("places.sqlite").resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        }
        return list.filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("places.sqlite").path) }
            .max { date($0) < date($1) }
    }

    static var safariDir: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Safari") }

    /// Safari is always offered (every Mac has it); other browsers when they have a profile on disk.
    var isPresent: Bool {
        if self == .safari { return true }
        if isFirefoxFamily { return firefoxProfile != nil }
        return chromiumProfile != nil
    }

    static var available: [SourceBrowser] { allCases.filter(\.isPresent) }
}

struct ImportResult {
    var bookmarks = 0
    var history = 0
    /// Arc only: spaces made (or added to) and pinned tabs brought into them.
    var spaces = 0
    var pinned = 0
    var problems: [String] = []
}

/// Arc's sidebar as Cam understands it: spaces with their pinned tabs and folders, and the favorites on top.
struct ArcLayout: Sendable {
    struct Folder: Sendable { var name: String; var tabs: [Link] }
    struct Link: Sendable { var title: String; var url: String }
    enum Item: Sendable { case tab(Link), folder(Folder) }
    struct Space: Sendable { var name: String; var emoji: String?; var items: [Item] }
    var spaces: [Space] = []
    var favorites: [Link] = []
}

enum Importer {
    typealias BM = (title: String, url: String)

    // MARK: entry points

    @MainActor static func run(_ browser: SourceBrowser, bookmarks: Bool, history: Bool, into model: BrowserModel) async -> ImportResult {
        var r = ImportResult()
        let (bms, hist, problems, arc) = await Task.detached(priority: .userInitiated) { () -> ([BM], [HistoryEntry], [String], ArcLayout?) in
            var problems: [String] = []
            var b: [BM] = [], h: [HistoryEntry] = []
            var arc: ArcLayout?
            if bookmarks, browser == .arc,
               let data = try? Data(contentsOf: SourceBrowser.appSupport.appendingPathComponent("Arc/StorableSidebar.json")) {
                arc = parseArcLayout(data)
            }
            do { if bookmarks { b = try readBookmarks(browser, arc: arc) } } catch { problems.append(error.localizedDescription) }
            do { if history { h = try readHistory(browser) } } catch { problems.append(error.localizedDescription) }
            return (b, h, problems, arc)
        }.value
        r.problems = problems
        if let arc { (r.spaces, r.pinned) = model.importArc(arc) }
        r.bookmarks = model.bookmarks.importItems(bms)
        r.history = model.history.importEntries(hist)
        return r
    }

    /// Runs an import and tells the user what happened (and how to give Safari access if needed).
    @MainActor static func runWithFeedback(_ browser: SourceBrowser, into model: BrowserModel) async {
        let r = await run(browser, bookmarks: true, history: true, into: model)
        let a = NSAlert()
        let blocked = r.problems.contains { $0.contains("Full Disk Access") }
        if blocked {
            a.messageText = L("Cam needs permission to read \(browser.name)")
            a.informativeText = L("macOS protects Safari's files. Open System Settings → Privacy & Security → Full Disk Access, turn on Cam, then import again. Or export Safari's bookmarks (File → Export → Bookmarks) and import that file.")
            a.addButton(withTitle: L("Open Privacy Settings"))
            a.addButton(withTitle: L("Import a File…"))
            a.addButton(withTitle: L("Cancel"))
            switch a.runModal() {
            case .alertFirstButtonReturn:
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")!)
            case .alertSecondButtonReturn:
                _ = importBookmarksHTMLFile(into: model)
            default: break
            }
            return
        }
        if r.bookmarks == 0 && r.history == 0 && r.pinned == 0 {
            a.messageText = L("Nothing new to import from \(browser.name)")
            a.informativeText = r.problems.isEmpty ? L("Everything there is already in Cam.") : r.problems.joined(separator: "\n")
        } else {
            a.messageText = L("Imported from \(browser.name)")
            a.informativeText = L("\(r.bookmarks) bookmarks and \(r.history) history items.")
                + (r.pinned > 0 ? "\n" + L("\(r.pinned) pinned tabs in \(r.spaces) spaces, as they were in Arc.") : "")
        }
        a.runModal()
    }

    /// Bookmarks HTML file (Safari: File → Export → Bookmarks; Firefox, Arc, Chrome can export it too).
    @MainActor static func importBookmarksHTMLFile(into model: BrowserModel) -> Int? {
        let panel = NSOpenPanel()
        panel.title = L("Choose an exported bookmarks file (.html)")
        panel.allowedContentTypes = [.html]
        guard panel.runModal() == .OK, let url = panel.url,
              let text = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .isoLatin1))
        else { return nil }
        return model.bookmarks.importItems(parseNetscapeHTML(text))
    }

    enum ImportError: LocalizedError {
        case notFound(String), noAccess(String), unreadable(String)
        var errorDescription: String? {
            switch self {
            case .notFound(let what): return L("Not found: \(what)")
            case .noAccess(let what): return L("Cam can't read \(what). Give Cam Full Disk Access in System Settings → Privacy & Security, or export the bookmarks as HTML and import that file.")
            case .unreadable(let what): return L("Couldn't read \(what).")
            }
        }
    }

    // MARK: bookmarks

    nonisolated static func readBookmarks(_ b: SourceBrowser, arc: ArcLayout? = nil) throws -> [BM] {
        switch b {
        case .safari: return try safariBookmarks()
        case .firefox, .zen: return try firefoxBookmarks(b.firefoxProfile?.appendingPathComponent("places.sqlite"))
        default:
            guard let profile = b.chromiumProfile else { throw ImportError.notFound(b.name) }
            var out: [BM] = []
            if let data = try? Data(contentsOf: profile.appendingPathComponent("Bookmarks")) { out = parseChromiumBookmarks(data) }
            // Arc keeps its pinned and favourite sites in the sidebar file, not in Bookmarks.
            // When its spaces can be read, they come over as spaces and only Arc's favorites become Cam's;
            // otherwise every saved tab becomes a favorite, as before.
            if b == .arc, let arc, !arc.spaces.isEmpty {
                out += arc.favorites.map { ($0.title, $0.url) }
            } else if b == .arc, let data = try? Data(contentsOf: SourceBrowser.appSupport.appendingPathComponent("Arc/StorableSidebar.json")) {
                out += parseArcSidebar(data)
            }
            return out   // a profile with history but no bookmarks is fine
        }
    }

    /// Chromium "Bookmarks" JSON: roots → children (folders/urls), flattened.
    nonisolated static func parseChromiumBookmarks(_ data: Data) -> [BM] {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let roots = obj["roots"] as? [String: Any] else { return [] }
        var out: [BM] = []
        func walk(_ node: [String: Any]) {
            if node["type"] as? String == "url", let u = node["url"] as? String {
                out.append((node["name"] as? String ?? "", u))
            }
            for c in node["children"] as? [[String: Any]] ?? [] { walk(c) }
        }
        for key in ["bookmark_bar", "other", "synced"] { if let n = roots[key] as? [String: Any] { walk(n) } }
        return out
    }

    /// Arc's StorableSidebar.json: every saved tab ({"savedURL": …, "savedTitle": …}) anywhere in it.
    nonisolated static func parseArcSidebar(_ data: Data) -> [BM] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return [] }
        var out: [BM] = [], seen = Set<String>()
        func walk(_ v: Any) {
            if let d = v as? [String: Any] {
                if let u = d["savedURL"] as? String, u.hasPrefix("http"), !seen.contains(u) {
                    seen.insert(u)
                    out.append(((d["savedTitle"] as? String) ?? "", u))
                }
                d.values.forEach(walk)
            } else if let a = v as? [Any] { a.forEach(walk) }
        }
        walk(root)
        return out
    }

    /// Arc's StorableSidebar.json as spaces: each space's pinned tabs and folders (nested folders are
    /// flattened into their top folder), plus the favorites above them. nil when the file isn't laid
    /// out the way Arc is known to write it.
    nonisolated static func parseArcLayout(_ data: Data) -> ArcLayout? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let sidebar = root["sidebar"] as? [String: Any], let containers = sidebar["containers"] as? [Any],
              let c = containers.compactMap({ $0 as? [String: Any] }).first(where: { $0["spaces"] != nil && $0["items"] != nil })
        else { return nil }
        let items = (c["items"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
        var byID: [String: [String: Any]] = [:]
        for i in items { if let id = i["id"] as? String { byID[id] = i } }
        func children(of id: String) -> [[String: Any]] {
            if let ids = byID[id]?["childrenIds"] as? [String], !ids.isEmpty { return ids.compactMap { byID[$0] } }
            return items.filter { $0["parentID"] as? String == id }
        }
        func link(_ item: [String: Any]) -> ArcLayout.Link? {
            guard let tab = (item["data"] as? [String: Any])?["tab"] as? [String: Any],
                  let u = tab["savedURL"] as? String, u.hasPrefix("http") else { return nil }
            let title = (item["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (tab["savedTitle"] as? String) ?? ""
            return .init(title: title, url: u)
        }
        func deep(_ id: String, depth: Int = 0) -> [ArcLayout.Link] {
            guard depth < 8 else { return [] }
            return children(of: id).flatMap { ch -> [ArcLayout.Link] in
                if let l = link(ch) { return [l] }
                return (ch["id"] as? String).map { deep($0, depth: depth + 1) } ?? []
            }
        }
        /// ["pinned", id] or [{"pinned": {}}, id]: the id that follows the marker.
        func container(_ list: Any?, _ key: String) -> String? {
            guard let a = list as? [Any] else { return nil }
            for (i, v) in a.enumerated() where i + 1 < a.count {
                if (v as? String) == key || (v as? [String: Any])?[key] != nil { return a[i + 1] as? String }
            }
            return nil
        }
        var out = ArcLayout()
        for (n, s) in (c["spaces"] as? [Any] ?? []).compactMap({ $0 as? [String: Any] }).enumerated() {
            guard let pinned = container(s["newContainerIDs"], "pinned") ?? container(s["containerIDs"], "pinned") else { continue }
            var space = ArcLayout.Space(name: (s["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Space \(n + 1)", emoji: nil, items: [])
            space.emoji = ((s["customInfo"] as? [String: Any])?["iconType"] as? [String: Any])?["emoji_v2"] as? String
            for ch in children(of: pinned) {
                if let l = link(ch) { space.items.append(.tab(l)) }
                else if let id = ch["id"] as? String {
                    let tabs = deep(id)
                    if !tabs.isEmpty {
                        space.items.append(.folder(.init(name: (ch["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Folder", tabs: tabs)))
                    }
                }
            }
            out.spaces.append(space)
        }
        if let top = c["topAppsContainerIDs"] as? [Any] {
            var seen = Set<String>()
            for id in top.compactMap({ $0 as? String }) where byID[id] != nil {
                for l in deep(id) where !seen.contains(l.url) { seen.insert(l.url); out.favorites.append(l) }
            }
        }
        return out.spaces.contains { !$0.items.isEmpty } ? out : nil
    }

    /// Netscape bookmark file: every <A HREF="…">title</A>.
    nonisolated static func parseNetscapeHTML(_ html: String) -> [BM] {
        guard let re = try? NSRegularExpression(pattern: #"<a\s[^>]*href\s*=\s*"([^"]+)"[^>]*>(.*?)</a>"#,
                                                options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return [] }
        let ns = html as NSString
        return re.matches(in: html, range: NSRange(location: 0, length: ns.length)).map { m in
            let url = ns.substring(with: m.range(at: 1))
            let title = decodeEntities(ns.substring(with: m.range(at: 2))
                .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression))
            return (title.trimmingCharacters(in: .whitespacesAndNewlines), decodeEntities(url))
        }
    }

    nonisolated private static func decodeEntities(_ s: String) -> String {
        s.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
    }

    nonisolated static func safariBookmarks(_ file: URL = SourceBrowser.safariDir.appendingPathComponent("Bookmarks.plist")) throws -> [BM] {
        guard let data = try? Data(contentsOf: file) else { throw ImportError.noAccess(L("Safari's bookmarks")) }
        guard let root = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else {
            throw ImportError.unreadable("Bookmarks.plist")
        }
        var out: [BM] = []
        func walk(_ node: [String: Any]) {
            if node["WebBookmarkType"] as? String == "WebBookmarkTypeLeaf", let u = node["URLString"] as? String {
                let title = (node["URIDictionary"] as? [String: Any])?["title"] as? String ?? ""
                out.append((title, u))
            }
            // Skip the Reading List folder.
            if node["Title"] as? String == "com.apple.ReadingList" { return }
            for c in node["Children"] as? [[String: Any]] ?? [] { walk(c) }
        }
        walk(root)
        return out
    }

    nonisolated static func firefoxBookmarks(_ places: URL?) throws -> [BM] {
        guard let places else { throw ImportError.notFound("Firefox") }
        return try withCopiedDB(places) { db in
            try query(db, """
                SELECT IFNULL(b.title, ''), p.url FROM moz_bookmarks b JOIN moz_places p ON p.id = b.fk
                WHERE b.type = 1 AND p.url LIKE 'http%' ORDER BY b.dateAdded
                """) { st in (text(st, 0), text(st, 1)) }
        }
    }

    // MARK: history (most recent 5000)

    nonisolated static func readHistory(_ b: SourceBrowser) throws -> [HistoryEntry] {
        switch b {
        case .safari: return try safariHistory()
        case .firefox, .zen: return try firefoxHistory(b.firefoxProfile?.appendingPathComponent("places.sqlite"))
        default: return try chromiumHistory(b)
        }
    }

    nonisolated static func safariHistory(_ file: URL = SourceBrowser.safariDir.appendingPathComponent("History.db")) throws -> [HistoryEntry] {
            guard FileManager.default.isReadableFile(atPath: file.path) else { throw ImportError.noAccess(L("Safari's history")) }
            // visit_time: seconds since 2001-01-01.
            return try withCopiedDB(file) { db in
                try query(db, """
                    SELECT i.url, IFNULL((SELECT title FROM history_visits WHERE history_item = i.id ORDER BY visit_time DESC LIMIT 1), ''),
                           i.visit_count, MAX(v.visit_time)
                    FROM history_items i JOIN history_visits v ON v.history_item = i.id
                    GROUP BY i.id ORDER BY MAX(v.visit_time) DESC LIMIT 5000
                    """) { st in
                    HistoryEntry(url: text(st, 0), title: text(st, 1), lastVisit: Date(timeIntervalSinceReferenceDate: sqlite3_column_double(st, 3)),
                                 count: max(1, Int(sqlite3_column_int64(st, 2))))
                }
            }
    }

    nonisolated static func firefoxHistory(_ places: URL?) throws -> [HistoryEntry] {
            guard let places else { throw ImportError.notFound("Firefox") }
            // last_visit_date: microseconds since 1970.
            return try withCopiedDB(places) { db in
                try query(db, """
                    SELECT url, IFNULL(title, ''), visit_count, last_visit_date FROM moz_places
                    WHERE last_visit_date IS NOT NULL AND url LIKE 'http%' ORDER BY last_visit_date DESC LIMIT 5000
                    """) { st in
                    HistoryEntry(url: text(st, 0), title: text(st, 1),
                                 lastVisit: Date(timeIntervalSince1970: Double(sqlite3_column_int64(st, 3)) / 1_000_000),
                                 count: max(1, Int(sqlite3_column_int64(st, 2))))
                }
            }
    }

    nonisolated static func chromiumHistory(_ b: SourceBrowser) throws -> [HistoryEntry] {
            guard let profile = b.chromiumProfile else { throw ImportError.notFound(b.name) }
            let file = profile.appendingPathComponent("History")
            guard FileManager.default.fileExists(atPath: file.path) else { return [] }
            // last_visit_time: microseconds since 1601-01-01.
            return try withCopiedDB(file) { db in
                try query(db, """
                    SELECT url, IFNULL(title, ''), visit_count, last_visit_time FROM urls
                    WHERE hidden = 0 AND url LIKE 'http%' ORDER BY last_visit_time DESC LIMIT 5000
                    """) { st in
                    HistoryEntry(url: text(st, 0), title: text(st, 1),
                                 lastVisit: Date(timeIntervalSince1970: Double(sqlite3_column_int64(st, 3)) / 1_000_000 - 11_644_473_600),
                                 count: max(1, Int(sqlite3_column_int64(st, 2))))
                }
            }
    }

    // MARK: SQLite helpers

    /// Copies the database (plus its -wal/-shm) to a temp folder, opens it read-only, deletes the copy afterwards.
    nonisolated static func withCopiedDB<T>(_ file: URL, _ body: (OpaquePointer) throws -> T) throws -> T {
        let fm = FileManager.default
        guard fm.isReadableFile(atPath: file.path) else { throw ImportError.noAccess(file.lastPathComponent) }
        let tmp = AppIdentity.tempDir.appendingPathComponent("import-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        let copy = tmp.appendingPathComponent(file.lastPathComponent)
        do { try fm.copyItem(at: file, to: copy) } catch { throw ImportError.noAccess(file.lastPathComponent) }
        for ext in ["-wal", "-shm"] {
            let side = URL(fileURLWithPath: file.path + ext)
            if fm.fileExists(atPath: side.path) { try? fm.copyItem(at: side, to: URL(fileURLWithPath: copy.path + ext)) }
        }
        var db: OpaquePointer?
        guard sqlite3_open_v2(copy.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let db else {
            throw ImportError.unreadable(file.lastPathComponent)
        }
        defer { sqlite3_close(db) }
        return try body(db)
    }

    nonisolated static func query<T>(_ db: OpaquePointer, _ sql: String, _ row: (OpaquePointer) -> T) throws -> [T] {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK, let st else {
            throw ImportError.unreadable(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(st) }
        var out: [T] = []
        while sqlite3_step(st) == SQLITE_ROW { out.append(row(st)) }
        return out
    }

    nonisolated static func text(_ st: OpaquePointer, _ i: Int32) -> String {
        sqlite3_column_text(st, i).map { String(cString: $0) } ?? ""
    }
}
