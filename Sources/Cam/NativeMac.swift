import AppKit
import SwiftUI
import UserNotifications
import WebKit

// Small native-Mac touches: Dock menu, unread badges, and a richer right-click menu.
// All event-driven (no timers), so they cost no CPU while idle.

extension BrowserModel {
    /// The one model, for AppKit callbacks that have no SwiftUI context (Dock menu, web view menus).
    nonisolated(unsafe) static weak var current: BrowserModel?

    /// Sum of all tabs' unread counts → red badge on the Dock icon.
    func updateDockBadge() {
        let total = tabs.compactMap(\.unreadCount).reduce(0, +)
        NSApp?.dockTile.badgeLabel = total > 0 ? (total > 99 ? "99+" : "\(total)") : nil
        // macOS only shows Dock badges for apps allowed to badge (Notifications settings).
        // Ask once, the first time there's something to show; the user decides in macOS's prompt.
        if total > 0, !UserDefaults.standard.bool(forKey: "askedBadgePermission") {
            UserDefaults.standard.set(true, forKey: "askedBadgePermission")
            UNUserNotificationCenter.current().requestAuthorization(options: [.badge]) { _, _ in }
        }
    }
}

extension Tab {
    /// "(3) WhatsApp", "Inbox (12) - Gmail", "Gelen Kutusu (2)" → 3 / 12 / 2. Titles like
    /// "Movie (2024)" don't count: the number must lead the title or follow an inbox word.
    var unreadCount: Int? {
        let t = title.trimmingCharacters(in: .whitespaces)
        for pattern in [#"^\((\d{1,4})\)"#, #"(?i)(?:inbox|gelen kutusu)\s*\((\d{1,5})\)"#] {
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
                  let r = Range(m.range(at: 1), in: t), let n = Int(t[r]), n > 0 else { continue }
            return n
        }
        return nil
    }
}

// MARK: - Dock menu (right-click Cam in the Dock)

extension AppDelegate {
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        MainActor.assumeIsolated {
            let menu = NSMenu()
            guard let model = BrowserModel.current else { return menu }
            for tab in model.orderedTabs(in: model.spaceID).prefix(20) {
                let title = tab.title.count > 60 ? String(tab.title.prefix(57)) + "…" : tab.title
                let item = NSMenuItem(title: title, action: #selector(dockSelectTab(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = tab.id
                item.state = tab.id == model.selectedID ? .on : .off
                menu.addItem(item)
            }
            menu.addItem(.separator())
            let new = NSMenuItem(title: L("New Tab"), action: #selector(dockNewTab(_:)), keyEquivalent: "")
            new.target = self
            menu.addItem(new)
            return menu
        }
    }

    @objc func dockSelectTab(_ sender: NSMenuItem) {
        MainActor.assumeIsolated {
            guard let id = sender.representedObject as? UUID else { return }
            BrowserModel.current?.selectedID = id
            NSApp.activate()
        }
    }

    @objc func dockNewTab(_ sender: NSMenuItem) {
        MainActor.assumeIsolated {
            BrowserModel.current?.newTab()
            BrowserModel.current?.focusAddressRequest += 1
            NSApp.activate()
        }
    }
}

// MARK: - Middle click on a tab closes it

/// SwiftUI has no middle-click gesture: each tab puts a plain, invisible view behind itself (so AppKit knows
/// where it is, also while its list scrolls), and one monitor looks which of them was clicked.
@MainActor
enum MiddleClick {
    private static var monitor: Any?
    static let areas = NSHashTable<AreaView>.weakObjects()

    final class AreaView: NSView {
        weak var tab: Tab?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }      // clicks go to the tab itself
    }

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .otherMouseDown) { e in
            guard e.buttonNumber == 2, let model = BrowserModel.current, let window = e.window,
                  window === WindowConfigurator.lights.window, window.attachedSheet == nil,
                  !model.bar.open,          // the command bar lies over the tabs
                  let tab = areas.allObjects.first(where: {
                      // Its own bounds, cut to what the list shows: views don't clip, so visibleRect alone is the whole strip.
                      $0.window === window && $0.bounds.intersection($0.visibleRect).contains($0.convert(e.locationInWindow, from: nil))
                  })?.tab, model.tabs.contains(where: { $0.id == tab.id }) else { return e }
            model.close(tab)
            return nil
        }
    }
}

struct MiddleClickArea: NSViewRepresentable {
    let tab: Tab

    func makeNSView(context: Context) -> MiddleClick.AreaView {
        let v = MiddleClick.AreaView()
        v.tab = tab
        MiddleClick.areas.add(v)
        return v
    }

    func updateNSView(_ v: MiddleClick.AreaView, context: Context) { v.tab = tab }
}

// MARK: - Right-click menu

/// WKWebView with Cam's own context-menu items.
final class CamWebView: WKWebView {
    private var menuSelection = ""
    private var menuPoint = CGPoint.zero
    private var menuPrefer = "text"

    /// A click in the other half of a split makes that half the current tab.
    override func mouseDown(with event: NSEvent) {
        MainActor.assumeIsolated { BrowserModel.current?.paneClicked(self) }
        super.mouseDown(with: event)
    }

    /// ⇧⌘⌫ is Clear Browsing Data even while a field on the page has the cursor; WebKit would keep it for editing.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 51, event.modifierFlags.intersection([.command, .shift, .option, .control]) == [.command, .shift],
           NSApp.mainMenu?.performKeyEquivalent(with: event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        MainActor.assumeIsolated { BrowserModel.current?.paneClicked(self) }
        super.willOpenMenu(menu, with: event)
        for item in menu.items {
            switch item.identifier?.rawValue {
            case "WKMenuItemIdentifierOpenLinkInNewWindow":
                item.title = L("Open Link in New Tab")      // Cam opens these as tabs
            case "WKMenuItemIdentifierSearchWeb":
                // WebKit's item would open the *default* browser; search in Cam instead.
                item.title = L("Search with \(SearchEngine.current.title)")     // WebKit's title always says Google
                item.target = self
                item.action = #selector(searchSelection(_:))
            default: break
            }
        }
        let ids = Set(menu.items.compactMap { $0.identifier?.rawValue })
        let hasSelection = ids.contains("WKMenuItemIdentifierCopy")

        // Where the right-click happened, in page CSS pixels (for "Add to Magnet").
        var p = convert(event.locationInWindow, from: nil)
        if !isFlipped { p.y = bounds.height - p.y }
        let scale = pageZoom * magnification
        menuPoint = CGPoint(x: p.x / scale, y: p.y / scale)
        menuPrefer = ids.contains("WKMenuItemIdentifierCopyImage") ? "image"
            : (ids.contains("WKMenuItemIdentifierCopyLink") && !hasSelection ? "link" : "text")

        if ids.contains("WKMenuItemIdentifierCopyLink") {
            // After "Open Link in New Tab": glance at it, or put it beside this page.
            let at = (menu.items.firstIndex { $0.identifier?.rawValue == "WKMenuItemIdentifierOpenLinkInNewWindow" } ?? -1) + 1
            let peek = NSMenuItem(title: L("Peek at Link"), action: #selector(peekLink(_:)), keyEquivalent: "")
            peek.target = self
            let split = NSMenuItem(title: L("Open Link in Split View"), action: #selector(splitLink(_:)), keyEquivalent: "")
            split.target = self
            menu.insertItem(split, at: at)
            menu.insertItem(peek, at: at)
        }
        menu.addItem(.separator())
        let magnet = NSMenuItem(title: L("Add to Magnet"), action: #selector(addToMagnet(_:)), keyEquivalent: "")
        magnet.target = self
        magnet.image = NSImage(systemSymbolName: "paperclip", accessibilityDescription: nil)
        menu.addItem(magnet)
        if hasSelection {
            let explain = NSMenuItem(title: L("Ask Spark About Selection"), action: #selector(askSelection(_:)), keyEquivalent: "")
            explain.target = self
            explain.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)
            menu.addItem(explain)
        }
        let ask = NSMenuItem(title: L("Ask Spark About This Page"), action: #selector(askPage(_:)), keyEquivalent: "")
        ask.target = self
        ask.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)
        menu.addItem(ask)

        // Remember the selection now (it can change before an item is chosen).
        evaluateJavaScript("window.getSelection().toString()") { [weak self] v, _ in
            self?.menuSelection = (v as? String) ?? ""
        }
    }

    /// The link under the right-click, read from the page at that point.
    private func linkAtMenuPoint(_ done: @escaping @MainActor (URL) -> Void) {
        let js = "const e = document.elementFromPoint(x, y); const a = e && e.closest('a[href]'); return a ? a.href : null;"
        callAsyncJavaScript(js, arguments: ["x": menuPoint.x, "y": menuPoint.y], in: nil, in: .defaultClient) { result in
            MainActor.assumeIsolated {
                guard case .success(let v) = result, let s = v as? String, let u = URL(string: s),
                      ["http", "https"].contains(u.scheme?.lowercased() ?? "") else { return }
                done(u)
            }
        }
    }

    @objc private func peekLink(_ sender: Any?) {
        linkAtMenuPoint { [weak self] url in
            guard let self, let model = BrowserModel.current else { return }
            model.openPeek(url, from: model.tab(for: self))
        }
    }

    @objc private func splitLink(_ sender: Any?) {
        linkAtMenuPoint { [weak self] url in
            guard let self, let model = BrowserModel.current else { return }
            model.openInSplit(url, beside: model.tab(for: self))
        }
    }

    @objc private func addToMagnet(_ sender: Any?) {
        let point = menuPoint, prefer = menuPrefer
        MainActor.assumeIsolated {
            guard let model = BrowserModel.current else { return }
            Task { await model.addToMagnet(at: point, prefer: prefer) }
        }
    }

    @objc private func searchSelection(_ sender: Any?) {
        let text = menuSelection.trimmingCharacters(in: .whitespacesAndNewlines)
        MainActor.assumeIsolated {
            guard !text.isEmpty, let url = AddressResolver.searchURL(text) else { return }
            guard let model = BrowserModel.current else { return }
            // A search started in a private tab stays private.
            let opener = model.tab(for: self)
            model.newTab(url: url, isPrivate: opener?.isPrivate ?? false, after: opener)
        }
    }

    @objc private func askSelection(_ sender: Any?) {
        let text = String(menuSelection.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2000))
        MainActor.assumeIsolated {
            guard !text.isEmpty, let model = BrowserModel.current else { return }
            Task { await model.ask(L("Explain this in simple terms: \(text)")) }
        }
    }

    @objc private func askPage(_ sender: Any?) {
        MainActor.assumeIsolated {
            guard let model = BrowserModel.current else { return }
            Task { await model.ask(L("Summarize this page in a few sentences.")) }
        }
    }
}
