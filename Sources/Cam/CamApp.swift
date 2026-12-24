import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Links clicked in other apps (Cam as default browser), cam:// links, opened .html files.
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            for u in urls { BrowserModel.current?.openExternal(u) }
            NSApp.activate()
        }
    }
}

@main
struct CamApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let model: BrowserModel

    init() {
        model = BrowserModel()
        BrowserModel.current = model
        if model.agentControlEnabled { ControlServer.shared.start(model: model) }
        let m = model
        DispatchQueue.main.async { ExtensionManager.shared.start(model: m); BrowserModel.applyAppearance(); MiddleClick.install() }
        #if DEBUG
        DispatchQueue.main.async { ElementExport.runIfAsked(model: m) }
        #endif
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
            Task { await UpdateChecker.shared.checkIfDue(model: m) }
        }
    }

    var body: some Scene {
        Window("Cam", id: "main") {
            ContentView(model: model)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1200, height: 800)
        .commands {
            CommandGroup(after: .appInfo) {
                Button(UpdateChecker.shared.available.map { L("Update to Cam \($0.version)…") } ?? L("Check for Updates…")) {
                    if UpdateChecker.shared.available != nil { UpdateChecker.shared.offerUpdate() }
                    else { Task { await UpdateChecker.shared.check(manual: true, model: model) } }
                }
            }
            CommandGroup(replacing: .newItem) {
                Button("New Tab") { model.newTabCommand() }
                    .keyboardShortcut("t")
                Button("New Private Tab") { model.newPrivateTab() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Close Tab") { model.closeSelected() }
                    .keyboardShortcut("w")
                Button("Reopen Closed Tab") { model.reopenClosedTab() }
                    .keyboardShortcut("t", modifiers: [.command, .shift])
                    .disabled(model.closedTabs.isEmpty)
                Button("Open Peek as Tab") { model.keepPeek() }
                    .keyboardShortcut("o")
                    .disabled(model.peek == nil)
                Divider()
                Button("Open Location") { model.focusAddressRequest += 1 }
                    .keyboardShortcut("l")
                Button("Copy Link") { model.copyLink() }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                Button("Copy Link as Markdown") { model.copyLink(markdown: true) }
                    .keyboardShortcut("c", modifiers: [.command, .shift, .option])
                Button("Capture Page") { model.capturePage() }
                    .keyboardShortcut("2", modifiers: [.command, .shift])
                Button("Import Passwords CSV…") { Vault.shared.importFromPasswordsApp() }
                Divider()
                Button("Add to Favorites") { model.toggleBookmark() }
                    .keyboardShortcut("d")
                Button("Add to Magnet") { Task { await model.addToMagnet() } }
                    .keyboardShortcut("m", modifiers: [.command, .shift])
                Button("Ask About This Page") { model.askOpen = true; model.askFocusRequest += 1 }
                    .keyboardShortcut("j")
            }
            CommandGroup(after: .pasteboard) {
                // macOS's own shortcut. Pages and text fields both answer it: the pasted text takes the style around it.
                Button("Paste and Match Style") { NSApp.sendAction(#selector(NSTextView.pasteAsPlainText(_:)), to: nil, from: nil) }
                    .keyboardShortcut("v", modifiers: [.command, .option, .shift])
            }
            CommandGroup(replacing: .saveItem) {}
            CommandGroup(replacing: .printItem) {
                Button("Print…") { model.printPage() }
                    .keyboardShortcut("p")
            }
            CommandGroup(replacing: .help) {
                Button("Take the Tour") { model.takeTour() }
            }
            CommandMenu("Spaces") {
                Button("New Space…") { model.newSpace() }
                Button("Edit Space…") { model.editSpace() }
                Button("Delete Space…") { if let s = model.currentSpace { model.askToDelete(s) } }
                    .disabled(model.spaces.count < 2)
                Divider()
                Button("Next Space") { model.switchSpace(offset: 1) }
                    .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                    .disabled(model.spaces.count < 2)
                Button("Previous Space") { model.switchSpace(offset: -1) }
                    .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                    .disabled(model.spaces.count < 2)
                Divider()
                ForEach(Array(model.spaces.prefix(9).enumerated()), id: \.element.id) { i, s in
                    Button(s.name) { model.switchSpace(index: i) }
                        .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .control)
                }
                Divider()
                Button(model.selected?.pinned == true ? "Unpin Tab" : "Pin Tab") { if let t = model.selected { model.togglePin(t) } }
                    .keyboardShortcut("p", modifiers: [.command, .option])
                Button("New Folder…") { model.askForFolder() }
                Button("Tidy Tabs") { Task { await model.tidyTabs() } }
                Button("Archived Tabs") { HistorySearch.shared.showArchive = true; model.historyOpen = true }
            }
            CommandMenu("Spark") {
                Button(model.buddy.enabled ? "Stop Watch Buddy" : "Watch Buddy") { model.buddy.enabled.toggle() }
                    .keyboardShortcut("b", modifiers: [.command, .shift])
                Button("Wikipedia Race") { Task { await model.race.begin() } }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
            }
            CommandMenu("Media") {
                Button("Play / Pause") { model.togglePlayback() }
                    .keyboardShortcut(.space, modifiers: [.command, .shift])
                Button("Mute Tab") { if let t = model.selected { model.toggleMute(t) } }
                    .keyboardShortcut("u", modifiers: [.command, .shift])
                Button("Picture in Picture") { model.pictureInPicture() }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                Divider()
                Button("Faster") { model.changeSpeed(0.25) }
                    .keyboardShortcut(".", modifiers: [.command, .shift])
                Button("Slower") { model.changeSpeed(-0.25) }
                    .keyboardShortcut(",", modifiers: [.command, .shift])
                Button("Normal Speed") { model.changeSpeed(0) }
            }
            CommandMenu("Navigate") {
                Button("Back") { model.selected?.webView.goBack() }
                    .keyboardShortcut("[")
                Button("Forward") { model.selected?.webView.goForward() }
                    .keyboardShortcut("]")
                Button("Reload") { model.selected?.webView.reload() }
                    .keyboardShortcut("r")
                Button("Reload Without Cache") { model.hardReload() }
                    .keyboardShortcut("r", modifiers: [.command, .shift, .option])
                Button("Reader") { model.toggleReader() }
                    .keyboardShortcut("r", modifiers: [.command, .option])
                Button(model.activeSplit == nil ? "Split View…" : "Separate Split View") { model.splitCommand() }
                    .keyboardShortcut("=", modifiers: [.control, .shift])
                Button("Swap Split Panes") { model.swapSplit() }
                    .disabled(model.activeSplit == nil)
                Button("Hide an Element…") { model.hideElement() }
                    .keyboardShortcut("h", modifiers: [.command, .option, .shift])
                Button("Show Hidden Elements Again") { model.showHiddenElements() }
                    .disabled(model.hiddenHere == 0)
                Divider()
                Button("Show History") { model.historyOpen = true }
                    .keyboardShortcut("y")
                Button("Clear Browsing Data…") { model.askToClearData() }
                    .keyboardShortcut(.delete, modifiers: [.command, .shift])
                Divider()
                Button("Find in Page") { model.findOpen = true; model.findFocusRequest += 1 }
                    .keyboardShortcut("f")
                Button("Find Next") { model.find() }
                    .keyboardShortcut("g")
                Button("Find Previous") { model.find(backwards: true) }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                Divider()
                Button("Zoom In") { model.zoom(1) }
                    .keyboardShortcut("+")
                Button("Zoom Out") { model.zoom(-1) }
                    .keyboardShortcut("-")
                Button("Actual Size") { model.zoom(nil) }
                    .keyboardShortcut("0")
                Button(model.selected?.glassOn == true ? "Turn Glass Mode Off" : "Glass Mode") { model.toggleGlass() }
                    .keyboardShortcut("g", modifiers: [.command, .option])
                    .disabled(!["http", "https"].contains(model.selected?.url?.scheme ?? ""))
                Divider()
                Button(model.tabLayout == .vertical ? "Use Horizontal Tabs" : "Use Vertical Tabs") { model.toggleTabLayout() }
                    .keyboardShortcut("t", modifiers: [.command, .option])
                Button("Show/Hide Sidebar") { model.toggleSidebar() }
                    .keyboardShortcut("s")
                Divider()
                Button("Last Used Tab") { model.selectLastUsed() }
                    .keyboardShortcut(.tab, modifiers: .control)
                Button("Next Tab") { model.select(offset: 1) }
                    .keyboardShortcut("]", modifiers: [.command, .shift])
                Button("Previous Tab") { model.select(offset: -1) }
                    .keyboardShortcut("[", modifiers: [.command, .shift])
                Divider()
                ForEach(1..<10) { n in
                    Button("Tab \(n)") { model.select(index: n - 1) }
                        .keyboardShortcut(KeyEquivalent(Character("\(n)")))
                }
            }
        }
        Settings {
            SettingsView(model: model)
        }
    }
}
