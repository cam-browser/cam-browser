import SwiftUI

// The command bar (⌘T): one field for everything. Type an address or a search, the name of an open
// tab to jump to it, an action ("pin", "split", "dark"), a site name then Tab to search that site,
// or a question for Spark.

struct BarRow: Identifiable {
    let id: String
    let icon: String
    let title: String
    var detail = ""
    /// Shown at the right edge: "Switch to Tab", a shortcut, "Tab".
    var hint = ""
    /// Closes or clears something: never the row Return picks by itself.
    var careful = false
    let run: @MainActor (BrowserModel) -> Void
}

struct SiteSearch: Equatable {
    let keys: [String]
    let name: String
    /// %s is replaced by the query.
    let template: String

    func url(for query: String) -> URL? {
        URL(string: template.replacingOccurrences(of: "%s", with: AddressResolver.queryEncoded(query)))
    }

    static let all: [SiteSearch] = [
        .init(keys: ["youtube", "yt"], name: "YouTube", template: "https://www.youtube.com/results?search_query=%s"),
        .init(keys: ["google"], name: "Google", template: "https://www.google.com/search?q=%s"),
        .init(keys: ["wikipedia", "wiki"], name: "Wikipedia", template: "https://en.wikipedia.org/w/index.php?search=%s"),
        .init(keys: ["github", "gh"], name: "GitHub", template: "https://github.com/search?q=%s"),
        .init(keys: ["amazon"], name: "Amazon", template: "https://www.amazon.com/s?k=%s"),
        .init(keys: ["reddit"], name: "Reddit", template: "https://www.reddit.com/search/?q=%s"),
        .init(keys: ["x", "twitter"], name: "X", template: "https://x.com/search?q=%s"),
        .init(keys: ["maps"], name: "Google Maps", template: "https://www.google.com/maps/search/%s"),
        .init(keys: ["duckduckgo", "ddg"], name: "DuckDuckGo", template: "https://duckduckgo.com/?q=%s"),
        .init(keys: ["stackoverflow", "so"], name: "Stack Overflow", template: "https://stackoverflow.com/search?q=%s"),
        .init(keys: ["imdb"], name: "IMDb", template: "https://www.imdb.com/find/?q=%s"),
        .init(keys: ["spotify"], name: "Spotify", template: "https://open.spotify.com/search/%s"),
        .init(keys: ["ebay"], name: "eBay", template: "https://www.ebay.com/sch/i.html?_nkw=%s"),
        .init(keys: ["npm"], name: "npm", template: "https://www.npmjs.com/search?q=%s"),
        .init(keys: ["mdn"], name: "MDN", template: "https://developer.mozilla.org/en-US/search?q=%s"),
    ]

    /// The site whose name starts with what's typed (two letters or more, one word).
    static func match(_ text: String) -> SiteSearch? {
        let q = text.lowercased()
        guard q.count >= 2, !q.contains(" "), !q.contains(".") else { return nil }
        return all.first { $0.keys.contains(q) } ?? all.first { $0.keys[0].hasPrefix(q) }
    }
}

@MainActor @Observable
final class CommandBar {
    var open = false
    var text = ""
    var rows: [BarRow] = []
    var index = 0
    /// After "youtube" + Tab: what's typed searches that site.
    var site: SiteSearch?
    /// The chosen page opens beside the current one (Split View).
    var forSplit = false
    let suggester = Suggester()

    /// The row you moved to with the arrows or the pointer (kept when late suggestions reshuffle the list).
    var picked: String?

    var highlighted: BarRow? { rows.indices.contains(index) ? rows[index] : rows.first }

    func move(_ step: Int) {
        guard !rows.isEmpty else { return }
        index = min(max(0, index + step), rows.count - 1)
        picked = rows[index].id
    }
}

extension BrowserModel {
    /// ⌘T and the + buttons: the command bar, or (Settings → General) a new tab page as before.
    func newTabCommand() {
        if TabSettings.shared.commandBar {
            openCommandBar()
        } else {
            newTab()
            focusAddressRequest += 1
        }
    }

    func openCommandBar(forSplit: Bool = false) {
        guard !introPlaying, !onboardingOpen else { return }
        bar.text = ""
        bar.site = nil
        bar.forSplit = forSplit
        bar.index = 0
        bar.picked = nil
        bar.suggester.clear()
        refreshBar()
        Motion.run(Motion.snappy) { bar.open = true }
    }

    func closeCommandBar() {
        guard bar.open else { return }
        Motion.run(Motion.snappy) { bar.open = false }
        bar.suggester.clear()
        if let t = selected, t.url != nil { t.webView.window?.makeFirstResponder(t.webView) }
    }

    /// Opens what the bar chose: beside the page (split), in the empty tab you're on, or in a new tab.
    /// ⌥Return loads it in the current tab.
    func openFromBar(_ url: URL) {
        if bar.forSplit { openInSplit(url); return }
        if let t = selected, t.url == nil || NSEvent.modifierFlags.contains(.option) { t.load(url) }
        else { newTab(url: url, isPrivate: selected?.isPrivate ?? false) }
    }

    func runBar(_ row: BarRow?) {
        guard let row else { return }
        // "Search YouTube" keeps the bar open, now searching that site.
        if row.id.hasPrefix("site:") { row.run(self); return }
        closeCommandBar()
        row.run(self)
    }

    /// Rebuilds the rows for what's typed. Called when the text changes or suggestions arrive.
    func refreshBar(resetting: Bool = true) {
        let q = bar.text.trimmingCharacters(in: .whitespacesAndNewlines)
        var rows: [BarRow] = []
        if let site = bar.site {
            rows.append(BarRow(id: "sitego", icon: "magnifyingglass",
                               title: q.isEmpty ? L("Search \(site.name)") : L("Search \(site.name) for “\(q)”"),
                               hint: "↩") { m in
                if q.isEmpty { if let u = site.url(for: "").flatMap({ URL(string: "https://\($0.host ?? "")") }) { m.openFromBar(u) } }
                else if let u = site.url(for: q) { m.openFromBar(u) }
            })
            bar.rows = rows
            bar.index = 0
            return
        }
        guard !q.isEmpty else {
            // Nothing typed: the tabs you used last, then a few things you can do.
            let recent = tabs.filter { $0.id != selectedID && !$0.isPrivate && $0.url != nil }
                .sorted { $0.lastActive > $1.lastActive }.prefix(5)
            rows += recent.map(tabRow)
            rows += barActions().prefix(bar.forSplit ? 0 : 5)
            bar.rows = rows
            bar.index = 0
            return
        }
        let lower = q.lowercased()
        let primary: BarRow = AddressResolver.opensDirectly(q)
            ? BarRow(id: "open", icon: "globe", title: q, hint: L("Open")) { m in
                if let u = AddressResolver.url(for: q) { m.openFromBar(u) } }
            : BarRow(id: "search", icon: "magnifyingglass", title: q, hint: SearchSettings.shared.engine.title) { m in
                if let u = AddressResolver.searchURL(q) { m.openFromBar(u) } }
        let tabHits = bar.forSplit ? [] : tabs.filter { t in
            guard !t.isPrivate, t.url != nil, t.id != selectedID else { return false }
            return t.title.localizedCaseInsensitiveContains(q) || (t.url?.host?.localizedCaseInsensitiveContains(q) ?? false)
        }.sorted { $0.lastActive > $1.lastActive }.prefix(3).map(tabRow)
        // Commands that start with what's typed come first; ones that close or clear something come last.
        func rank(_ r: BarRow) -> Int { (r.careful ? 2 : 0) + (r.title.lowercased().hasPrefix(lower) ? 0 : 1) }
        let actionHits = bar.forSplit ? [] : barActions().filter { $0.title.localizedCaseInsensitiveContains(q) }
            .enumerated().sorted { a, b in (rank(a.element), a.offset) < (rank(b.element), b.offset) }.map(\.element)
        // Three letters that begin a command (or a tab's name) put it on top, so Return runs it.
        // Shorter text, and anything that closes or clears, never jumps ahead of what you typed.
        let strongAction = lower.count >= 3 && (actionHits.first.map { !$0.careful && $0.title.lowercased().hasPrefix(lower) } ?? false)
        let strongTab = lower.count >= 3 && tabHits.contains { r in
            r.title.lowercased().hasPrefix(lower) || r.detail.lowercased().hasPrefix(lower) }
        let suggestions = bar.suggester.rows.prefix(5).compactMap { s -> BarRow? in
            guard let u = s.target else { return nil }
            switch s {
            case .search(let text):
                guard text.lowercased() != lower else { return nil }
                return BarRow(id: s.id, icon: "magnifyingglass", title: text) { m in m.openFromBar(u) }
            case .site(let title, let url, let favorite):
                return BarRow(id: s.id, icon: favorite ? "star.fill" : "clock", title: title.isEmpty ? url : title,
                              detail: url.replacingOccurrences(of: "https://", with: "")) { m in m.openFromBar(u) }
            }
        }
        if let site = SiteSearch.match(q) {
            rows.append(BarRow(id: "site:" + site.name, icon: "text.magnifyingglass", title: L("Search \(site.name)"), hint: "Tab") { m in
                m.bar.site = site
                m.bar.text = ""
                m.refreshBar()
            })
        }
        if strongAction { rows += actionHits.prefix(4); rows += tabHits; rows.append(primary) }
        else if strongTab { rows += tabHits; rows.append(primary); rows += actionHits.prefix(3) }
        else { rows.append(primary); rows += tabHits; rows += actionHits.prefix(3) }
        rows += suggestions
        if !bar.forSplit, q.count >= 6, q.contains(" ") {
            rows.append(BarRow(id: "ask", icon: "sparkles", title: L("Ask Spark: \(q)"), hint: "Spark") { m in
                Task { await m.ask(q) }
            })
        }
        // The site-search hint never takes Return away from what you typed.
        let first = rows.firstIndex { !$0.id.hasPrefix("site:") } ?? 0
        bar.rows = Array(rows.prefix(10))
        // Late suggestions must not move the highlight off the row you chose.
        if !resetting, let picked = bar.picked, let i = bar.rows.firstIndex(where: { $0.id == picked }) {
            bar.index = i
        } else {
            bar.picked = nil
            bar.index = min(first, max(0, bar.rows.count - 1))
        }
    }

    private func tabRow(_ t: Tab) -> BarRow {
        let space = spaces.count > 1 ? spaces.first { $0.id == t.spaceID }?.name : nil
        let host = t.url?.host ?? ""
        return BarRow(id: "tab:" + t.id.uuidString, icon: t.pinned ? "pin.fill" : "square.on.square", title: t.title,
                      detail: space.map { "\(host) · \($0)" } ?? host, hint: L("Switch to Tab")) { m in
            Motion.run(Motion.snappy) { m.selectedID = t.id }
        }
    }

    /// Everything the bar can do, most useful first.
    private func barActions() -> [BarRow] {
        let tab = selected
        let hasPage = tab?.url != nil
        var a: [BarRow] = []
        func add(_ title: String, _ icon: String, _ hint: String = "", when: Bool = true, careful: Bool = false, id: String? = nil,
                 _ run: @escaping @MainActor (BrowserModel) -> Void) {
            if when { a.append(BarRow(id: "act:" + (id ?? title), icon: icon, title: title, hint: hint, careful: careful, run: run)) }
        }
        add(L("New Tab Page"), "plus", "") { m in m.newTab(); m.focusAddressRequest += 1 }
        add(L("New Space…"), "square.stack.3d.up", "") { $0.newSpace() }
        for (i, s) in spaces.enumerated() where s.id != spaceID {
            add(L("Go to \(s.name)"), s.isEmoji ? "square.stack.3d.up" : s.symbol, i < 9 ? "⌃\(i + 1)" : "", id: "space:" + s.id.uuidString) { $0.switchSpace(to: s.id) }
        }
        if let tab, hasPage, !tab.isPrivate {
            add(tab.pinned ? L("Unpin Tab") : L("Pin Tab"), "pin", "⌥⌘P") { $0.togglePin(tab) }
        }
        add(split(containing: tab) == nil ? L("Split View…") : L("Separate Split View"), "rectangle.split.2x1", "⌃⇧=", when: hasPage) { $0.splitCommand() }
        add(L("Reader"), "doc.plaintext", "⌥⌘R", when: hasPage) { $0.toggleReader() }
        add(L("Copy Link"), "link", "⇧⌘C", when: hasPage) { $0.copyLink() }
        add(L("Copy Link as Markdown"), "link", "⌥⇧⌘C", when: hasPage) { $0.copyLink(markdown: true) }
        add(L("Capture Page"), "camera.viewfinder", "⇧⌘2", when: hasPage) { $0.capturePage() }
        add(L("Hide an Element…"), "eye.slash", "⌥⇧⌘H", when: hasPage) { $0.hideElement() }
        add(L("Show Hidden Elements Again"), "eye", "", when: hiddenHere > 0, careful: true) { $0.showHiddenElements() }
        add(L("Tidy Tabs"), "wand.and.stars", "") { m in Task { await m.tidyTabs() } }
        add(L("New Folder…"), "folder.badge.plus", "") { $0.askForFolder() }
        add(L("Edit Space…"), "slider.horizontal.3", "") { $0.editSpace() }
        add(L("New Private Tab"), "eyeglasses", "⇧⌘N") { $0.newPrivateTab() }
        add(L("Archived Tabs"), "archivebox", "") { m in HistorySearch.shared.showArchive = true; m.historyOpen = true }
        add(L("History"), "clock", "⌘Y") { m in HistorySearch.shared.showArchive = false; m.historyOpen = true }
        add(L("Dark Mode"), "moon", "") { $0.setAppearance("dark") }
        add(L("Light Mode"), "sun.max", "") { $0.setAppearance("light") }
        add(L("Match System Appearance"), "circle.lefthalf.filled", "") { $0.setAppearance("") }
        add(nightOn ? L("Night Glass Off") : L("Night Glass On"), "moon.stars", "") { m in m.nightOn.toggle() }
        if ["http", "https"].contains(selected?.url?.scheme ?? "") {
            add(selected?.glassOn == true ? L("Glass Mode Off") : L("Glass Mode"), "cube.transparent", "⌥⌘G") { m in m.toggleGlass() }
        }
        add(tabLayout == .vertical ? L("Horizontal Tabs") : L("Vertical Tabs"), "rectangle.topthird.inset.filled", "⌥⌘T") { $0.toggleTabLayout() }
        add(L("Clear Cookies for This Site"), "trash", "", when: hasPage, careful: true) { $0.clearSiteData() }
        add(L("Clear Browsing Data…"), "trash", "⇧⌘⌫", careful: true) { $0.askToClearData() }
        add(L("Reload Without Cache"), "arrow.clockwise", "⌥⇧⌘R", when: hasPage) { $0.hardReload() }
        add(L("Find in Page"), "magnifyingglass", "⌘F", when: hasPage) { m in m.findOpen = true; m.findFocusRequest += 1 }
        add(L("Ask About This Page"), "sparkles", "⌘J", when: hasPage) { m in m.askOpen = true; m.askFocusRequest += 1 }
        add(L("Add to Favorites"), "star", "⌘D", when: hasPage) { $0.toggleBookmark() }
        add(L("Add to Magnet"), "paperclip", "⇧⌘M", when: hasPage) { m in Task { await m.addToMagnet() } }
        add(L("Duplicate Tab"), "plus.square.on.square", "", when: hasPage) { m in if let t = m.selected { m.duplicate(t) } }
        add(L("Picture in Picture"), "pip", "⇧⌘P", when: hasPage) { $0.pictureInPicture() }
        add(L("Mute Tab"), "speaker.slash", "⇧⌘U", when: hasPage) { m in if let t = m.selected { m.toggleMute(t) } }
        add(L("Print…"), "printer", "⌘P", when: hasPage) { $0.printPage() }
        add(L("Reopen Closed Tab"), "arrow.uturn.backward", "⇧⌘T", when: !closedTabs.isEmpty) { $0.reopenClosedTab() }
        add(L("Close Other Tabs"), "xmark.square", "", when: openTabs(in: spaceID).count > 1, careful: true) { m in if let t = m.selected { m.closeOthers(than: t) } }
        add(L("Hide or Show Sidebar"), "sidebar.left", "⌘S") { $0.toggleSidebar() }
        add(L("Take the Tour"), "map", "") { $0.takeTour() }
        return a
    }
}

struct CommandBarView: View {
    @Bindable var model: BrowserModel
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var bar = model.bar
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: bar.forSplit ? "rectangle.split.2x1" : "magnifyingglass")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
                if let site = bar.site {
                    Text(site.name).font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(Color.accentColor.opacity(0.3)))
                }
                TextField(bar.site != nil ? L("Search \(bar.site!.name)…")
                          : (bar.forSplit ? L("What goes beside this page?") : L("Search, enter an address, or type a command")),
                          text: $bar.text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 17))
                    .pointerStyle(.horizontalText)
                    .focused($focused)
                    .onSubmit { model.runBar(bar.highlighted) }
                    .onKeyPress(keys: [.return]) { press in
                        guard press.modifiers.contains(.option) else { return .ignored }
                        model.runBar(bar.highlighted)
                        return .handled
                    }
                    .onKeyPress(.downArrow) { bar.move(1); return .handled }
                    .onKeyPress(.upArrow) { bar.move(-1); return .handled }
                    .onKeyPress(.escape) { model.closeCommandBar(); return .handled }
                    .onKeyPress(.tab) {
                        guard let r = bar.rows.first(where: { $0.id.hasPrefix("site:") }) else { return .handled }
                        model.runBar(r)
                        return .handled
                    }
                    .onKeyPress(.delete) {
                        guard bar.site != nil, bar.text.isEmpty else { return .ignored }
                        bar.site = nil
                        model.refreshBar()
                        return .handled
                    }
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
            if !bar.rows.isEmpty {
                Divider().opacity(0.4)
                CommandBarRows(rows: bar.rows, index: bar.index, onPick: { model.runBar($0) },
                               onHover: { i in bar.index = i; if bar.rows.indices.contains(i) { bar.picked = bar.rows[i].id } })
            }
        }
        .frame(width: 620)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(nsColor: model.glassColor).opacity(0.86)))
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.2), lineWidth: 0.5) }
        .shadow(color: .black.opacity(0.3), radius: 26, y: 10)
        .onAppear { DispatchQueue.main.async { focused = true } }
        .onChange(of: bar.text) { _, text in
            if bar.site == nil {
                bar.suggester.update(text, model: model, isPrivate: model.selected?.isPrivate ?? false)
            }
            model.refreshBar()
        }
        .onChange(of: bar.suggester.rows) { model.refreshBar(resetting: false) }
        .accessibilityLabel("Command bar")
    }
}

/// The command bar's result rows.
struct CommandBarRows: View {
    let rows: [BarRow]
    let index: Int
    var onPick: (BarRow) -> Void = { _ in }
    var onHover: (Int) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 2) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                Button { onPick(row) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: row.icon).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 18)
                        Text(row.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        if !row.detail.isEmpty {
                            Text(row.detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        if !row.hint.isEmpty {
                            Text(row.hint).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary).fixedSize()
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(i == index ? Color.accentColor.opacity(0.28) : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { if $0 { onHover(i) } }
            }
        }
        .padding(6)
    }
}
