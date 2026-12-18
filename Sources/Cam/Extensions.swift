import AppKit
import SwiftUI
import WebKit

// Browser extensions through WebKit's Web Extension engine (the one Safari uses).
// Chrome extensions are Web Extensions too, so most of them run here unchanged.
//
// Sources:
//   • Chrome-family browsers on this Mac (Chrome, Helium, Arc, Brave, Edge…): their installed
//     extensions are already unpacked under <profile>/Extensions/<id>/<version>/ — Cam copies them.
//   • Safari web extensions that ship inside Mac apps (found with `pluginkit`) — used in place.
//   • Any unpacked extension folder.
// Every extension shows what it can access and needs the user's OK before it runs. Extensions
// never get access to private tabs, Cam's password vault or the agent control port.

struct InstalledExtension: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case folder, appex }
    var id: String               // stable: becomes the context's uniqueIdentifier (storage survives relaunch)
    var kind: Kind
    var path: String             // copied folder (kind .folder) or app-extension bundle (kind .appex)
    var name: String
    var enabled: Bool = true
    var approved: Bool = false   // the user agreed to the requested permissions
    var source: String = ""      // "Chrome", "Safari", "Folder"…
}

/// A candidate found on disk, before it's installed.
struct ExtensionCandidate: Identifiable, Hashable {
    var id: String { path }
    let name: String
    let version: String
    let path: String
    let kind: InstalledExtension.Kind
    let source: String
}

@MainActor @Observable
final class ExtensionManager: NSObject {
    static let shared = ExtensionManager()

    /// Fixed so extension storage (chrome.storage, cookies…) persists across launches.
    private static let controllerID = UUID(uuidString: "5C0A6F3E-2B7D-4E61-9A1C-CA4B0B5E7D21")!
    let controller = WKWebExtensionController(configuration: .init(identifier: controllerID))

    private(set) var items: [InstalledExtension] = []
    /// Loaded contexts by InstalledExtension.id.
    @ObservationIgnored private(set) var contexts: [String: WKWebExtensionContext] = [:]
    /// Bumped when an action's icon/badge changes, so the toolbar redraws.
    var actionRevision = 0
    var lastError: String?

    @ObservationIgnored weak var model: BrowserModel?
    @ObservationIgnored private var tabAdapters: [UUID: ExtTab] = [:]
    @ObservationIgnored lazy var window = ExtWindow(manager: self)
    /// Where each toolbar button sits (window coordinates), for anchoring popups.
    @ObservationIgnored var buttonFrames: [String: CGRect] = [:]

    static let dir = AppIdentity.supportDir.appendingPathComponent("Extensions", isDirectory: true)
    private static let listFile = AppIdentity.supportDir.appendingPathComponent("extensions.json")

    private override init() {
        super.init()
        controller.delegate = self
        if let data = try? Data(contentsOf: Self.listFile),
           let list = try? JSONDecoder().decode([InstalledExtension].self, from: data) {
            items = list
        }
    }

    private func save() {
        try? FileManager.default.createDirectory(at: AppIdentity.supportDir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(items) { try? data.write(to: Self.listFile, options: .atomic) }
    }

    // MARK: start-up

    /// Called once the model and its first tabs exist.
    func start(model: BrowserModel) {
        self.model = model
        controller.didOpenWindow(window)
        for t in model.tabs where !t.noExtensions { controller.didOpenTab(adapter(for: t)) }
        if let s = model.selected, !s.noExtensions { controller.didActivateTab(adapter(for: s)) }
        controller.didFocusWindow(window)
        for item in items where item.enabled && item.approved { Task { await load(item) } }
    }

    // MARK: loading

    private func makeExtension(_ item: InstalledExtension) async throws -> WKWebExtension {
        switch item.kind {
        case .folder:
            return try await WKWebExtension(resourceBaseURL: URL(fileURLWithPath: item.path, isDirectory: true))
        case .appex:
            guard let bundle = Bundle(path: item.path) else { throw CocoaError(.fileNoSuchFile) }
            return try await WKWebExtension(appExtensionBundle: bundle)
        }
    }

    private func load(_ item: InstalledExtension) async {
        guard contexts[item.id] == nil else { return }
        do {
            let ext = try await makeExtension(item)
            let ctx = WKWebExtensionContext(for: ext)
            ctx.uniqueIdentifier = item.id
            ctx.isInspectable = false
            ctx.hasAccessToPrivateData = false
            // The user approved the requested permissions and sites when adding it.
            for p in ext.requestedPermissions { ctx.setPermissionStatus(.grantedExplicitly, for: p) }
            for m in ext.requestedPermissionMatchPatterns { ctx.setPermissionStatus(.grantedExplicitly, for: m) }
            try controller.load(ctx)
            contexts[item.id] = ctx
            if let i = items.firstIndex(where: { $0.id == item.id }), let n = ext.displayName, !n.isEmpty, items[i].name != n {
                items[i].name = n
                save()
            }
            actionRevision += 1
        } catch {
            lastError = L("Couldn't load \(item.name): \(error.localizedDescription)")
        }
    }

    private func unload(_ id: String) {
        guard let ctx = contexts.removeValue(forKey: id) else { return }
        try? controller.unload(ctx)
        actionRevision += 1
    }

    // MARK: install / remove

    /// Shows what the extension can do and installs it only if the user agrees.
    func install(_ c: ExtensionCandidate) async -> Bool {
        guard !items.contains(where: { $0.path == c.path || ($0.source == c.source && $0.name == c.name) }) else { return false }
        let id = UUID().uuidString
        var path = c.path
        if c.kind == .folder {
            // Copy, so the original browser can update or remove its copy freely.
            let dest = Self.dir.appendingPathComponent(id, isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: URL(fileURLWithPath: c.path), to: dest)
                path = dest.path
            } catch {
                lastError = L("Couldn't copy \(c.name).")
                return false
            }
        }
        let item = InstalledExtension(id: id, kind: c.kind, path: path, name: c.name, source: c.source)
        guard let ext = try? await makeExtension(item) else {
            if c.kind == .folder { try? FileManager.default.removeItem(atPath: path) }
            lastError = L("\(c.name) isn't a supported extension.")
            return false
        }
        guard confirmInstall(ext, name: c.name) else {
            if c.kind == .folder { try? FileManager.default.removeItem(atPath: path) }
            return false
        }
        var approved = item
        approved.approved = true
        approved.name = ext.displayName ?? c.name
        items.append(approved)
        save()
        await load(approved)
        return true
    }

    private func confirmInstall(_ ext: WKWebExtension, name: String) -> Bool {
        let a = NSAlert()
        a.messageText = L("Add “\(ext.displayName ?? name)” to Cam?")
        var lines: [String] = []
        let patterns = ext.requestedPermissionMatchPatterns
        if patterns.contains(where: { $0.matchesAllHosts || $0.matchesAllURLs }) {
            lines.append(L("Read and change everything on all websites you visit"))
        } else if !patterns.isEmpty {
            let hosts = patterns.compactMap(\.host).filter { !$0.isEmpty }.prefix(4).joined(separator: ", ")
            lines.append(L("Read and change data on: \(hosts)") + (patterns.count > 4 ? "…" : ""))
        }
        let perms = ext.requestedPermissions.map(\.rawValue).sorted()
        if !perms.isEmpty { lines.append(L("Use: \(perms.joined(separator: ", "))")) }
        a.informativeText = (lines.isEmpty ? L("It doesn't ask for special access.") : "• " + lines.joined(separator: "\n• "))
            + "\n\n" + L("It won't run in private tabs. On the sites it can access it can read the page, including a password Cam fills in. Only add extensions you trust.")
        a.addButton(withTitle: L("Add Extension"))
        a.addButton(withTitle: L("Cancel"))
        return a.runModal() == .alertFirstButtonReturn
    }

    /// Enabled extensions that may run on this page: they could read what the vault fills in there.
    func namesWithAccess(to url: URL?) -> [String] {
        guard let url else { return [] }
        return items.filter { $0.enabled && contexts[$0.id]?.hasAccess(to: url) == true }.map(\.name).sorted()
    }

    func setEnabled(_ item: InstalledExtension, _ on: Bool) {
        guard let i = items.firstIndex(of: item) else { return }
        items[i].enabled = on
        save()
        if on { Task { await load(items[i]) } } else { unload(item.id) }
    }

    func remove(_ item: InstalledExtension) {
        unload(item.id)
        let own = Self.dir.standardizedFileURL.path + "/", path = URL(fileURLWithPath: item.path).standardizedFileURL.path
        if item.kind == .folder, path.hasPrefix(own) { try? FileManager.default.removeItem(atPath: path) }
        items.removeAll { $0.id == item.id }
        save()
    }

    func openOptions(_ item: InstalledExtension) {
        guard let ctx = contexts[item.id], let url = ctx.optionsPageURL, let model else { return }
        model.newTab(url: url, configuration: ctx.webViewConfiguration)
    }

    /// Pages an extension may open: the web and its own pages, never file: or other apps' links.
    static func mayOpen(_ url: URL, _ ctx: WKWebExtensionContext) -> Bool {
        let scheme = url.scheme?.lowercased()
        return ["http", "https", "about"].contains(scheme) || scheme == ctx.baseURL.scheme?.lowercased()
    }

    // MARK: toolbar actions

    /// Enabled extensions that have a toolbar button, in install order.
    var actionItems: [(InstalledExtension, WKWebExtensionContext)] {
        _ = actionRevision
        return items.compactMap { item in contexts[item.id].map { (item, $0) } }
    }

    func action(for ctx: WKWebExtensionContext) -> WKWebExtension.Action? {
        ctx.action(for: model?.selected.flatMap { $0.noExtensions ? nil : adapter(for: $0) })
    }

    func perform(_ ctx: WKWebExtensionContext) {
        if model?.selected?.isPrivate == true { model?.showToast(L("Extensions are off in private tabs.")); return }
        if model?.selected?.isolated == true { model?.showToast(L("Extensions are off in spaces with their own logins.")); return }
        ctx.performAction(for: model?.selected.map { adapter(for: $0) })
    }

    // MARK: tabs → WebKit

    func adapter(for tab: Tab) -> ExtTab {
        if let a = tabAdapters[tab.id] { return a }
        let a = ExtTab(tab: tab, manager: self)
        tabAdapters[tab.id] = a
        return a
    }

    func tabOpened(_ tab: Tab) {
        guard model != nil, !tab.noExtensions else { return }   // before start(), start() announces existing tabs
        controller.didOpenTab(adapter(for: tab))
    }

    func tabClosed(_ tab: Tab) {
        guard let a = tabAdapters.removeValue(forKey: tab.id) else { return }
        controller.didCloseTab(a, windowIsClosing: false)
    }

    func tabActivated(_ tab: Tab, previous: Tab?) {
        guard model != nil, !tab.noExtensions else { return }
        controller.didActivateTab(adapter(for: tab), previousActiveTab: previous.flatMap { $0.noExtensions ? nil : adapter(for: $0) })
        actionRevision += 1
    }

    func tabChanged(_ tab: Tab, _ props: WKWebExtension.TabChangedProperties) {
        guard let a = tabAdapters[tab.id] else { return }
        controller.didChangeTabProperties(props, for: a)
    }

    func userGesture(in tab: Tab) {
        guard !tab.noExtensions else { return }
        for ctx in contexts.values { ctx.userGesturePerformed(in: adapter(for: tab)) }
    }

    // MARK: finding extensions on disk

    /// Installed extensions of every Chrome-family browser on this Mac.
    nonisolated static func chromeFamilyCandidates() -> [ExtensionCandidate] {
        let fm = FileManager.default
        var out: [ExtensionCandidate] = []
        for b in SourceBrowser.allCases where b.isChromium {
            guard let profile = b.chromiumProfile else { continue }
            let extDir = profile.appendingPathComponent("Extensions")
            for id in (try? fm.contentsOfDirectory(atPath: extDir.path)) ?? [] where !id.hasPrefix(".") && id.count == 32 {
                let versions = ((try? fm.contentsOfDirectory(atPath: extDir.appendingPathComponent(id).path)) ?? [])
                    .filter { !$0.hasPrefix(".") }.sorted { $0.compare($1, options: .numeric) == .orderedAscending }
                guard let v = versions.last else { continue }
                let dir = extDir.appendingPathComponent(id).appendingPathComponent(v)
                guard let data = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")),
                      let manifest = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
                // Skip themes and hosted apps; keep real extensions.
                if manifest["theme"] != nil || manifest["app"] != nil { continue }
                out.append(ExtensionCandidate(name: localizedName(manifest, dir: dir), version: manifest["version"] as? String ?? v,
                                              path: dir.path, kind: .folder, source: b.name))
            }
        }
        return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// "__MSG_appName__" → the English (or default-locale) message.
    nonisolated static func localizedName(_ manifest: [String: Any], dir: URL) -> String {
        let raw = manifest["name"] as? String ?? dir.deletingLastPathComponent().lastPathComponent
        guard raw.hasPrefix("__MSG_"), raw.hasSuffix("__") else { return raw }
        let key = String(raw.dropFirst(6).dropLast(2))
        let locales = ["en", "en_US", "en_GB", manifest["default_locale"] as? String].compactMap { $0 }
        for loc in locales {
            let f = dir.appendingPathComponent("_locales/\(loc)/messages.json")
            if let d = try? Data(contentsOf: f), let m = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
               let entry = (m.first { $0.key.lowercased() == key.lowercased() })?.value as? [String: Any],
               let msg = entry["message"] as? String { return msg }
        }
        return key
    }

    /// Safari web extensions inside installed Mac apps (1Password, Bitwarden, AdGuard…).
    nonisolated static func safariCandidates() -> [ExtensionCandidate] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
        p.arguments = ["-m", "-A", "-D", "-v", "-p", "com.apple.Safari.web-extension"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        var out: [ExtensionCandidate] = []
        for line in text.split(separator: "\n") {
            guard let r = line.range(of: "/", options: []), line.contains(".appex") else { continue }
            let path = String(line[r.lowerBound...]).trimmingCharacters(in: .whitespaces)
            guard path.hasSuffix(".appex"), let b = Bundle(path: path) else { continue }
            let name = (b.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (b.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            let version = b.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
            out.append(ExtensionCandidate(name: name, version: version, path: path, kind: .appex, source: "Safari"))
        }
        return Array(Set(out)).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// An unpacked extension folder the user picks.
    func chooseFolder() async {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.message = L("Choose an unpacked extension folder (the one with manifest.json)")
        guard p.runModal() == .OK, let url = p.url else { return }
        guard FileManager.default.fileExists(atPath: url.appendingPathComponent("manifest.json").path) else {
            lastError = L("That folder has no manifest.json.")
            return
        }
        let manifest = (try? JSONSerialization.jsonObject(with: Data(contentsOf: url.appendingPathComponent("manifest.json")))) as? [String: Any] ?? [:]
        _ = await install(ExtensionCandidate(name: Self.localizedName(manifest, dir: url), version: manifest["version"] as? String ?? "",
                                             path: url.path, kind: .folder, source: L("Folder")))
    }
}

// MARK: - WebKit delegate

extension ExtensionManager: WKWebExtensionControllerDelegate {
    func webExtensionController(_ controller: WKWebExtensionController, openWindowsFor extensionContext: WKWebExtensionContext) -> [any WKWebExtensionWindow] {
        [window]
    }

    func webExtensionController(_ controller: WKWebExtensionController, focusedWindowFor extensionContext: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        window
    }

    func webExtensionController(_ controller: WKWebExtensionController, openNewTabUsing configuration: WKWebExtension.TabConfiguration,
                                for extensionContext: WKWebExtensionContext, completionHandler: @escaping ((any WKWebExtensionTab)?, (any Error)?) -> Void) {
        guard let model, configuration.url.map({ Self.mayOpen($0, extensionContext) }) ?? true else {
            completionHandler(nil, CocoaError(.fileReadNoPermission)); return
        }
        // Extension pages (webkit-extension://) must load in the extension's own configuration.
        let isExtensionPage = configuration.url?.scheme == extensionContext.baseURL.scheme
        let tab = model.newTab(url: configuration.url, configuration: isExtensionPage ? extensionContext.webViewConfiguration : nil,
                               select: configuration.shouldBeActive)
        completionHandler(adapter(for: tab), nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, openNewWindowUsing configuration: WKWebExtension.WindowConfiguration,
                                for extensionContext: WKWebExtensionContext, completionHandler: @escaping ((any WKWebExtensionWindow)?, (any Error)?) -> Void) {
        // Cam has one window: open the requested pages as tabs instead.
        for url in configuration.tabURLs where Self.mayOpen(url, extensionContext) { model?.newTab(url: url) }
        completionHandler(window, nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, openOptionsPageFor extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping ((any Error)?) -> Void) {
        if let url = extensionContext.optionsPageURL { model?.newTab(url: url, configuration: extensionContext.webViewConfiguration) }
        completionHandler(nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissions permissions: Set<WKWebExtension.Permission>,
                                in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping (Set<WKWebExtension.Permission>, Date?) -> Void) {
        let list = permissions.map(\.rawValue).sorted().joined(separator: ", ")
        completionHandler(ask(extensionContext, L("It asks for more access: \(list)")) ? permissions : [], nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissionToAccess urls: Set<URL>,
                                in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping (Set<URL>, Date?) -> Void) {
        let hosts = urls.compactMap(\.host).prefix(4).joined(separator: ", ")
        completionHandler(ask(extensionContext, L("It wants to read and change data on \(hosts).")) ? urls : [], nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissionMatchPatterns matchPatterns: Set<WKWebExtension.MatchPattern>,
                                in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping (Set<WKWebExtension.MatchPattern>, Date?) -> Void) {
        let all = matchPatterns.contains { $0.matchesAllHosts || $0.matchesAllURLs }
        let text = all ? L("It wants to read and change data on all websites.")
                       : L("It wants to read and change data on \(matchPatterns.compactMap(\.host).prefix(4).joined(separator: ", ")).")
        completionHandler(ask(extensionContext, text) ? matchPatterns : [], nil)
    }

    private func ask(_ ctx: WKWebExtensionContext, _ text: String) -> Bool {
        let a = NSAlert()
        a.messageText = L("“\(ctx.webExtension.displayName ?? L("An extension"))” wants more access")
        a.informativeText = text
        a.addButton(withTitle: L("Allow"))
        a.addButton(withTitle: L("Don't Allow"))
        return a.runModal() == .alertFirstButtonReturn
    }

    func webExtensionController(_ controller: WKWebExtensionController, didUpdate action: WKWebExtension.Action,
                                forExtensionContext context: WKWebExtensionContext) {
        actionRevision += 1
    }

    func webExtensionController(_ controller: WKWebExtensionController, presentActionPopup action: WKWebExtension.Action,
                                for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        guard let popover = action.popupPopover,
              let view = NSApp.keyWindow?.contentView ?? NSApp.mainWindow?.contentView else {
            completionHandler(nil); return
        }
        let id = contexts.first { $0.value === context }?.key ?? ""
        var rect = buttonFrames[id] ?? CGRect(x: view.bounds.midX, y: 40, width: 1, height: 1)
        if !view.isFlipped { rect.origin.y = view.bounds.height - rect.maxY }
        popover.behavior = .transient
        popover.show(relativeTo: rect, of: view, preferredEdge: .maxY)
        completionHandler(nil)
    }
}

// MARK: - Tab and window adapters

/// What WebKit sees as a tab. Weakly wraps Cam's Tab.
final class ExtTab: NSObject, WKWebExtensionTab {
    weak var tab: Tab?
    weak var manager: ExtensionManager?
    init(tab: Tab, manager: ExtensionManager) { self.tab = tab; self.manager = manager }

    private func onMain<T>(_ f: @MainActor () -> T) -> T { MainActor.assumeIsolated(f) }

    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { onMain { manager?.window } }
    func indexInWindow(for context: WKWebExtensionContext) -> Int {
        onMain { guard let tab, let m = manager?.model else { return 0 }; return m.tabs.firstIndex { $0.id == tab.id } ?? 0 }
    }
    func webView(for context: WKWebExtensionContext) -> WKWebView? {
        onMain { guard let tab, !tab.noExtensions, !tab.isAsleep else { return nil }; return tab.webView }
    }
    func title(for context: WKWebExtensionContext) -> String? { onMain { tab?.noExtensions == true ? nil : tab?.title } }
    func url(for context: WKWebExtensionContext) -> URL? { onMain { tab?.noExtensions == true ? nil : tab?.url } }
    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool { onMain { !(tab?.isLoading ?? false) } }
    func isPlayingAudio(for context: WKWebExtensionContext) -> Bool { onMain { tab?.isPlayingAudio ?? false } }
    func isMuted(for context: WKWebExtensionContext) -> Bool { onMain { tab?.isMuted ?? false } }
    func isSelected(for context: WKWebExtensionContext) -> Bool { onMain { tab != nil && manager?.model?.selected?.id == tab?.id } }
    func zoomFactor(for context: WKWebExtensionContext) -> Double { onMain { Double(tab?.webView.pageZoom ?? 1) } }
    func size(for context: WKWebExtensionContext) -> CGSize { onMain { tab?.webView.bounds.size ?? .zero } }
    func shouldGrantPermissionsOnUserGesture(for context: WKWebExtensionContext) -> Bool { true }

    func loadURL(_ url: URL, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        guard ExtensionManager.mayOpen(url, context) else { completionHandler(CocoaError(.fileReadNoPermission)); return }
        onMain { tab?.load(url) }
        completionHandler(nil)
    }
    func reload(fromOrigin: Bool, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        onMain { if fromOrigin { tab?.webView.reloadFromOrigin() } else { tab?.webView.reload() } }
        completionHandler(nil)
    }
    func goBack(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        onMain { tab?.webView.goBack() }; completionHandler(nil)
    }
    func goForward(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        onMain { tab?.webView.goForward() }; completionHandler(nil)
    }
    func activate(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        onMain { if let tab, let m = manager?.model { m.selectedID = tab.id } }
        completionHandler(nil)
    }
    func close(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        onMain { if let tab, let m = manager?.model { m.close(tab) } }
        completionHandler(nil)
    }
    func setMuted(_ muted: Bool, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        onMain { if let tab, tab.isMuted != muted, let m = manager?.model { m.toggleMute(tab) } }
        completionHandler(nil)
    }
    func takeSnapshot(using configuration: WKSnapshotConfiguration, for context: WKWebExtensionContext,
                      completionHandler: @escaping (NSImage?, (any Error)?) -> Void) {
        onMain {
            guard let w = tab?.webView, tab?.noExtensions == false else { completionHandler(nil, nil); return }
            w.takeSnapshot(with: configuration) { img, err in completionHandler(img, err) }
        }
    }
}

/// Cam's single browser window, as WebKit sees it.
final class ExtWindow: NSObject, WKWebExtensionWindow {
    weak var manager: ExtensionManager?
    init(manager: ExtensionManager) { self.manager = manager }

    private func onMain<T>(_ f: @MainActor () -> T) -> T { MainActor.assumeIsolated(f) }

    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] {
        onMain { guard let m = manager, let model = m.model else { return [] }
            return model.tabs.filter { !$0.noExtensions }.map { m.adapter(for: $0) } }
    }
    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? {
        onMain { guard let m = manager, let s = m.model?.selected, !s.noExtensions else { return nil }; return m.adapter(for: s) }
    }
    func windowType(for context: WKWebExtensionContext) -> WKWebExtension.WindowType { .normal }
    func windowState(for context: WKWebExtensionContext) -> WKWebExtension.WindowState {
        onMain { (NSApp.mainWindow?.styleMask.contains(.fullScreen) ?? false) ? .fullscreen : .normal }
    }
    func isPrivate(for context: WKWebExtensionContext) -> Bool { false }
    func frame(for context: WKWebExtensionContext) -> CGRect { onMain { NSApp.mainWindow?.frame ?? .zero } }
    func screenFrame(for context: WKWebExtensionContext) -> CGRect { onMain { NSApp.mainWindow?.screen?.frame ?? .zero } }
    func focus(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        onMain { NSApp.activate() }; completionHandler(nil)
    }
}

// MARK: - Toolbar buttons

/// One small button per extension with a toolbar action (icon, badge, popup). Right-click for options.
struct ExtensionButtons: View {
    @Bindable var manager = ExtensionManager.shared

    var body: some View {
        let items = manager.actionItems
        if !items.isEmpty {
            HStack(spacing: 4) {
                ForEach(items, id: \.0.id) { item, ctx in
                    ExtensionButton(item: item, ctx: ctx)
                }
            }
        }
    }
}

struct ExtensionButton: View {
    let item: InstalledExtension
    let ctx: WKWebExtensionContext
    @Bindable var manager = ExtensionManager.shared

    var body: some View {
        let _ = manager.actionRevision
        let action = manager.action(for: ctx)
        Button { manager.perform(ctx) } label: {
            Group {
                if let img = action?.icon(for: CGSize(width: 18, height: 18)) ?? ctx.webExtension.icon(for: CGSize(width: 18, height: 18)) {
                    Image(nsImage: img).resizable().scaledToFit()
                } else {
                    Image(systemName: "puzzlepiece.extension")
                }
            }
            .frame(width: 18, height: 18)
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
            .overlay(alignment: .topTrailing) {
                if let badge = action?.badgeText, !badge.isEmpty {
                    Text(badge).font(.system(size: 8, weight: .bold)).foregroundStyle(.white)
                        .padding(.horizontal, 3).padding(.vertical, 1)
                        .background(Capsule().fill(.red)).offset(x: 2, y: -1)
                }
            }
        }
        .buttonStyle(.pressable)
        .opacity(action?.isEnabled == false ? 0.4 : 1)
        .help(action?.label ?? item.name)
        .background(GeometryReader { g in
            Color.clear
                .onAppear { manager.buttonFrames[item.id] = g.frame(in: .global) }
                .onChange(of: g.frame(in: .global)) { _, f in manager.buttonFrames[item.id] = f }
        })
        .contextMenu {
            Text(item.name)
            if ctx.optionsPageURL != nil { Button("Options…") { manager.openOptions(item) } }
            Button("Turn Off") { manager.setEnabled(item, false) }
            Button("Remove…") {
                let a = NSAlert(); a.messageText = L("Remove “\(item.name)” from Cam?")
                a.addButton(withTitle: L("Remove")); a.addButton(withTitle: L("Cancel"))
                if a.runModal() == .alertFirstButtonReturn { manager.remove(item) }
            }
        }
    }
}

// MARK: - Settings → Extensions

@MainActor @Observable
final class ExtensionPickerState {
    static let shared = ExtensionPickerState()
    var candidates: [ExtensionCandidate] = []
    var selected: Set<String> = []
    var title = ""
    var open = false
    var busy = false
}

struct ExtensionSettings: View {
    @Bindable var manager = ExtensionManager.shared
    @Bindable var picker = ExtensionPickerState.shared

    var body: some View {
        Form {
            Section {
                if manager.items.isEmpty {
                    Text("No extensions yet. Bring the ones you use in Chrome, Helium, Arc, Brave or Edge, or Safari extensions that came with your Mac apps.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                ForEach(manager.items) { item in
                    HStack {
                        Image(systemName: item.kind == .appex ? "safari" : "puzzlepiece.extension").foregroundStyle(.secondary).frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.name)
                            Text(item.source).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if manager.contexts[item.id]?.optionsPageURL != nil {
                            Button("Options") { manager.openOptions(item) }.controlSize(.small)
                        }
                        Toggle("", isOn: Binding(get: { item.enabled }, set: { manager.setEnabled(item, $0) }))
                            .labelsHidden().toggleStyle(.switch).controlSize(.small)
                        Button(role: .destructive) { manager.remove(item) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                    }
                }
                if let e = manager.lastError { Text(e).font(.caption).foregroundStyle(.red) }
            } header: { Text("Installed") }

            Section("Add") {
                Button("Import from Chrome, Helium, Arc, Brave or Edge…") {
                    Task { await showPicker(L("Extensions in your other browsers"), ExtensionManager.chromeFamilyCandidates) }
                }
                Button("Add Safari Extensions from Your Apps…") {
                    Task { await showPicker(L("Safari extensions on this Mac"), ExtensionManager.safariCandidates) }
                }
                Button("Load Unpacked Folder…") { Task { await manager.chooseFolder() } }
            }

            Section {
                Text("Cam runs extensions with Apple's WebKit extension engine (the one Safari uses). Most Chrome extensions work. Extensions that talk to a desktop app or use Chrome-only features may not. Ad blockers made only for Safari (content blockers) can't run in other browsers, so they don't appear here; uBlock Origin Lite does. Extensions never run in private tabs.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $picker.open) { ExtensionPicker() }
    }

    private func showPicker(_ title: String, _ find: @escaping @Sendable () -> [ExtensionCandidate]) async {
        picker.busy = true
        let found = await Task.detached { find() }.value
        picker.busy = false
        let installedPaths = Set(manager.items.map(\.path))
        picker.candidates = found.filter { !installedPaths.contains($0.path) }
        picker.selected = []
        picker.title = title
        picker.open = true
    }
}

struct ExtensionPicker: View {
    @Bindable var picker = ExtensionPickerState.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(picker.title).font(.headline)
            if picker.candidates.isEmpty {
                Text("Nothing found.").foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 80)
            } else {
                List(picker.candidates) { c in
                    Toggle(isOn: Binding(get: { picker.selected.contains(c.id) },
                                         set: { if $0 { picker.selected.insert(c.id) } else { picker.selected.remove(c.id) } })) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(c.name)
                            Text("\(c.source) · \(c.version)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(minHeight: 220)
            }
            HStack {
                Text("Cam asks before adding each one, and shows what it can access.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { picker.open = false }
                Button("Add") {
                    let chosen = picker.candidates.filter { picker.selected.contains($0.id) }
                    picker.open = false
                    Task { for c in chosen { _ = await ExtensionManager.shared.install(c) } }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(picker.selected.isEmpty)
            }
        }
        .padding(18)
        .frame(width: 460)
    }
}
