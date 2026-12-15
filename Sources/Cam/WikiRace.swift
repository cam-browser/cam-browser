import Foundation

/// Wikipedia race: get from a random article to a famous one only by clicking links.
/// You play in the current tab; Spark races at the same time without a web view — it reads
/// each article's link list from the Wikipedia API and asks a small model which link to take.
/// CPU: no extra page rendering; one tiny API request + one short fast-model AI
/// call every ~5 s while the race is on; nothing at all otherwise.
@MainActor @Observable
final class WikiRace {
    enum Phase: Equatable { case idle, starting, running, youWon, sparkWon, gaveUp }

    var phase = Phase.idle
    var start = ""
    var target = ""
    var startedAt = Date()
    var finishedAt: Date?
    var myPath: [String] = []
    var botPath: [String] = []
    var botThinking = false
    var message = ""

    @ObservationIgnored weak var model: BrowserModel?
    @ObservationIgnored private var botTask: Task<Void, Never>?
    let lang = "en"
    private var host: String { "\(lang).wikipedia.org" }

    /// Famous targets (each is resolved to its real title before the race).
    static let targets = targetsEN
    static let targetsEN = ["Pizza", "Moon", "Cat", "Coffee", "Leonardo da Vinci", "Mount Everest", "Dinosaur",
                            "Chocolate", "Saturn", "Harry Potter", "Wolfgang Amadeus Mozart", "Egypt",
                            "Quantum mechanics", "Pablo Picasso", "Titanic", "Beyoncé", "Football", "Tokyo"]

    var isRunning: Bool { phase == .running }
    var myClicks: Int { max(0, myPath.count - 1) }
    var botClicks: Int { max(0, botPath.count - 1) }

    // MARK: race

    func begin() async {
        botTask?.cancel()
        phase = .starting
        message = ""
        myPath = []
        botPath = []
        finishedAt = nil
        guard let s = await Self.randomTitle(lang: lang), let t = await resolvedTarget(avoiding: s) else {
            phase = .idle
            model?.showToast(L("Couldn't reach Wikipedia"))
            return
        }
        start = s
        target = t
        myPath = [s]
        botPath = [s]
        startedAt = Date()
        phase = .running
        if let url = articleURL(s) {
            if let tab = model?.selected { tab.load(url) } else { model?.newTab(url: url) }
        }
        botTask = Task { [weak self] in await self?.runBot() }
    }

    func giveUp() {
        guard isRunning else { return }
        finish(.gaveUp)
    }

    func close() {
        botTask?.cancel()
        phase = .idle
    }

    private func finish(_ p: Phase) {
        botTask?.cancel()
        botThinking = false
        finishedAt = Date()
        phase = p
        switch p {
        case .youWon: message = L("🏆 You won in \(myClicks) clicks!")
        case .sparkWon: message = L("✨ Spark won in \(botClicks) clicks.")
        case .gaveUp: message = L("Spark's path is above — rematch?")
        default: break
        }
        model?.agentPing(p == .sparkWon ? L("🏆 I won!") : "")
    }

    /// Called on every navigation of the selected tab.
    func pageChanged(_ url: URL?) {
        guard isRunning, let url, url.host == host, let title = Self.title(from: url) else { return }
        if title.hasPrefix("Special:") { message = L("No searching — links only 😉"); return }
        guard Self.norm(title) != Self.norm(myPath.last ?? "") else { return }
        myPath.append(title)
        if Self.norm(title) == Self.norm(target) { finish(.youWon) }
    }

    // MARK: Spark

    private func runBot() async {
        var current = start
        for _ in 0..<25 {
            try? await Task.sleep(for: .seconds(5))           // give the human a fair chance
            guard !Task.isCancelled, isRunning else { return }
            botThinking = true
            let links = await Self.links(of: current, lang: lang)
            guard !Task.isCancelled, isRunning else { return }
            guard !links.isEmpty else { botThinking = false; message = L("Spark hit a dead end"); return }
            let next: String
            if let hit = links.first(where: { Self.norm($0) == Self.norm(target) }) {
                next = hit
            } else {
                next = await choose(from: links, current: current) ?? links.randomElement()!
            }
            botThinking = false
            guard !Task.isCancelled, isRunning else { return }
            botPath.append(next)
            current = next
            if Self.norm(next) == Self.norm(target) { finish(.sparkWon); return }
        }
        message = L("Spark got lost 🙃")
    }

    private func choose(from links: [String], current: String) async -> String? {
        let visited = Set(botPath.map(Self.norm))
        let options = links.filter { !visited.contains(Self.norm($0)) }.prefix(450)
        guard !options.isEmpty else { return nil }
        let system = "You play the Wikipedia link game. Reply with ONLY the exact title of one link from the list — nothing else."
        let prompt = "Target article: \(target)\nCurrent article: \(current)\nPick the link most likely to lead toward the target."
        guard let out = try? await AI.complete(AIRequest(system: system, prompt: prompt, input: options.joined(separator: "\n"),
                                                         tier: .fast, timeout: 45, maxOutputTokens: 1000)) else { return nil }
        let pick = out.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n").first ?? ""
        return options.first { Self.norm($0) == Self.norm(pick) }
    }

    // MARK: Wikipedia API (tiny JSON requests, no page rendering)

    private func resolvedTarget(avoiding s: String) async -> String? {
        for name in Self.targets.shuffled() where Self.norm(name) != Self.norm(s) {
            if let t = await Self.canonicalTitle(name, lang: lang) { return t }
        }
        return nil
    }

    private static func api(_ lang: String, _ query: [String: String]) -> URL? {
        var c = URLComponents(string: "https://\(lang).wikipedia.org/w/api.php")!
        c.queryItems = (["format": "json", "formatversion": "2"].merging(query) { $1 }).map { URLQueryItem(name: $0.key, value: $0.value) }
        return c.url
    }

    private static func json(_ url: URL?) async -> [String: Any]? {
        guard let url else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Cam/0.1 (personal browser)", forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: req) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    static func randomTitle(lang: String) async -> String? {
        let d = await json(api(lang, ["action": "query", "list": "random", "rnnamespace": "0", "rnlimit": "1"]))
        return ((d?["query"] as? [String: Any])?["random"] as? [[String: Any]])?.first?["title"] as? String
    }

    static func canonicalTitle(_ name: String, lang: String) async -> String? {
        let d = await json(api(lang, ["action": "query", "titles": name, "redirects": "1"]))
        guard let page = ((d?["query"] as? [String: Any])?["pages"] as? [[String: Any]])?.first,
              page["missing"] == nil else { return nil }
        return page["title"] as? String
    }

    /// Article links (main namespace) of a page.
    static func links(of title: String, lang: String) async -> [String] {
        let d = await json(api(lang, ["action": "parse", "page": title, "prop": "links", "redirects": "1"]))
        let links = (d?["parse"] as? [String: Any])?["links"] as? [[String: Any]] ?? []
        return links.compactMap { l in
            guard (l["ns"] as? Int) == 0, (l["exists"] as? Bool) != false else { return nil }
            return l["title"] as? String
        }
    }

    // MARK: helpers

    func articleURL(_ title: String) -> URL? {
        let path = title.replacingOccurrences(of: " ", with: "_")
            .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? title
        return URL(string: "https://\(host)/wiki/\(path)")
    }

    static func title(from url: URL) -> String? {
        guard url.path.hasPrefix("/wiki/") else { return nil }
        return String(url.path.dropFirst(6)).replacingOccurrences(of: "_", with: " ")
    }

    static func norm(_ s: String) -> String {
        s.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces).lowercased()
    }
}
