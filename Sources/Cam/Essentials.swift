import AppKit
import SwiftUI
import WebKit

// The small things every browser has: reopen a closed tab, print, the history window,
// clearing browsing data, sites that ask for a login, pages that crash, the Web Inspector.

struct ClosedTab {
    let url: URL
    let index: Int
    let space: UUID
}

extension BrowserModel {
    // MARK: closed tabs (memory only, never private ones)

    func rememberClosed(_ tab: Tab, at index: Int) {
        guard !tab.isPrivate, let url = tab.url else { return }
        closedTabs.append(ClosedTab(url: url, index: index, space: tab.spaceID))
        if closedTabs.count > 25 { closedTabs.removeFirst() }
    }

    func reopenClosedTab() {
        guard let last = closedTabs.popLast() else { return }
        // In the space it was closed in (if that space still exists), back where it was.
        let space = spaces.contains { $0.id == last.space } ? last.space : spaceID
        let tab = newTab(url: last.url, space: space)
        if let i = tabs.firstIndex(where: { $0.id == tab.id }), last.index < tabs.count, i != last.index {
            tabs.insert(tabs.remove(at: i), at: last.index)
        }
    }

    func duplicate(_ tab: Tab) {
        guard let url = tab.url else { return }
        newTab(url: url, isPrivate: tab.isPrivate)
    }

    func closeOthers(than tab: Tab) {
        for t in openTabs(in: tab.spaceID) where t.id != tab.id { close(t) }
    }

    /// Drag and drop in the tab list: puts the dragged tab where the target tab is.
    func moveTab(_ id: String, to target: Tab) -> Bool {
        guard let from = tabs.firstIndex(where: { $0.id.uuidString == id }),
              let to = tabs.firstIndex(where: { $0.id == target.id }), from != to else { return false }
        let moved = tabs[from]
        guard moved.spaceID == target.spaceID else { return false }
        // Dropped among pinned tabs (or into a folder) it becomes one of them; among ordinary tabs, ordinary.
        if target.pinned && (moved.isPrivate || (moved.url == nil && moved.pinnedURL == nil)) { return false }
        Motion.run(Motion.snappy) {
            if target.pinned != moved.pinned || target.folderID != moved.folderID {
                moved.pinned = target.pinned
                moved.pinnedURL = target.pinned ? (moved.pinnedURL ?? moved.url) : nil
                moved.pinnedTitle = target.pinned ? (moved.pinnedTitle ?? moved.title) : nil
                moved.folderID = target.folderID
            }
            tabs.insert(tabs.remove(at: from), at: to)
        }
        return true
    }

    // MARK: print

    func printPage() {
        guard let tab = selected, tab.url != nil, let window = tab.webView.window else { return }
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.horizontalPagination = .fit
        let op = tab.webView.printOperation(with: info)
        op.view?.frame = tab.webView.bounds       // WebKit's print view starts empty and prints nothing
        op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    // MARK: crashed pages

    /// WebKit's page process died (out of memory, a WebKit bug). Background tabs go to sleep and
    /// reload when selected; the visible one reloads once, then says so instead of looping.
    func pageCrashed(_ webView: WKWebView) {
        guard let tab = tab(for: webView) else { return }
        let again = Date().timeIntervalSince(tab.lastCrash) < 60
        tab.lastCrash = Date()
        guard shownIDs.contains(tab.id) else { tab.sleep(); return }
        if again, let url = tab.url {
            webView.loadSimulatedRequest(URLRequest(url: url), responseHTML: ErrorPage.html(
                title: L("This page keeps crashing"),
                body: L("It stopped working twice in a minute. Reload to try again."), warning: false))
        } else {
            webView.reload()
        }
    }

    // MARK: clear browsing data

    /// The dialog opens with what was cleared last time.
    func askToClearData() {
        let saved = UserDefaults.standard.dictionary(forKey: "clearData") ?? [:]
        let a = NSAlert()
        a.messageText = L("Clear browsing data")
        a.informativeText = L("Favorites, saved passwords and downloaded files are kept.")
        let range = NSPopUpButton()
        range.addItems(withTitles: [L("Last hour"), L("Last 24 hours"), L("Last 7 days"), L("All time")])
        range.selectItem(at: min(max(saved["range"] as? Int ?? 0, 0), range.numberOfItems - 1))
        func box(_ title: String, on: Bool) -> NSButton {
            let b = NSButton(checkboxWithTitle: title, target: nil, action: nil)
            b.state = on ? .on : .off
            return b
        }
        let historyBox = box(L("History"), on: saved["history"] as? Bool ?? true)
        let cookies = box(L("Cookies and site data (signs you out of sites)"), on: saved["cookies"] as? Bool ?? false)
        let cache = box(L("Cached files"), on: saved["cache"] as? Bool ?? true)
        let stack = NSStackView(views: [range, historyBox, cookies, cache])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.frame = NSRect(origin: .zero, size: NSSize(width: 320, height: stack.fittingSize.height))
        a.accessoryView = stack
        a.addButton(withTitle: L("Clear"))
        a.addButton(withTitle: L("Cancel"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        UserDefaults.standard.set(["range": range.indexOfSelectedItem, "history": historyBox.state == .on,
                                   "cookies": cookies.state == .on, "cache": cache.state == .on] as [String: Any], forKey: "clearData")
        let hours: [Double?] = [1, 24, 24 * 7, nil]
        let since = hours[range.indexOfSelectedItem].map { Date().addingTimeInterval(-$0 * 3600) } ?? .distantPast
        if historyBox.state == .on {
            history.clear(since: since)
            archive.clear(since: since)
            closedTabs = []
        }
        let caches: Set<String> = [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeFetchCache]
        var types = Set<String>()
        if cache.state == .on { types.formUnion(caches) }
        if cookies.state == .on { types.formUnion(WKWebsiteDataStore.allWebsiteDataTypes().subtracting(caches)) }
        guard !types.isEmpty else { showToast(L("Cleared")); return }
        // Every space's data: the shared store and the stores of spaces with their own logins.
        let stores = dataStores
        for (i, store) in stores.enumerated() {
            store.removeData(ofTypes: types, modifiedSince: since) { [weak self] in
                MainActor.assumeIsolated { if i == stores.count - 1 { self?.showToast(L("Cleared")) } }
            }
        }
    }
}

// MARK: - Sites that ask for a login (HTTP authentication)

enum SiteLogin {
    static let methods = [NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest, NSURLAuthenticationMethodNTLM]

    @MainActor private static weak var sheet: NSWindow?

    /// Another tab came to the front: a login window must never sit over a different page.
    @MainActor static func dismiss() {
        guard let s = sheet, let parent = s.sheetParent else { return }
        parent.endSheet(s, returnCode: .cancel)
    }

    /// Shows a sheet for the page's own login. nil = cancelled.
    @MainActor static func ask(_ space: URLProtectionSpace, failed: Bool, in window: NSWindow,
                               done: @escaping @MainActor (URLCredential?) -> Void) {
        let a = NSAlert()
        a.messageText = L("Sign in to \(space.host)")
        var lines = [String]()
        if failed { lines.append(L("That name or password wasn't accepted.")) }
        if space.protocol != NSURLProtectionSpaceHTTPS, !["localhost", "127.0.0.1", "::1"].contains(space.host) { lines.append(L("This connection isn't encrypted: others on the network could read the password.")) }
        a.informativeText = lines.joined(separator: "\n")
        let user = NSTextField(frame: NSRect(x: 0, y: 30, width: 260, height: 22))
        user.placeholderString = L("User name")
        let pass = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 22))
        pass.placeholderString = L("Password")
        user.nextKeyView = pass
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 52))
        box.addSubview(user)
        box.addSubview(pass)
        a.accessoryView = box
        a.addButton(withTitle: L("Sign In"))
        a.addButton(withTitle: L("Cancel"))
        a.window.initialFirstResponder = user
        sheet = a.window
        a.beginSheetModal(for: window) { r in
            MainActor.assumeIsolated {
                a.window.orderOut(nil)      // AppKit leaves it on screen if the page behind it changed meanwhile
                done(r == .alertFirstButtonReturn
                     ? URLCredential(user: user.stringValue, password: pass.stringValue, persistence: .forSession) : nil)
            }
        }
    }
}

// MARK: - Web Inspector

enum Inspector {
    static var on: Bool {
        get { UserDefaults.standard.bool(forKey: "webInspector") }
        set { UserDefaults.standard.set(newValue, forKey: "webInspector") }
    }

    /// `isInspectable` allows Safari's Develop menu; WebKit's own "Inspect Element" item needs a
    /// preference that isn't public API, so it's only set if this WebKit has it.
    @MainActor static func apply(to webView: WKWebView) {
        webView.isInspectable = on
        let p = webView.configuration.preferences
        if p.responds(to: NSSelectorFromString("_setDeveloperExtrasEnabled:")) {
            p.setValue(on, forKey: "developerExtrasEnabled")
        }
    }
}

// MARK: - History window

@MainActor @Observable
final class HistorySearch {
    static let shared = HistorySearch()
    var text = ""
    /// The window shows archived tabs instead of history.
    var showArchive = false
}

struct HistoryView: View {
    let model: BrowserModel
    @Bindable var search = HistorySearch.shared

    private struct Day: Identifiable {
        let id: Date
        let entries: [HistoryEntry]
    }

    private var days: [Day] {
        let q = search.text.trimmingCharacters(in: .whitespaces)
        let hits = model.history.entries.values.filter {
            q.isEmpty || $0.title.localizedCaseInsensitiveContains(q) || $0.url.localizedCaseInsensitiveContains(q)
        }
        return Dictionary(grouping: hits) { Calendar.current.startOfDay(for: $0.lastVisit) }
            .map { Day(id: $0.key, entries: $0.value.sorted { $0.lastVisit > $1.lastVisit }) }
            .sorted { $0.id > $1.id }
    }

    var body: some View {
        let days = days
        VStack(spacing: 0) {
            HStack {
                Picker("", selection: $search.showArchive) {
                    Text("History").tag(false)
                    Text("Archived Tabs").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                TextField(search.showArchive ? L("Search archived tabs") : L("Search history"), text: $search.text).textFieldStyle(.roundedBorder)
                if search.showArchive {
                    Button("Empty Archive") { model.archive.clear() }.disabled(model.archive.items.isEmpty)
                } else {
                    Button("Clear Browsing Data…") { model.askToClearData() }
                }
                Button("Done") { model.historyOpen = false }.keyboardShortcut(.cancelAction)
            }
            .padding(14)
            if search.showArchive {
                archiveList
            } else if days.isEmpty {
                ContentUnavailableView(search.text.isEmpty ? L("No history yet") : L("Nothing found"), systemImage: "clock")
                    .frame(maxHeight: .infinity)
            } else {
                List {
                    ForEach(days) { day in
                        Section(Self.dayFormat.string(from: day.id)) {
                            ForEach(day.entries) { row($0) }
                        }
                    }
                }
            }
        }
        .frame(width: 640, height: 520)
        .onDisappear { search.text = ""; search.showArchive = false }
    }

    @ViewBuilder private var archiveList: some View {
        let q = search.text.trimmingCharacters(in: .whitespaces)
        let hits = model.archive.items.filter {
            q.isEmpty || $0.title.localizedCaseInsensitiveContains(q) || $0.url.localizedCaseInsensitiveContains(q)
        }
        if hits.isEmpty {
            ContentUnavailableView(q.isEmpty ? L("No archived tabs") : L("Nothing found"), systemImage: "archivebox",
                                   description: Text(q.isEmpty ? L("Tabs you haven't looked at for a while can go here by themselves. Choose when in Settings → General.") : ""))
                .frame(maxHeight: .infinity)
        } else {
            List(hits) { item in
                HStack(spacing: 10) {
                    Text(Self.archiveFormat.string(from: item.archived)).font(.caption).monospacedDigit()
                        .foregroundStyle(.secondary).frame(width: 78, alignment: .leading)
                    Button { model.historyOpen = false; model.restore(item) } label: {
                        HStack(spacing: 8) {
                            Text(item.title.isEmpty ? item.url : item.title).lineLimit(1)
                            Text(StartPageSettings.host(item.url)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            if !item.space.isEmpty && model.spaces.count > 1 {
                                Text(item.space).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(item.url)
                    Button { model.archive.remove(item) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                        .buttonStyle(.plain).foregroundStyle(.secondary).help("Remove from the archive")
                }
            }
        }
    }

    private static let archiveFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "d MMM HH:mm"
        return f
    }()

    private func row(_ e: HistoryEntry) -> some View {
        HStack(spacing: 10) {
            Text(Self.timeFormat.string(from: e.lastVisit)).font(.caption).monospacedDigit()
                .foregroundStyle(.secondary).frame(width: 44, alignment: .leading)
            Button {
                guard let u = URL(string: e.url) else { return }
                model.historyOpen = false
                if let tab = model.selected, tab.url == nil { tab.load(u) } else { model.newTab(url: u) }
            } label: {
                HStack(spacing: 8) {
                    Text(e.title.isEmpty ? e.url : e.title).lineLimit(1)
                    Text(StartPageSettings.host(e.url)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(e.url)
            Button { model.history.remove(e.url) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Remove from history")
        }
    }

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEEE, d MMMM yyyy"
        return f
    }()
    private static let timeFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f
    }()
}

/// Right-click and drag-to-reorder, shared by both tab layouts.
struct TabActions: ViewModifier {
    let tab: Tab

    func body(content: Content) -> some View {
        content
            .background(MiddleClickArea(tab: tab))
            .contextMenu {
                if let model = BrowserModel.current {
                    Button("Reload") { tab.webView.reload() }.disabled(tab.url == nil || tab.isAsleep)
                    Button("Duplicate Tab") { model.duplicate(tab) }.disabled(tab.url == nil)
                    Button("Copy Address") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(tab.url?.absoluteString ?? "", forType: .string)
                    }
                    .disabled(tab.url == nil)
                    Divider()
                    Button(tab.pinned ? L("Unpin Tab") : L("Pin Tab")) { model.togglePin(tab) }
                        .disabled(tab.isPrivate || (tab.url == nil && !tab.pinned))
                    if tab.pinned, tab.url != nil, tab.url != tab.pinnedURL {
                        Button("Pin This Page Instead") { model.repin(tab) }
                    }
                    Menu("Move to Folder") {
                        ForEach(model.folders(in: tab.spaceID)) { f in
                            Button(f.name) { model.move(tab, toFolder: f) }.disabled(tab.folderID == f.id)
                        }
                        if tab.folderID != nil { Button("Out of the Folder") { model.move(tab, toFolder: nil) } }
                        Divider()
                        Button("New Folder…") { model.askForFolder(with: tab) }
                    }
                    .disabled(tab.isPrivate || (tab.url == nil && !tab.pinned))
                    Menu("Move to Space") {
                        ForEach(model.spaces) { s in
                            Button(s.name) { model.move(tab, toSpace: s.id) }.disabled(s.id == tab.spaceID)
                        }
                        Divider()
                        Button("New Space…") { model.newSpace(moving: tab) }
                    }
                    if model.split(containing: tab) != nil {
                        Button("Separate Split View") { model.endSplit(containing: tab) }
                    } else if let here = model.selected, here.id != tab.id {
                        Button("Open in Split View") { model.openSplit(here, with: tab) }
                            .disabled(here.url == nil || tab.url == nil || here.spaceID != tab.spaceID)
                    }
                    Button(model.bookmarks.contains(tab.url) ? L("Remove from Favorites") : L("Add to Favorites")) { model.toggleBookmark(tab) }
                        .disabled(!["http", "https"].contains(tab.url?.scheme ?? ""))
                    Divider()
                    Button(tab.pinned ? L("Close (It Stays Pinned)") : L("Close Tab")) { model.close(tab) }
                    Button("Close Other Tabs") { model.closeOthers(than: tab) }.disabled(model.openTabs(in: tab.spaceID).count < 2)
                    Button("Reopen Closed Tab") { model.reopenClosedTab() }.disabled(model.closedTabs.isEmpty)
                }
            }
            .draggable(tab.id.uuidString)
            .dropDestination(for: String.self) { ids, _ in
                ids.first.map { BrowserModel.current?.moveTab($0, to: tab) ?? false } ?? false
            }
    }
}
