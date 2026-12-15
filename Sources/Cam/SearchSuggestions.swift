import SwiftUI

/// Search engines the address bar can use. All four answer suggestions in the same
/// OpenSearch shape: ["typed text", ["suggestion", …]].
enum SearchEngine: String, CaseIterable, Identifiable {
    case google, duckDuckGo, brave, ecosia
    var id: String { rawValue }

    var title: String {
        switch self {
        case .google: return "Google"
        case .duckDuckGo: return "DuckDuckGo"
        case .brave: return "Brave Search"
        case .ecosia: return "Ecosia"
        }
    }

    var searchBase: String {
        switch self {
        case .google: return "https://www.google.com/search?q="
        case .duckDuckGo: return "https://duckduckgo.com/?q="
        case .brave: return "https://search.brave.com/search?q="
        case .ecosia: return "https://www.ecosia.org/search?q="
        }
    }

    var suggestBase: String {
        switch self {
        // Without oe=utf-8 Google answers in a legacy encoding and breaks non-English letters.
        case .google: return "https://suggestqueries.google.com/complete/search?client=firefox&ie=utf-8&oe=utf-8&q="
        case .duckDuckGo: return "https://duckduckgo.com/ac/?type=list&q="
        case .brave: return "https://search.brave.com/api/suggest?q="
        case .ecosia: return "https://ac.ecosia.org/autocomplete?type=list&q="
        }
    }

    /// The chosen engine (Settings → General → Search).
    static var current: SearchEngine {
        SearchEngine(rawValue: UserDefaults.standard.string(forKey: "searchEngine") ?? "") ?? .google
    }
}

@MainActor @Observable
final class SearchSettings {
    static let shared = SearchSettings()
    var engine = SearchEngine.current {
        didSet { UserDefaults.standard.set(engine.rawValue, forKey: "searchEngine") }
    }
    var suggestionsOn = UserDefaults.standard.object(forKey: "searchSuggestions") as? Bool ?? true {
        didSet { UserDefaults.standard.set(suggestionsOn, forKey: "searchSuggestions") }
    }
}

/// One row under the address bar.
enum AddressSuggestion: Identifiable, Equatable {
    case site(title: String, url: String, favorite: Bool)
    case search(String)

    var id: String {
        switch self {
        case .site(_, let url, _): return "site " + url
        case .search(let q): return "search " + q
        }
    }

    var target: URL? {
        switch self {
        case .site(_, let url, _): return URL(string: url)
        case .search(let q): return AddressResolver.searchURL(q)
        }
    }
}

/// Rows for what's being typed: favorites and history at once, the search engine's suggestions
/// when they arrive. Rows are computed when the text changes, never while drawing.
@MainActor @Observable
final class Suggester {
    private(set) var rows: [AddressSuggestion] = []
    /// Highlighted row (-1 = none).
    private(set) var index = -1

    @ObservationIgnored private var searches: [String] = []
    @ObservationIgnored private var task: Task<Void, Never>?

    /// No cookies, no cache: the engine sees the text and the IP address, not who is signed in.
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 3
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    var highlighted: AddressSuggestion? { rows.indices.contains(index) ? rows[index] : nil }

    func clear() {
        task?.cancel()
        searches = []
        index = -1
        if !rows.isEmpty { rows = [] }
    }

    /// Moves the highlight. False when there is nothing to move through.
    func move(_ step: Int) -> Bool {
        guard !rows.isEmpty, step > 0 || index >= 0 else { return false }
        task?.cancel()      // late results must not shift the rows under the highlight
        index = min(index + step, rows.count - 1)
        return true
    }

    func update(_ text: String, model: BrowserModel, isPrivate: Bool) {
        task?.cancel()
        index = -1
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { clear(); return }
        let ask = SearchSettings.shared.suggestionsOn && !isPrivate && Self.maySend(q)
        if !ask { searches = [] }
        let favorites = model.bookmarks.matches(q, limit: 2)
        let history = model.history.suggestions(for: q)
            .filter { h in !favorites.contains { BookmarkStore.same($0.url, h.url) } }
        // The previous searches stay until the new ones arrive, so the list doesn't blink.
        rows = Self.merge(q, favorites, history, searches)
        guard ask else { return }
        let engine = SearchSettings.shared.engine
        task = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let found = await Self.fetch(q, engine: engine)
            guard !Task.isCancelled, let self, let found else { return }
            self.searches = found
            self.rows = Self.merge(q, favorites, history, found)
        }
    }

    /// Addresses are not searches: full URLs, paths, logins, ports and local machines stay on this Mac.
    nonisolated static func maySend(_ q: String) -> Bool {
        guard q.count <= 100, !q.contains("://"), !q.contains(where: \.isNewline) else { return false }
        guard !looksLikeSecret(q) else { return false }
        guard AddressResolver.looksLikeAddress(q) else { return true }
        return !q.contains(where: { "/?#:@".contains($0) }) && !AddressResolver.isLocalAddress(q)
    }

    /// A long run of mixed letters and digits is a pasted key or token, not a search.
    nonisolated static func looksLikeSecret(_ q: String) -> Bool {
        q.split(whereSeparator: \.isWhitespace).contains {
            $0.count >= 20 && $0.contains(where: \.isNumber) && $0.contains(where: \.isLetter)
        }
    }

    private static func merge(_ q: String, _ favorites: [Bookmark], _ history: [HistoryEntry],
                              _ searches: [String]) -> [AddressSuggestion] {
        let favs = favorites.map { AddressSuggestion.site(title: $0.title, url: $0.url, favorite: true) }
        let hist = history.map { AddressSuggestion.site(title: $0.title, url: $0.url, favorite: false) }
        let found = searches.filter { $0.caseInsensitiveCompare(q) != .orderedSame }.prefix(5).map(AddressSuggestion.search)
        // Best site matches first, then searches, then the remaining history.
        let lead = max(0, 3 - favs.count)
        var seen = Set<String>()
        return Array((favs + hist.prefix(lead) + found + hist.dropFirst(lead)).filter { seen.insert($0.id).inserted }.prefix(9))
    }

    nonisolated private static func fetch(_ q: String, engine: SearchEngine) async -> [String]? {
        guard let url = URL(string: engine.suggestBase + AddressResolver.queryEncoded(q)),
              let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count < 200_000 else { return nil }
        return parse(data)
    }

    nonisolated static func parse(_ data: Data) -> [String]? {
        guard let a = try? JSONSerialization.jsonObject(with: data) as? [Any], a.count > 1 else { return nil }
        return a[1] as? [String]
    }
}

struct SuggestionList: View {
    let suggester: Suggester
    let onPick: (AddressSuggestion) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(suggester.rows.enumerated()), id: \.element.id) { i, row in
                Button { onPick(row) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: icon(row)).font(.system(size: 11))
                            .foregroundStyle(.secondary).frame(width: 14)
                        switch row {
                        case .search(let q):
                            Text(q).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        case .site(let title, let url, _):
                            VStack(alignment: .leading, spacing: 1) {
                                Text(title.isEmpty ? url : title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                Text(url.replacingOccurrences(of: "https://", with: ""))
                                    .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 8)
                        .fill(i == suggester.index ? Color.accentColor.opacity(0.25) : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
            }
        }
        .padding(4)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func icon(_ row: AddressSuggestion) -> String {
        switch row {
        case .search: return "magnifyingglass"
        case .site(_, _, let favorite): return favorite ? "star.fill" : "clock"
        }
    }
}
