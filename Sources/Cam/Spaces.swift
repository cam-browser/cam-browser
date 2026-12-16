import SwiftUI
import WebKit

// Spaces: a set of tabs for one part of your day (work, home, a project). Each has a name, an icon,
// optionally its own glass colour and clarity, and optionally its own logins. Inside a space, tabs
// can be pinned (they stay, and go home when closed) and pinned tabs can sit in folders.

struct Space: Identifiable, Equatable {
    var id = UUID()
    var name: String
    /// An SF Symbol name, or an emoji.
    var symbol: String
    /// The glass colour of this space ("#RRGGBB"). nil: the glass follows the page, as always.
    var colorHex: String?
    /// This space's own clarity (0 clear … 1 solid). nil: the window's.
    var opacity: Double?
    /// Its own cookies and logins, apart from every other space.
    var isolated = false

    var color: NSColor? { colorHex.flatMap(NSColor.init(hex:)) }
    var isEmoji: Bool { symbol.unicodeScalars.contains { !$0.isASCII } }

    var stored: [String: String] {
        var d = ["id": id.uuidString, "name": name, "symbol": symbol]
        if let colorHex { d["color"] = colorHex }
        if let opacity { d["opacity"] = String(opacity) }
        if isolated { d["isolated"] = "1" }
        return d
    }

    init(name: String, symbol: String) { self.name = name; self.symbol = symbol }

    init?(stored d: [String: String]) {
        guard let id = d["id"].flatMap(UUID.init(uuidString:)), let name = d["name"], !name.isEmpty else { return nil }
        self.id = id
        self.name = name
        symbol = d["symbol"] ?? "circle.fill"
        colorHex = d["color"].flatMap { NSColor(hex: $0) == nil ? nil : $0 }
        opacity = d["opacity"].flatMap(Double.init).map { min(1, max(0, $0)) }
        isolated = d["isolated"] == "1"
    }

    static let symbols = ["house.fill", "briefcase.fill", "person.fill", "book.fill", "graduationcap.fill", "cart.fill",
                          "gamecontroller.fill", "airplane", "heart.fill", "star.fill", "music.note", "film.fill",
                          "hammer.fill", "paintbrush.fill", "leaf.fill", "flame.fill", "moon.fill", "sun.max.fill",
                          "cup.and.saucer.fill", "dumbbell.fill", "banknote.fill", "camera.fill", "globe", "sparkles"]
    /// Sunrise colours first, then cooler ones.
    static let colors = ["#F26B3A", "#F4A340", "#E9C46A", "#7BC8A4", "#5AA9E6", "#6F81FB", "#C77DFF", "#EF6F8E", "#5B6470"]
}

struct TabFolder: Identifiable, Equatable {
    var id = UUID()
    var spaceID: UUID
    var name: String
    var collapsed = false

    var stored: [String: String] {
        ["id": id.uuidString, "space": spaceID.uuidString, "name": name, "collapsed": collapsed ? "1" : "0"]
    }

    init(spaceID: UUID, name: String) { self.spaceID = spaceID; self.name = name }

    init?(stored d: [String: String]) {
        guard let id = d["id"].flatMap(UUID.init(uuidString:)), let space = d["space"].flatMap(UUID.init(uuidString:)),
              let name = d["name"] else { return nil }
        self.id = id
        spaceID = space
        self.name = name
        collapsed = d["collapsed"] == "1"
    }
}

extension NSColor {
    convenience init?(hex: String) {
        let h = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    var hex: String {
        guard let c = usingColorSpace(.sRGB) else { return "#808080" }
        return String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()),
                      Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }
}

/// What the space editor is editing (SwiftUI's @State isn't available without Xcode).
@MainActor @Observable
final class SpaceDraft {
    /// nil: a new space.
    let id: UUID?
    var name: String
    var symbol: String
    var colorHex: String?
    var ownOpacity: Bool
    var opacity: Double
    var isolated: Bool
    /// A tab that moves into the new space once it exists.
    var moving: UUID?

    init(_ space: Space?, glass: Double, moving: UUID? = nil) {
        id = space?.id
        name = space?.name ?? ""
        symbol = space?.symbol ?? Space.symbols[1]
        colorHex = space?.colorHex
        ownOpacity = space?.opacity != nil
        opacity = space?.opacity ?? glass
        isolated = space?.isolated ?? false
        self.moving = moving
    }
}

extension BrowserModel {
    var currentSpace: Space? { spaces.first { $0.id == spaceID } }

    func tabs(in space: UUID) -> [Tab] { tabs.filter { $0.spaceID == space } }
    func openTabs(in space: UUID) -> [Tab] { tabs.filter { $0.spaceID == space && !$0.pinned } }
    func pinnedTabs(in space: UUID) -> [Tab] { tabs.filter { $0.spaceID == space && $0.pinned && $0.folderID == nil } }
    func folders(in space: UUID) -> [TabFolder] { folders.filter { $0.spaceID == space } }

    /// A closed folder still shows the tab you're on.
    func shownTabs(in folder: TabFolder) -> [Tab] {
        tabs.filter { $0.folderID == folder.id && $0.pinned && (!folder.collapsed || $0.id == selectedID) }
    }

    /// The space's tabs in the order the sidebar shows them: pinned, folders, then the rest.
    func orderedTabs(in space: UUID) -> [Tab] {
        pinnedTabs(in: space) + folders(in: space).flatMap { shownTabs(in: $0) } + openTabs(in: space)
    }

    /// The tab a web view belongs to (a Peek isn't in `tabs`).
    func tab(for webView: WKWebView?) -> Tab? {
        guard let webView else { return nil }
        return tabs.first { $0.webView === webView } ?? (peek?.webView === webView ? peek : nil)
    }

    /// Tabs of a space with its own logins use that space's data store; extensions don't run there.
    func configuration(forSpace id: UUID) -> WKWebViewConfiguration {
        guard spaces.first(where: { $0.id == id })?.isolated == true else { return configuration }
        if let c = spaceConfigurations[id] { return c }
        let c = configuration.copy() as! WKWebViewConfiguration
        c.websiteDataStore = WKWebsiteDataStore(forIdentifier: id)
        c.webExtensionController = nil
        spaceConfigurations[id] = c
        return c
    }

    /// Every persistent data store Cam uses (clearing browsing data covers all of them).
    var dataStores: [WKWebsiteDataStore] {
        [.default()] + spaces.filter(\.isolated).map { WKWebsiteDataStore(forIdentifier: $0.id) }
    }

    // MARK: switching

    func switchSpace(to id: UUID) {
        guard id != spaceID, spaces.contains(where: { $0.id == id }) else { return }
        closePeek()
        let target = lastSelectedInSpace[id].flatMap { last in tabs.first { $0.id == last && $0.spaceID == id } }
            ?? openTabs(in: id).first ?? tabs(in: id).first
        Motion.run(Motion.smooth) {
            spaceID = id
            if let target { selectedID = target.id }
        }
        if target == nil { newTab(space: id) }
        Haptic.step()
    }

    func switchSpace(offset: Int) {
        guard spaces.count > 1, let i = spaces.firstIndex(where: { $0.id == spaceID }) else { return }
        switchSpace(to: spaces[(i + offset + spaces.count) % spaces.count].id)
    }

    func switchSpace(index: Int) {
        guard spaces.indices.contains(index) else { return }
        switchSpace(to: spaces[index].id)
    }

    // MARK: making, changing, deleting

    func newSpace(moving tab: Tab? = nil) { spaceEditor = SpaceDraft(nil, glass: glassOpacity, moving: tab?.id) }
    func editSpace(_ space: Space? = nil) {
        guard let s = space ?? currentSpace else { return }
        spaceEditor = SpaceDraft(s, glass: glassOpacity)
    }

    /// The editor's Done button.
    func commit(_ d: SpaceDraft) {
        let name = d.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let symbol = d.symbol.trimmingCharacters(in: .whitespacesAndNewlines)
        spaceEditor = nil
        guard !name.isEmpty else { return }
        if let id = d.id, let i = spaces.firstIndex(where: { $0.id == id }) {
            let wasIsolated = spaces[i].isolated
            Motion.run(Motion.smooth) {
                spaces[i].name = name
                spaces[i].symbol = symbol.isEmpty ? spaces[i].symbol : symbol
                spaces[i].colorHex = d.colorHex
                spaces[i].opacity = d.ownOpacity ? d.opacity : nil
                spaces[i].isolated = d.isolated
            }
            if wasIsolated != d.isolated { rebuildTabs(in: id) }
            return
        }
        var s = Space(name: name, symbol: symbol.isEmpty ? Space.symbols[1] : symbol)
        s.colorHex = d.colorHex
        s.opacity = d.ownOpacity ? d.opacity : nil
        s.isolated = d.isolated
        spaces.append(s)
        if let moving = d.moving, let tab = tabs.first(where: { $0.id == moving }) { move(tab, toSpace: s.id) }
        switchSpace(to: s.id)
    }

    func askToDelete(_ space: Space) {
        guard spaces.count > 1 else { return }
        let n = tabs(in: space.id).count
        let a = NSAlert()
        a.messageText = L("Delete the space “\(space.name)”?")
        a.informativeText = (n == 0 ? L("It has no tabs.") : (n == 1 ? L("Its tab closes with it.") : L("Its \(n) tabs and their folders close with it.")))
            + (space.isolated ? " " + L("Its own logins are removed too.") : "")
        a.alertStyle = .warning
        a.addButton(withTitle: L("Delete"))
        a.addButton(withTitle: L("Cancel"))
        if a.runModal() == .alertFirstButtonReturn { deleteSpace(space.id) }
    }

    func deleteSpace(_ id: UUID) {
        guard spaces.count > 1, let i = spaces.firstIndex(where: { $0.id == id }) else { return }
        if spaceID == id { switchSpace(to: spaces[i == 0 ? 1 : i - 1].id) }
        let gone = tabs(in: id)
        for t in gone {
            endSplit(containing: t)
            if !t.noExtensions { ExtensionManager.shared.tabClosed(t) }
            NowPlaying.shared.ended(t)
            t.retire()
        }
        let wasIsolated = spaces[i].isolated
        Motion.run(Motion.smooth) {
            tabs.removeAll { $0.spaceID == id }
            folders.removeAll { $0.spaceID == id }
            spaces.remove(at: i)
        }
        lastSelectedInSpace[id] = nil
        spaceConfigurations[id] = nil
        updateDockBadge()
        if wasIsolated { removeStore(id) }
    }

    /// A space's logins became separate (or shared again): its pages are reopened in the right store.
    private func rebuildTabs(in id: UUID) {
        let isolated = spaces.first { $0.id == id }?.isolated == true
        if !isolated { spaceConfigurations[id] = nil }
        var list = tabs
        var reselect: UUID?
        for (i, old) in list.enumerated() where old.spaceID == id && !old.isPrivate {
            let new = replacement(for: old, space: id, isolated: isolated)
            if selectedID == old.id { reselect = new.id }
            list[i] = new
        }
        tabs = list
        if let reselect { selectedID = reselect }
        // Shared logins again: the space's own store (and the logins in it) goes.
        if !isolated { removeStore(id) }
    }

    /// Deletes a space's own data store. WebKit refuses while a page of it is still alive, so try a few times.
    func removeStore(_ id: UUID, attempt: Int = 0) {
        let waits: [Double] = [3, 10, 30]
        guard attempt < waits.count else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + waits[attempt]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Turned on again meanwhile: the store is in use, leave it.
                if self.spaces.first(where: { $0.id == id })?.isolated == true { return }
                WKWebsiteDataStore.remove(forIdentifier: id) { error in
                    guard error != nil else { return }
                    DispatchQueue.main.async { MainActor.assumeIsolated { self.removeStore(id, attempt: attempt + 1) } }
                }
            }
        }
    }

    /// The same tab in another data store: its page reloads there (asleep until you look at it).
    private func replacement(for old: Tab, space: UUID, isolated: Bool) -> Tab {
        endSplit(containing: old)
        if !old.noExtensions { ExtensionManager.shared.tabClosed(old) }
        let new = Tab(configuration: configuration(forSpace: space), restoring: old.url ?? old.pinnedURL,
                      title: old.title, space: space, isolated: isolated)
        new.pinned = old.pinned
        new.pinnedURL = old.pinnedURL
        new.pinnedTitle = old.pinnedTitle
        new.folderID = old.folderID
        new.lastActive = old.lastActive
        wire(new)
        if !new.noExtensions { ExtensionManager.shared.tabOpened(new) }
        if lastSelectedInSpace[old.spaceID] == old.id { lastSelectedInSpace[old.spaceID] = nil }
        NowPlaying.shared.ended(old)
        old.retire()
        return new
    }

    // MARK: moving tabs between spaces, pinning, folders

    func move(_ tab: Tab, toSpace id: UUID) {
        guard tab.spaceID != id, let i = tabs.firstIndex(where: { $0.id == tab.id }),
              let target = spaces.first(where: { $0.id == id }) else { return }
        let from = tab.spaceID
        let wasSelected = selectedID == tab.id
        endSplit(containing: tab)
        // You stay where you are: pick what you see next before the tab leaves.
        let stay = orderedTabs(in: from).filter { $0.id != tab.id }
        let sameStore = tab.isPrivate || (tab.isolated == false && target.isolated == false)
        Motion.run(Motion.snappy) {
            if sameStore {
                tab.spaceID = id
                tab.folderID = nil
                tabs.append(tabs.remove(at: i))
            } else {
                let new = replacement(for: tab, space: id, isolated: target.isolated)
                new.folderID = nil
                tabs.remove(at: i)
                tabs.append(new)
            }
        }
        if lastSelectedInSpace[from] == tab.id { lastSelectedInSpace[from] = nil }
        guard wasSelected, spaceID == from else { return }
        if let next = stay.filter({ !$0.isAsleep }).max(by: { $0.lastActive < $1.lastActive }) ?? stay.first {
            selectedID = next.id
        } else {
            newTab(space: from)
        }
        showToast(L("Moved to \(target.name)"))
    }

    func togglePin(_ tab: Tab) {
        guard !tab.isPrivate else { return }
        if tab.pinned {
            Motion.run(Motion.snappy) { tab.pinned = false; tab.folderID = nil; tab.pinnedURL = nil; tab.pinnedTitle = nil }
        } else {
            guard let url = tab.url else { return }
            Motion.run(Motion.snappy) { tab.pinned = true; tab.pinnedURL = url; tab.pinnedTitle = tab.title }
        }
        Haptic.tick()
        scheduleSessionSave()
    }

    /// The pinned tab now comes home to the page it's showing.
    func repin(_ tab: Tab) {
        guard tab.pinned, let url = tab.url else { return }
        tab.pinnedURL = url
        tab.pinnedTitle = tab.title
        scheduleSessionSave()
    }

    @discardableResult
    func addFolder(named name: String, in space: UUID? = nil) -> TabFolder {
        let f = TabFolder(spaceID: space ?? spaceID, name: name)
        Motion.run(Motion.snappy) { folders.append(f) }
        return f
    }

    func move(_ tab: Tab, toFolder folder: TabFolder?) {
        guard !tab.isPrivate, tab.url != nil || tab.pinnedURL != nil else { return }
        if let folder, tab.spaceID != folder.spaceID { return }
        Motion.run(Motion.snappy) {
            if !tab.pinned { tab.pinned = true; tab.pinnedURL = tab.url; tab.pinnedTitle = tab.title }
            tab.folderID = folder?.id
            if let folder, let i = folders.firstIndex(where: { $0.id == folder.id }) { folders[i].collapsed = false }
        }
        scheduleSessionSave()
    }

    func askForFolder(with tab: Tab? = nil) {
        guard let name = Self.askName(title: L("New folder"), value: "", button: L("Create")) else { return }
        let f = addFolder(named: name, in: tab?.spaceID)
        if let tab { move(tab, toFolder: f) }
    }

    func askToRename(_ folder: TabFolder) {
        guard let name = Self.askName(title: L("Rename folder"), value: folder.name, button: L("Rename")),
              let i = folders.firstIndex(where: { $0.id == folder.id }) else { return }
        folders[i].name = name
    }

    /// The folder goes; its tabs stay pinned.
    func remove(_ folder: TabFolder) {
        Motion.run(Motion.snappy) {
            for t in tabs where t.folderID == folder.id { t.folderID = nil }
            folders.removeAll { $0.id == folder.id }
        }
    }

    func toggle(_ folder: TabFolder) {
        guard let i = folders.firstIndex(where: { $0.id == folder.id }) else { return }
        Motion.run(Motion.snappy) { folders[i].collapsed.toggle() }
    }

    /// A tab dropped on a folder's row goes into it.
    func drop(_ id: String?, on folder: TabFolder) -> Bool {
        guard let tab = tabs.first(where: { $0.id.uuidString == id }), tab.spaceID == folder.spaceID,
              !tab.isPrivate, tab.url != nil || tab.pinnedURL != nil else { return false }
        move(tab, toFolder: folder)
        return true
    }

    /// A tab dropped on a space's icon moves there.
    func drop(_ id: String?, onSpace space: Space) -> Bool {
        guard let tab = tabs.first(where: { $0.id.uuidString == id }), tab.spaceID != space.id else { return false }
        move(tab, toSpace: space.id)
        return true
    }

    /// Arc's spaces become Cam spaces with the same names; their pinned tabs and folders come along,
    /// asleep. Importing again adds only what isn't there yet. Returns (spaces touched, tabs added).
    func importArc(_ layout: ArcLayout) -> (Int, Int) {
        var touched = 0, added = 0
        for arc in layout.spaces.prefix(20) where !arc.items.isEmpty && added < 400 {
            var before = added
            let space: Space
            let name = String(arc.name.prefix(40))           // the same cut when matching and when making it
            if let existing = spaces.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                space = existing
            } else {
                var s = Space(name: name, symbol: arc.emoji.flatMap { $0.isEmpty ? nil : String($0.prefix(2)) } ?? "square.stack.3d.up.fill")
                if !s.isEmoji, NSImage(systemSymbolName: s.symbol, accessibilityDescription: nil) == nil { s.symbol = "circle.fill" }
                spaces.append(s)
                space = s
                before -= 1          // a new space counts even if every tab was already somewhere
            }
            var have = Set(tabs(in: space.id).filter(\.pinned).compactMap { ($0.pinnedURL ?? $0.url)?.absoluteString })
            func add(_ l: ArcLayout.Link, folder: UUID?) {
                guard added < 400, !have.contains(l.url), let u = URL(string: l.url) else { return }
                have.insert(l.url)
                let t = Tab(configuration: configuration(forSpace: space.id), restoring: u,
                            title: l.title.isEmpty ? (u.host ?? l.url) : l.title, space: space.id, isolated: space.isolated)
                t.pinned = true
                t.pinnedURL = u
                t.pinnedTitle = t.title
                t.folderID = folder
                wire(t)
                tabs.append(t)
                if !t.noExtensions { ExtensionManager.shared.tabOpened(t) }
                added += 1
            }
            for item in arc.items {
                switch item {
                case .tab(let l): add(l, folder: nil)
                case .folder(let f):
                    let name = String(f.name.prefix(40))
                    var folder = folders(in: space.id).first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
                    if folder == nil {
                        var nf = TabFolder(spaceID: space.id, name: name)
                        nf.collapsed = true
                        folders.append(nf)
                        folder = nf
                    }
                    f.tabs.forEach { add($0, folder: folder?.id) }
                }
            }
            if added > before { touched += 1 }
        }
        return (touched, added)
    }

    static func askName(title: String, value: String, button: String) -> String? {
        let a = NSAlert()
        a.messageText = title
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = value
        a.accessoryView = field
        a.addButton(withTitle: button)
        a.addButton(withTitle: L("Cancel"))
        a.window.initialFirstResponder = field
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }
}

// MARK: - Views

struct SpaceIcon: View {
    let space: Space
    var size: CGFloat = 12

    var body: some View {
        if space.isEmoji {
            Text(space.symbol).font(.system(size: size))
        } else {
            Image(systemName: NSImage(systemSymbolName: space.symbol, accessibilityDescription: nil) == nil ? "circle.fill" : space.symbol)
                .font(.system(size: size, weight: .semibold))
        }
    }
}

/// The current space's name above its tabs (only when there is more than one space).
struct SpaceHeader: View {
    let model: BrowserModel
    let space: Space
    let canDelete: Bool

    var body: some View {
        Group {
            HStack(spacing: 6) {
                SpaceHeaderLabel(space: space)
                Spacer(minLength: 0)
                Menu {
                    Button("New Folder…") { model.askForFolder() }
                    Button("Tidy Tabs") { Task { await model.tidyTabs() } }
                    Divider()
                    Button("Edit Space…") { model.editSpace() }
                    Button("New Space…") { model.newSpace() }
                    if canDelete {
                        Divider()
                        Button("Delete Space…", role: .destructive) { model.askToDelete(space) }
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 11, weight: .bold)).frame(width: 22, height: 18)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Space options")
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10).padding(.vertical, 3)
            .contentShape(Rectangle())
            .contextMenu { SpaceMenuItems(model: model, space: space) }
        }
    }
}

struct SpaceMenuItems: View {
    let model: BrowserModel
    let space: Space

    var body: some View {
        Button("Edit Space…") { model.editSpace(space) }
        Button("New Space…") { model.newSpace() }
        if model.spaces.count > 1 {
            Divider()
            Button("Delete Space…", role: .destructive) { model.askToDelete(space) }
        }
    }
}

/// The current space's icon and name.
struct SpaceHeaderLabel: View {
    let space: Space

    var body: some View {
        HStack(spacing: 6) {
            // Neutral ink: the glass around it already carries the space's colour.
            SpaceIcon(space: space, size: 11)
            Text(space.name).font(.system(size: 11, weight: .semibold)).lineLimit(1)
            if space.isolated {
                Image(systemName: "person.crop.circle.badge.checkmark").font(.system(size: 9))
                    .help("This space has its own logins")
            }
        }
    }
}

/// One space in the dock.
struct SpaceDockIcon: View {
    let space: Space
    let current: Bool

    var body: some View {
        SpaceIcon(space: space, size: 12)
            .foregroundStyle(current ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            .frame(width: 28, height: 24)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.primary.opacity(current ? 0.14 : 0)))
            .contentShape(Rectangle())
    }
}

/// The spaces along the bottom of the sidebar: click to switch, drop a tab on one to move it there.
struct SpaceDock: View {
    let model: BrowserModel
    let spaces: [Space]
    let current: UUID

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(spaces.enumerated()), id: \.element.id) { i, space in
                let current = space.id == current
                Button { model.switchSpace(to: space.id) } label: {
                    SpaceDockIcon(space: space, current: current)
                }
                .buttonStyle(.pressable)
                .help(i < 9 ? "\(space.name) (⌃\(i + 1))" : space.name)
                .accessibilityLabel(space.name)
                .contextMenu { SpaceMenuItems(model: model, space: space) }
                .dropDestination(for: String.self) { ids, _ in model.drop(ids.first, onSpace: space) }
            }
            Button { model.newSpace() } label: {
                Image(systemName: "plus").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.pressable).help("New space")
            Spacer(minLength: 0)
        }
        .frame(height: 26)
    }
}

/// Horizontal layout: the current space as a menu at the start of the tab strip.
struct SpaceMenuButton: View {
    let model: BrowserModel
    let spaces: [Space]
    let space: Space

    var body: some View {
        Group {
            Menu {
                ForEach(Array(spaces.enumerated()), id: \.element.id) { i, s in
                    Button { model.switchSpace(to: s.id) } label: {
                        Label { Text(i < 9 ? "\(s.name)   ⌃\(i + 1)" : s.name) } icon: { if !s.isEmoji { Image(systemName: s.symbol) } }
                    }
                    .disabled(s.id == space.id)
                }
                Divider()
                Button("New Folder…") { model.askForFolder() }
                Button("Tidy Tabs") { Task { await model.tidyTabs() } }
                Divider()
                SpaceMenuItems(model: model, space: space)
            } label: {
                HStack(spacing: 5) {
                    SpaceIcon(space: space, size: 11)
                    Text(space.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 10).frame(height: 28)
                .background(Capsule().fill(.primary.opacity(0.08)))
                .contentShape(Capsule())
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Spaces")
        }
    }
}

/// A folder of pinned tabs in the sidebar.
struct FolderRow: View {
    let model: BrowserModel
    let folder: TabFolder
    let count: Int

    var body: some View {
        Button { model.toggle(folder) } label: {
            FolderLabel(folder: folder, count: count)
        }
        .buttonStyle(.pressable)
        .contextMenu {
            Button("Rename…") { model.askToRename(folder) }
            Button("Delete Folder") { model.remove(folder) }
        }
        .dropDestination(for: String.self) { ids, _ in model.drop(ids.first, on: folder) }
        .help("Drop a tab here to put it in this folder")
    }
}

/// A folder's row: icon, name, how many tabs when closed, the arrow.
struct FolderLabel: View {
    let folder: TabFolder
    let count: Int

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: folder.collapsed ? "folder.fill" : "folder").font(.system(size: 11))
                .frame(width: 18)
            Text(folder.name).font(.system(size: 13)).lineLimit(1)
            Spacer(minLength: 4)
            if folder.collapsed {
                Text("\(count)").font(.system(size: 10, weight: .semibold, design: .rounded)).monospacedDigit()
            }
            Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold))
                .rotationEffect(.degrees(folder.collapsed ? 0 : 90))
        }
        .foregroundStyle(.secondary)
        .padding(.leading, 10).padding(.trailing, 10)
        .frame(height: 30)
        .contentShape(Rectangle())
    }
}

/// Horizontal layout: a folder is a menu of its tabs.
struct HFolderPill: View {
    let model: BrowserModel
    let folder: TabFolder

    var body: some View {
        let inside = model.tabs.filter { $0.folderID == folder.id && $0.pinned }
        let current = inside.contains { $0.id == model.selectedID }
        Menu {
            ForEach(inside) { t in
                Button(t.title) { Motion.run(Motion.snappy) { model.selectedID = t.id } }
            }
            if inside.isEmpty { Text("Empty") }
            Divider()
            Button("Rename…") { model.askToRename(folder) }
            Button("Delete Folder") { model.remove(folder) }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "folder").font(.system(size: 10))
                Text(folder.name).font(.system(size: 12, weight: current ? .semibold : .regular)).lineLimit(1)
                    .frame(maxWidth: 110, alignment: .leading).fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 10).frame(height: 28)
            .background(Capsule().fill(.white.opacity(current ? 0.22 : 0.06)))
            .contentShape(Capsule())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .dropDestination(for: String.self) { ids, _ in model.drop(ids.first, on: folder) }
    }
}

/// Name, icon, glass and logins of a space.
struct SpaceEditorView: View {
    let model: BrowserModel
    @Bindable var draft: SpaceDraft
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(draft.id == nil ? "New Space" : "Edit Space").font(.system(size: 15, weight: .semibold))
            HStack(spacing: 10) {
                SpaceIcon(space: preview, size: 18)
                    .foregroundStyle(preview.color.map { AnyShapeStyle(Color(nsColor: $0)) } ?? AnyShapeStyle(.primary))
                    .frame(width: 36, height: 36)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(0.08)))
                TextField("Name (Work, Home, a project…)", text: $draft.name)
                    .textFieldStyle(.roundedBorder)
                    .focused($nameFocused)
                    .onSubmit { model.commit(draft) }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Icon").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 4), count: 12), spacing: 4) {
                    ForEach(Space.symbols, id: \.self) { s in
                        Button { draft.symbol = s } label: {
                            Image(systemName: s).font(.system(size: 12, weight: .semibold))
                                .frame(width: 30, height: 28)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(.primary.opacity(draft.symbol == s ? 0.18 : 0.05)))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                HStack {
                    Text("or an emoji").font(.system(size: 11)).foregroundStyle(.secondary)
                    TextField("", text: Binding(get: { preview.isEmoji ? draft.symbol : "" },
                                                set: { v in if let c = v.last { draft.symbol = String(c) } }))
                        .textFieldStyle(.roundedBorder).frame(width: 44)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Glass colour").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Button { draft.colorHex = nil } label: {
                        Image(systemName: "circle.lefthalf.filled").font(.system(size: 13))
                            .frame(width: 24, height: 24)
                            .overlay(Circle().strokeBorder(.primary.opacity(draft.colorHex == nil ? 0.9 : 0), lineWidth: 2))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain).help("Follow the page's colour")
                    ForEach(Space.colors, id: \.self) { hex in
                        Button { draft.colorHex = hex } label: {
                            Circle().fill(Color(nsColor: NSColor(hex: hex) ?? .gray))
                                .frame(width: 22, height: 22)
                                .overlay(Circle().strokeBorder(.primary.opacity(draft.colorHex == hex ? 0.9 : 0), lineWidth: 2).padding(-2))
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(hex)
                    }
                    ColorPicker("", selection: Binding(
                        get: { Color(nsColor: draft.colorHex.flatMap(NSColor.init(hex:)) ?? .systemOrange) },
                        set: { draft.colorHex = NSColor($0).hex }), supportsOpacity: false)
                        .labelsHidden().help("Another colour")
                }
                Text(draft.colorHex == nil ? "The glass takes each page's colour, as usual."
                                           : "In this space the glass keeps this colour, whatever the page.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Its own clarity", isOn: $draft.ownOpacity).font(.system(size: 12))
                if draft.ownOpacity {
                    HStack(spacing: 8) {
                        Image(systemName: "circle.dotted").foregroundStyle(.secondary)
                        Slider(value: $draft.opacity, in: 0...1)
                        Image(systemName: "circle.fill").foregroundStyle(.secondary)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Its own logins", isOn: $draft.isolated).font(.system(size: 12))
                Text("Sites in this space don't see the cookies of your other spaces, so you can stay signed in to a second account. Extensions don't run here."
                     + (draft.id != nil ? " Changing this reloads the space's tabs; turning it off removes the logins made here." : ""))
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if let id = draft.id, model.spaces.count > 1, let s = model.spaces.first(where: { $0.id == id }) {
                    Button("Delete Space…", role: .destructive) { model.spaceEditor = nil; model.askToDelete(s) }
                }
                Spacer()
                Button("Cancel") { model.spaceEditor = nil }.keyboardShortcut(.cancelAction)
                Button(draft.id == nil ? "Create" : "Done") { model.commit(draft) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 440)
        .onAppear { nameFocused = true }
    }

    private var preview: Space {
        var s = Space(name: draft.name, symbol: draft.symbol)
        s.colorHex = draft.colorHex
        return s
    }
}
