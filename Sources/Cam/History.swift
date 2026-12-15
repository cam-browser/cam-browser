import Foundation

/// A visited page.
struct HistoryEntry: Codable, Hashable, Identifiable {
    var id: String { url }
    var url: String
    var title: String
    var lastVisit: Date
    var count: Int
}

/// Browsing history on disk (~/Library/Application Support/Cam Browser/history.json):
/// address-bar suggestions and the most-visited tiles on a new tab.
@MainActor @Observable
final class HistoryStore {
    private(set) var entries: [String: HistoryEntry] = [:]
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    private static let file = AppIdentity.supportDir.appendingPathComponent("history.json")
    private static let limit = 5000

    init() {
        if let data = try? Data(contentsOf: Self.file),
           let list = try? JSONDecoder().decode([HistoryEntry].self, from: data) {
            entries = Dictionary(list.map { ($0.url, $0) }, uniquingKeysWith: { a, _ in a })
        }
    }

    func record(url: URL?, title: String) {
        guard let url, let scheme = url.scheme, ["http", "https"].contains(scheme) else { return }
        let key = url.absoluteString
        var e = entries[key] ?? HistoryEntry(url: key, title: title, lastVisit: Date(), count: 0)
        e.count += 1
        e.lastVisit = Date()
        if !title.isEmpty { e.title = title }
        entries[key] = e
        if entries.count > Self.limit {
            for old in entries.values.sorted(by: { $0.lastVisit < $1.lastVisit }).prefix(entries.count - Self.limit) {
                entries[old.url] = nil
            }
        }
        scheduleSave()
    }

    /// Merges imported history (keeps the higher visit count and the latest visit). Returns how many were new.
    func importEntries(_ list: [HistoryEntry]) -> Int {
        var new = 0
        for e in list {
            guard let u = URL(string: e.url), ["http", "https"].contains(u.scheme ?? "") else { continue }
            if var cur = entries[e.url] {
                cur.count = max(cur.count, e.count)
                cur.lastVisit = max(cur.lastVisit, e.lastVisit)
                if cur.title.isEmpty { cur.title = e.title }
                entries[e.url] = cur
            } else {
                entries[e.url] = e
                new += 1
            }
        }
        if entries.count > Self.limit {
            for old in entries.values.sorted(by: { $0.lastVisit < $1.lastVisit }).prefix(entries.count - Self.limit) {
                entries[old.url] = nil
            }
        }
        scheduleSave()
        return new
    }

    func clear() {
        entries = [:]
        scheduleSave()
    }

    /// Search result pages aren't places to go back to.
    private static func isSearch(_ url: String) -> Bool {
        url.contains("/search?") || url.hasPrefix(SearchEngine.duckDuckGo.searchBase)
    }

    func remove(_ url: String) {
        entries[url] = nil
        scheduleSave()
    }

    func clear(since: Date) {
        entries = entries.filter { $0.value.lastVisit < since }
        scheduleSave()
    }

    /// Up to `limit` matches for what's typed, best first (address starts with it, then most visited).
    func suggestions(for text: String, limit: Int = 6) -> [HistoryEntry] {
        let q = text.lowercased().trimmingCharacters(in: .whitespaces)
        guard q.count >= 1 else { return [] }
        func stripped(_ s: String) -> String {
            var s = s.lowercased()
            for p in ["https://", "http://", "www."] where s.hasPrefix(p) { s.removeFirst(p.count) }
            return s
        }
        return entries.values
            .filter { !Self.isSearch($0.url) }
            .compactMap { e -> (HistoryEntry, Int)? in
                let u = stripped(e.url)
                if u.hasPrefix(q) { return (e, 3) }
                if u.contains(q) { return (e, 2) }
                if e.title.lowercased().contains(q) { return (e, 1) }
                return nil
            }
            .sorted { ($0.1, $0.0.count, $0.0.lastVisit) > ($1.1, $1.0.count, $1.0.lastVisit) }
            .prefix(limit).map(\.0)
    }

    /// Most visited sites (one per host) for the new-tab page.
    func topSites(limit: Int = 8) -> [HistoryEntry] {
        var byHost: [String: (best: HistoryEntry, total: Int)] = [:]
        for e in entries.values where !Self.isSearch(e.url) {
            guard var host = URL(string: e.url)?.host,
                  host != "localhost", !host.allSatisfy({ $0.isNumber || $0 == "." }) else { continue }
            if host.hasPrefix("www.") { host.removeFirst(4) }
            let cur = byHost[host]
            let total = (cur?.total ?? 0) + e.count
            let best = (cur == nil || e.count > cur!.best.count) ? e : cur!.best
            byHost[host] = (best, total)
        }
        return byHost.values.sorted { $0.total > $1.total }.prefix(limit).map {
            // Show the site's home page rather than one deep page.
            var e = $0.best
            if let u = URL(string: e.url), let scheme = u.scheme, let host = u.host {
                e.url = "\(scheme)://\(host)/"
            }
            return e
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        let list = Array(entries.values)
        saveTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(list).write(to: Self.file, options: .atomic)
        }
    }
}
