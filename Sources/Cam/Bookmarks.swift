import AppKit
import SwiftUI

// Bookmarks ("Favorites") and default-browser support.

struct Bookmark: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var url: String
}

@MainActor @Observable
final class BookmarkStore {
    private(set) var items: [Bookmark] = []
    private static let file = AppIdentity.supportDir.appendingPathComponent("bookmarks.json")

    init() {
        if let d = try? Data(contentsOf: Self.file), let list = try? JSONDecoder().decode([Bookmark].self, from: d) { items = list }
    }

    func contains(_ url: URL?) -> Bool { find(url) != nil }

    private func find(_ url: URL?) -> Int? {
        guard let u = url?.absoluteString else { return nil }
        return items.firstIndex { Self.same($0.url, u) }
    }

    /// ⌘D / the star: add the page, or remove it if it's already a favorite. Returns true if added.
    @discardableResult
    func toggle(url: URL?, title: String) -> Bool {
        guard let url, ["http", "https"].contains(url.scheme ?? "") else { return false }
        if let i = find(url) {
            Motion.run(Motion.snappy) { _ = items.remove(at: i) }
            save()
            return false
        }
        Motion.run(Motion.snappy) { items.append(Bookmark(title: title.isEmpty ? (url.host ?? url.absoluteString) : title, url: url.absoluteString)) }
        save()
        return true
    }

    /// Adds imported bookmarks (http/https only, skipping ones already saved). Returns how many were added.
    func importItems(_ list: [(title: String, url: String)]) -> Int {
        var known = Set(items.map(\.url))
        var added: [Bookmark] = []
        for (title, url) in list {
            guard let u = URL(string: url), ["http", "https"].contains(u.scheme ?? ""), !known.contains(url) else { continue }
            known.insert(url)
            added.append(Bookmark(title: title.isEmpty ? (u.host ?? url) : title, url: url))
        }
        guard !added.isEmpty else { return 0 }
        items += added
        save()
        return added.count
    }

    func remove(_ b: Bookmark) { Motion.run(Motion.snappy) { items.removeAll { $0.id == b.id } }; save() }

    func move(_ b: Bookmark, by offset: Int) {
        guard let i = items.firstIndex(of: b) else { return }
        let j = min(max(0, i + offset), items.count - 1)
        guard i != j else { return }
        Motion.run(Motion.snappy) { items.move(fromOffsets: IndexSet(integer: i), toOffset: j > i ? j + 1 : j) }
        save()
    }

    func rename(_ b: Bookmark, to title: String) {
        guard let i = items.firstIndex(of: b), !title.isEmpty else { return }
        items[i].title = title
        save()
    }

    func matches(_ text: String, limit: Int = 3) -> [Bookmark] {
        let q = text.lowercased()
        guard !q.isEmpty else { return [] }
        return Array(items.filter { $0.title.lowercased().contains(q) || $0.url.lowercased().contains(q) }.prefix(limit))
    }

    /// Same page ignoring a trailing slash and http/https.
    static func same(_ a: String, _ b: String) -> Bool {
        func n(_ s: String) -> String {
            var s = s.lowercased()
            for p in ["https://", "http://"] where s.hasPrefix(p) { s.removeFirst(p.count) }
            if s.hasPrefix("www.") { s.removeFirst(4) }
            while s.hasSuffix("/") { s.removeLast() }
            return s
        }
        return n(a) == n(b)
    }

    private func save() {
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(items).write(to: Self.file, options: .atomic)
    }
}

extension BrowserModel {
    func toggleBookmark() { if let tab = selected { toggleBookmark(tab) } }

    /// ⌘D and the star for the open tab; right-click → Add to Favorites for any tab.
    func toggleBookmark(_ tab: Tab) {
        guard let url = tab.url else { return }
        let added = bookmarks.toggle(url: url, title: tab.title)
        showToast(added ? L("★ Added to Favorites") : L("Removed from Favorites"))
        Haptic.tick()
    }

    /// Something dropped on the favorites: a tab is added, a favorite moves to `target`'s place.
    func dropOnFavorites(_ id: String?, at target: Bookmark? = nil) -> Bool {
        guard let id else { return false }
        if let tab = tabs.first(where: { $0.id.uuidString == id }) {
            guard !bookmarks.contains(tab.url) else { return false }
            toggleBookmark(tab)
            return true
        }
        guard let target, let from = bookmarks.items.firstIndex(where: { $0.id.uuidString == id }),
              let to = bookmarks.items.firstIndex(of: target), from != to else { return false }
        bookmarks.move(bookmarks.items[from], by: to - from)
        return true
    }

    func askToRename(_ b: Bookmark) {
        let a = NSAlert()
        a.messageText = L("Rename favorite")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = b.title
        a.accessoryView = field
        a.addButton(withTitle: L("Rename"))
        a.addButton(withTitle: L("Cancel"))
        a.window.initialFirstResponder = field
        guard a.runModal() == .alertFirstButtonReturn else { return }
        bookmarks.rename(b, to: field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Links from other apps (when Cam is the default browser), cam:// links, and opened .html files.
    func openExternal(_ url: URL) {
        var target = url
        if url.scheme == "cam" {
            // cam://open?url=https://… , or cam://example.com
            let c = URLComponents(url: url, resolvingAgainstBaseURL: false)
            if let u = c?.queryItems?.first(where: { $0.name == "url" })?.value, let v = AddressResolver.webURL(for: u) {
                target = v
            } else if let rest = url.absoluteString.split(separator: "://", maxSplits: 1).last,
                      let v = AddressResolver.webURL(for: String(rest).removingPercentEncoding ?? String(rest)) {
                target = v
            } else { return }
        }
        // Reuse an empty tab, else open a new one.
        if let tab = selected, tab.url == nil { tab.load(target) } else { newTab(url: target) }
    }

    /// Asks macOS to make Cam the default browser (macOS shows its own confirmation).
    func makeDefaultBrowser() {
        let app = Bundle.main.bundleURL
        for scheme in ["http", "https"] {
            NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: scheme) { _ in }
        }
    }

    var isDefaultBrowser: Bool {
        guard let u = URL(string: "https://example.com"),
              let app = NSWorkspace.shared.urlForApplication(toOpen: u) else { return false }
        return app.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL
            || Bundle(url: app)?.bundleIdentifier == Bundle.main.bundleIdentifier
    }
}

/// Favorites above the tabs in the sidebar: a small grid of icons, so many of them take little room
/// and the tabs stay in reach.
struct FavoritesSection: View {
    @Bindable var model: BrowserModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { Motion.run(Motion.snappy) { model.favoritesExpanded.toggle() } } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold))
                        .rotationEffect(.degrees(model.favoritesExpanded ? 90 : 0))
                    Text("Favorites").font(.system(size: 11, weight: .semibold))
                    Spacer()
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .padding(.horizontal, 10).padding(.vertical, 3)

            if model.favoritesExpanded {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 38, maximum: 56), spacing: 6)], spacing: 6) {
                    ForEach(model.bookmarks.items) { FavoriteButton(bookmark: $0, model: model, style: .tile) }
                }
                .padding(.bottom, 4)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .dropDestination(for: String.self) { ids, _ in model.dropOnFavorites(ids.first) }
    }
}

/// Favorites above the tab strip in the horizontal layout: icon and a short name.
struct FavoritesBar: View {
    let model: BrowserModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(model.bookmarks.items) { FavoriteButton(bookmark: $0, model: model, style: .chip) }
            }
        }
        .frame(height: 28)
        .dropDestination(for: String.self) { ids, _ in model.dropOnFavorites(ids.first) }
    }
}

struct FavoriteButton: View {
    enum Style { case tile, chip }
    let bookmark: Bookmark
    let model: BrowserModel
    let style: Style

    var body: some View {
        let current = model.selected?.url.map { BookmarkStore.same($0.absoluteString, bookmark.url) } ?? false
        let shape = RoundedRectangle(cornerRadius: style == .tile ? 11 : 14, style: .continuous)
        Button {
            guard let u = URL(string: bookmark.url) else { return }
            if NSEvent.modifierFlags.contains(.command) { model.newTab(url: u) }
            else if let t = model.selected { t.load(u) } else { model.newTab(url: u) }
        } label: {
            HStack(spacing: 6) {
                icon.frame(width: style == .tile ? 18 : 15, height: style == .tile ? 18 : 15)
                if style == .chip {
                    Text(bookmark.title).font(.system(size: 12, weight: current ? .semibold : .regular))
                        .lineLimit(1).truncationMode(.tail)
                        .frame(maxWidth: 130, alignment: .leading)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .padding(.horizontal, style == .chip ? 9 : 0)
            .frame(maxWidth: style == .tile ? .infinity : nil)
            .frame(height: style == .tile ? 38 : 26)
            .hoverLight(style == .tile ? 11 : 14)
            .background(shape.fill(.primary.opacity(current ? 0.16 : 0.07)))
            .contentShape(shape)
        }
        .buttonStyle(.pressable)
        .help("\(bookmark.title)\n\(bookmark.url)")
        .accessibilityLabel(bookmark.title)
        .contextMenu {
            Button("Open in New Tab") { if let u = URL(string: bookmark.url) { model.newTab(url: u) } }
            Button("Rename…") { model.askToRename(bookmark) }
            Divider()
            Button("Remove from Favorites") { model.bookmarks.remove(bookmark) }
        }
        .draggable(bookmark.id.uuidString)
        .dropDestination(for: String.self) { ids, _ in model.dropOnFavorites(ids.first, at: bookmark) }
    }

    private var icon: some View {
        let host = StartPageSettings.host(bookmark.url)
        return AsyncImage(url: URL(string: "https://\(host)/favicon.ico")) { phase in
            if let img = phase.image { img.resizable().interpolation(.high).scaledToFit() }
            else {
                Text(String(host.prefix(1)).uppercased())
                    .font(.system(size: style == .tile ? 15 : 12, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
            }
        }
    }
}
