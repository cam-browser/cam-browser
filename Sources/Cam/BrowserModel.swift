import SwiftUI
import WebKit

/// One browser tab. While awake it owns a WKWebView, so switching tabs never reloads.
/// A tab that hasn't been looked at for a while can *sleep*: its web view (and WebKit
/// process memory) is dropped and only the address and title are kept; selecting it wakes it.
@MainActor @Observable
final class Tab: Identifiable {
    let id = UUID()
    /// Private tab: its own non-persistent data store; nothing goes to history, session, Magnet or AI.
    let isPrivate: Bool
    /// The space this tab lives in.
    var spaceID: UUID
    /// Its space keeps its own logins (a separate data store). Extensions don't run here.
    let isolated: Bool
    /// Pinned tabs stay in the sidebar; closing one sends it home (`pinnedURL`), asleep.
    var pinned = false
    var pinnedURL: URL?
    /// The title it had when pinned, shown again once it goes home.
    var pinnedTitle: String?
    var folderID: UUID?
    /// Extensions never see private tabs or tabs of a space with its own logins.
    var noExtensions: Bool { isPrivate || isolated }
    @ObservationIgnored private(set) var webView: WKWebView
    @ObservationIgnored private let configuration: WKWebViewConfiguration
    @ObservationIgnored weak var uiDelegate: WKUIDelegate? { didSet { webView.uiDelegate = uiDelegate } }
    @ObservationIgnored weak var navigationDelegate: WKNavigationDelegate? {
        didSet { webView.navigationDelegate = navigationDelegate }
    }
    /// Called when a page finishes loading (history).
    @ObservationIgnored var onPageLoaded: ((Tab) -> Void)?
    /// Called when the page title changes (unread badges).
    @ObservationIgnored var onTitleChange: (() -> Void)?
    /// Called when the page URL changes (Wikipedia race).
    @ObservationIgnored var onURLChange: ((URL?) -> Void)?
    @ObservationIgnored var lastActive = Date()
    @ObservationIgnored var lastCrash = Date.distantPast

    var isAsleep = false
    var title = L("New Tab")
    var url: URL?
    var canGoBack = false
    var canGoForward = false
    var isLoading = false
    var progress = 0.0
    var hovering = false
    /// The page's colour for the glass tint: <meta theme-color>, else the top bar's colour.
    var pageColor: NSColor?
    /// Glass Mode is on for this page (its site is in `LookMemory.glassSites`); the web view draws no background.
    var glassOn = false
    /// The page's own background colour, read by Glass Mode before it made it clear: the tint behind the page.
    var glassPageColor: NSColor?
    /// How much of that colour the glass behind the page shows; Glass Mode picks it per page so its text stays readable.
    var glassFill: Double?
    /// What the page scripts last reported (adaptive dark, Glass Mode): for the control port and tests.
    @ObservationIgnored var lookReport: [String: Any] = [:]
    // Password vault state for this tab.
    var loginFormPresent = false
    /// The vault filled this page: the control port may not read it until the next navigation.
    var vaultFilledSinceNav = false
    /// How the page in view was asked for ("GET", "POST"…): a page that came from a submitted form is never
    /// reloaded by Cam on its own (that would send the form again).
    @ObservationIgnored var lastMainFrameMethod = "GET"
    /// The method of the main-frame load that was asked for and may still be cancelled; kept at commit.
    @ObservationIgnored var pendingMainFrameMethod: String?
    /// An agent ran script on this page (/eval): no autofill until the next navigation,
    /// so a planted listener can't catch the password.
    var agentScriptedSinceNav = false
    var pendingSave: PendingLogin?
    // Media: making sound right now / muted by you.
    var isPlayingAudio = false
    var isMuted = false
    var lastUsername: String?

    @ObservationIgnored private var observations: [NSKeyValueObservation] = []

    /// `restoring`: create the tab asleep with a saved address (session restore).
    init(configuration: WKWebViewConfiguration, restoring savedURL: URL? = nil, title savedTitle: String? = nil,
         isPrivate: Bool = false, space: UUID, isolated: Bool = false) {
        self.configuration = configuration
        self.isPrivate = isPrivate
        self.spaceID = space
        self.isolated = isolated
        webView = Self.makeWebView(configuration)
        if let savedURL {
            url = savedURL
            title = savedTitle ?? savedURL.host ?? L("Tab")
            isAsleep = true
        } else {
            bind()
        }
    }

    /// Mirrors the web view's committed URL (called on KVO for same-site changes and on didCommit).
    func commitURL() {
        guard !isAsleep else { return }
        if url?.host != webView.url?.host { loginFormPresent = false; lastUsername = nil }
        // A "save password?" prompt survives same-site redirects, not leaving the site.
        if let p = pendingSave, Vault.site(p.url.host ?? "") != Vault.site(webView.url?.host ?? "") { pendingSave = nil }
        if let u = webView.url { url = u; onURLChange?(u); ExtensionManager.shared.tabChanged(self, .URL) }
    }

    private static func makeWebView(_ configuration: WKWebViewConfiguration) -> WKWebView {
        let w = CamWebView(frame: .zero, configuration: configuration)   // Cam's right-click items
        w.allowsBackForwardNavigationGestures = true
        w.allowsMagnification = true
        Inspector.apply(to: w)
        return w
    }

    /// WebKit pushes these as KVO; mirror them into observable properties.
    private func bind() {
        observations = [
            webView.observe(\.title) { [weak self] wv, _ in
                Task { @MainActor in
                    guard let self, !self.isAsleep else { return }
                    if let t = wv.title, !t.isEmpty { self.title = t; self.onTitleChange?(); ExtensionManager.shared.tabChanged(self, .title) }
                    self.refreshPageColor()
                }
            },
            webView.observe(\.url) { [weak self] wv, _ in
                Task { @MainActor in
                    guard let self, !self.isAsleep else { return }
                    // Anti-spoofing: while a load is pending, a new *site* isn't shown until the page commits
                    // (a slow or hanging load must not put google.com over evil.com's page). See `commitURL`.
                    if wv.isLoading, self.url != nil, wv.url?.host != self.url?.host { return }
                    self.commitURL()
                }
            },
            webView.observe(\.canGoBack) { [weak self] wv, _ in
                Task { @MainActor in self?.canGoBack = wv.canGoBack }
            },
            webView.observe(\.canGoForward) { [weak self] wv, _ in
                Task { @MainActor in self?.canGoForward = wv.canGoForward }
            },
            webView.observe(\.isLoading) { [weak self] wv, _ in
                Task { @MainActor in
                    guard let self, !self.isAsleep else { return }
                    self.isLoading = wv.isLoading
                    ExtensionManager.shared.tabChanged(self, .loading)
                    if !wv.isLoading {
                        self.commitURL()
                        self.refreshPageColor()
                        self.onPageLoaded?(self)
                    }
                }
            },
            webView.observe(\.themeColor) { [weak self] _, _ in
                Task { @MainActor in self?.refreshPageColor() }
            },
            webView.observe(\.estimatedProgress) { [weak self] wv, _ in
                Task { @MainActor in self?.progress = wv.estimatedProgress }
            },
        ]
    }

    func load(_ url: URL) {
        wakeIfNeeded(loadSaved: false)
        self.url = url
        webView.load(URLRequest(url: url))
    }

    /// Selecting a sleeping tab reloads its saved address.
    func wakeIfNeeded(loadSaved: Bool = true) {
        lastActive = Date()
        guard isAsleep else { return }
        isAsleep = false
        bind()
        if loadSaved, let url { webView.load(URLRequest(url: url)) }
    }

    /// The page is done for good (closed, or asleep): end its sound, its full-screen and pop-out video, and the
    /// page itself. Dropping the web view isn't enough: a popped-out video, or anything still holding the view
    /// for a moment, would keep playing with no tab left to stop it from.
    func retire() {
        NowPlaying.shared.ended(self)
        observations = []
        let w = webView
        w.navigationDelegate = nil
        w.uiDelegate = nil
        w.stopLoading()
        w.pauseAllMediaPlayback {}
        w.closeAllMediaPresentations {}
        w.setAllMediaPlaybackSuspended(true) {}
        w.load(URLRequest(url: URL(string: "about:blank")!))
        w.removeFromSuperview()
    }

    /// Frees the page's memory, keeping only address and title.
    func sleep() {
        guard !isAsleep, url != nil else { return }
        retire()
        let fresh = Self.makeWebView(configuration)
        fresh.uiDelegate = uiDelegate
        fresh.navigationDelegate = navigationDelegate
        webView = fresh
        isAsleep = true
        isLoading = false
        canGoBack = false
        canGoForward = false
        loginFormPresent = false
        isPlayingAudio = false
        isMuted = false
    }

    /// A pinned tab goes home: back to the address it was pinned at, asleep.
    func resetToPinned() {
        guard pinned, let home = pinnedURL else { return }
        if !isAsleep { url = url ?? home; sleep() }
        url = home
        title = pinnedTitle ?? home.host ?? title
    }

    /// The page's background colour: <body>, else <html>, else white.
    private static let backgroundJS = #"""
    const parse = c => { const m = (c || '').match(/[\d.]+/g);
      return m && (m.length < 4 || +m[3] > 0.5) ? m.slice(0, 3).map(Number) : null; };
    return parse(document.body && getComputedStyle(document.body).backgroundColor) ||
           parse(getComputedStyle(document.documentElement).backgroundColor) || [255, 255, 255];
    """#
    @ObservationIgnored private var colorTask: Task<Void, Never>?

    func refreshPageColor() {
        guard url != nil else { pageColor = nil; return }
        if glassOn { pageColor = glassPageColor ?? pageColor; return }      // the page itself is clear now
        colorTask?.cancel()
        colorTask = Task {
            let v = try? await webView.callAsyncJavaScript(Self.backgroundJS, arguments: [:], contentWorld: .defaultClient)
            guard !Task.isCancelled, let rgb = v as? [Double], rgb.count == 3 else { return }
            pageColor = NSColor(srgbRed: rgb[0] / 255, green: rgb[1] / 255, blue: rgb[2] / 255, alpha: 1)
        }
    }
}

@MainActor @Observable
final class BrowserModel {
    /// Every tab of every space, in sidebar order. The sidebar shows the current space's.
    var tabs: [Tab] = [] { didSet { scheduleSessionSave() } }
    // Spaces, folders, split view, peek (logic in Spaces.swift / Split.swift).
    var spaces: [Space] = [] { didSet { scheduleSessionSave() } }
    var folders: [TabFolder] = [] { didSet { scheduleSessionSave() } }
    var spaceID = UUID() { didSet { if spaceID != oldValue { scheduleSessionSave() } } }
    /// The tab each space was last on, so coming back lands where you left.
    @ObservationIgnored var lastSelectedInSpace: [UUID: UUID] = [:]
    @ObservationIgnored var spaceConfigurations: [UUID: WKWebViewConfiguration] = [:]
    var spaceEditor: SpaceDraft?
    var splits: [SplitPair] = []
    var peek: Tab?
    /// Spark's few lines about the page in the Peek.
    var peekSummary = ""
    var peekBusy = false
    /// The tabs on screen now: the selected one, the other half of its split, a Peek.
    var shownIDs: Set<UUID> { Set([selectedID, splitPartner(of: selected)?.id, peek?.id].compactMap { $0 }) }
    let bar = CommandBar()
    let archive = ArchiveStore()
    var selectedID: UUID? {
        didSet {
            guard selectedID != oldValue else { return }
            // A light tap when *you* switch tabs (not at launch, not while Claude is driving).
            if oldValue != nil && !agentActive { Haptic.tick() }
            tabs.first { $0.id == oldValue }?.lastActive = Date()
            if let s = tabs.first(where: { $0.id == selectedID }) {
                if s.spaceID != spaceID { spaceID = s.spaceID }      // an agent or a link picked a tab elsewhere
                lastSelectedInSpace[s.spaceID] = s.id
            }
            selected?.wakeIfNeeded()
            splitPartner(of: selected)?.wakeIfNeeded()
            if oldValue != nil { autoPictureInPicture(leaving: oldValue) }
            findOpen = false
            SiteLogin.dismiss()
            scheduleSessionSave()
            if let s = selected { ExtensionManager.shared.tabActivated(s, previous: tabs.first { $0.id == oldValue }) }
        }
    }

    // Tab layout & sidebar width.
    var tabLayout: TabLayout = TabLayout(rawValue: UserDefaults.standard.string(forKey: "tabLayout") ?? "") ?? .vertical {
        didSet { UserDefaults.standard.set(tabLayout.rawValue, forKey: "tabLayout") }
    }
    var sidebarWidth: Double = {
        let w = UserDefaults.standard.double(forKey: "sidebarWidth")
        return w == 0 ? 250 : min(420, max(190, w))
    }()
    @ObservationIgnored var sidebarDragStart: Double = 0
    /// Horizontal mode in full screen: bars slid down by the pointer at the top edge.
    var topPeek = false

    // Tab memory panel.
    var usageOpen = false
    var usage: [UUID: TabUsage] = [:]
    var usageTotal: UInt64 = 0
    var camUsage = TabUsage()
    var cpuHogID: UUID?
    var dismissedHogs = Set<UUID>()
    @ObservationIgnored var usageCPU: [pid_t: UInt64] = [:]
    @ObservationIgnored var hotStreak: [UUID: Int] = [:]
    @ObservationIgnored var usageSampledAt = Date()
    @ObservationIgnored var usageTask: Task<Void, Never>?

    // Favorites (bookmarks).
    let bookmarks = BookmarkStore()
    var favoritesExpanded: Bool = UserDefaults.standard.object(forKey: "favoritesExpanded") as? Bool ?? true {
        didSet { UserDefaults.standard.set(favoritesExpanded, forKey: "favoritesExpanded") }
    }

    // Fun: watch buddy and Wikipedia race.
    let buddy = WatchBuddy()
    let race = WikiRace()

    // Magnet: collected clips, merging/research state, the merged note being previewed.
    let magnet = MagnetStore()
    var magnetOpen = false
    var magnetBusy = false
    var magnetStatus = ""
    var magnetResult: String?
    var magnetCustomOpen = false
    var magnetCustom = ""
    /// Last raw research answer (shown on GET /magnet for debugging).
    @ObservationIgnored var magnetLastRaw = ""

    // History, downloads, ad blocking, find, zoom.
    let history = HistoryStore()
    var downloads: [DownloadItem] = []
    var adBlockEnabled: Bool = UserDefaults.standard.object(forKey: "adBlock") as? Bool ?? true {
        didSet { UserDefaults.standard.set(adBlockEnabled, forKey: "adBlock"); applyAdBlock() }
    }
    /// Privacy shield parts (all on by default).
    var cookieBannersEnabled: Bool = UserDefaults.standard.object(forKey: "cookieBanners") as? Bool ?? true {
        didSet { UserDefaults.standard.set(cookieBannersEnabled, forKey: "cookieBanners"); installUserScripts() }
    }
    var cleanLinksEnabled: Bool = UserDefaults.standard.object(forKey: "cleanLinks") as? Bool ?? true {
        didSet { UserDefaults.standard.set(cleanLinksEnabled, forKey: "cleanLinks") }
    }
    @ObservationIgnored private var adRules: WKContentRuleList?
    var findOpen = false {
        didSet { if oldValue && !findOpen { endFind() } }
    }
    /// The page the last search ran in; it isn't the selected one any more when a tab switch closes the bar.
    @ObservationIgnored private weak var findPage: WKWebView?
    var findText = ""
    var findNotFound = false
    var findFocusRequest = 0
    /// Short message over the page ("%125").
    var toast: String?
    @ObservationIgnored private var toastID = 0
    /// Recently closed tabs, last one at the end (⌘⇧T).
    var closedTabs: [ClosedTab] = []
    var historyOpen = false
    var webInspectorOn = Inspector.on {
        didSet { Inspector.on = webInspectorOn; tabs.forEach { Inspector.apply(to: $0.webView) } }
    }
    /// Rows under the address bar while typing.
    let suggester = Suggester()
    /// Bumped to ask the address bar to take focus (⌘L, ⌘T).
    var focusAddressRequest = 0
    /// Text in the address bar (SwiftUI's @State macro isn't available without Xcode).
    var addressText = ""
    /// Mirror of the address field's focus (set by the view), so model code knows not to overwrite typing.
    @ObservationIgnored var addressEditing = false
    /// The last address Cam itself put in the field. If the text still equals it, the user hasn't
    /// typed anything, so it's safe to replace — focus alone doesn't mean they're typing.
    @ObservationIgnored var addressSynced = ""

    /// Shows `url` in the address bar unless the user has typed something of their own.
    func syncAddressBar(to url: URL?, force: Bool = false) {
        let new = url?.absoluteString ?? ""
        guard force || !addressEditing || addressText == addressSynced || addressText.isEmpty else { return }
        addressText = new
        addressSynced = new
    }
    /// 0 = Control Center–clear glass, 1 = solid window. Saved between launches.
    /// New installs start half clear: the desktop shows, text stays easy to read.
    var glassOpacity: Double = UserDefaults.standard.object(forKey: "glassOpacity") as? Double ?? 0.5 {
        didSet { UserDefaults.standard.set(glassOpacity, forKey: "glassOpacity"); if glassOpacity != oldValue { glassChanged() } }
    }
    var showOpacityPanel = false

    // Native full screen: edge-to-edge and opaque (effectiveOpacity = 1), so nothing behind is needed.
    var isFullScreen = false { didSet { if isFullScreen != oldValue { glassChanged() } } }

    // Sidebar: shown/hidden is remembered separately for a window and for full screen
    // (full screen starts hidden, so a video fills the screen).
    var sidebarInWindow: Bool = UserDefaults.standard.object(forKey: "sidebarInWindow") as? Bool ?? true {
        didSet { UserDefaults.standard.set(sidebarInWindow, forKey: "sidebarInWindow") }
    }
    var sidebarInFullScreen: Bool = UserDefaults.standard.bool(forKey: "sidebarInFullScreen") {
        didSet { UserDefaults.standard.set(sidebarInFullScreen, forKey: "sidebarInFullScreen") }
    }
    var sidebarShown: Bool { isFullScreen ? sidebarInFullScreen : sidebarInWindow }
    /// Horizontal tabs in full screen: the top bars stay put unless you hide them (same command as the sidebar).
    var topBarsInFullScreen: Bool = UserDefaults.standard.object(forKey: "topBarsInFullScreen") as? Bool ?? true {
        didSet { UserDefaults.standard.set(topBarsInFullScreen, forKey: "topBarsInFullScreen") }
    }
    /// Hidden sidebar temporarily slid in (mouse at the left edge, ⌘L, ⌘T).
    var sidebarPeek = false { didSet { if sidebarPeek && !oldValue { Haptic.tick() } } }
    var hapticsEnabled: Bool = Haptic.enabled { didSet { Haptic.enabled = hapticsEnabled } }

    func toggleSidebar() {
        if tabLayout == .horizontal {
            guard isFullScreen else { return }
            topBarsInFullScreen.toggle()
            topPeek = false
            Haptic.step()
            return
        }
        if isFullScreen { sidebarInFullScreen.toggle() } else { sidebarInWindow.toggle() }
        Haptic.step()
        sidebarPeek = false
    }

    func fullScreenChanged(_ on: Bool, window: NSWindow?) {
        // No wallpaper loading: it isn't visible in full screen, and reading the file (often in
        // ~/Downloads) made macOS ask for folder access every time.
        isFullScreen = on
    }

    // Page-colour glass and night glass (both on by default, saved).
    var pageTintEnabled: Bool = UserDefaults.standard.object(forKey: "pageTint") as? Bool ?? true {
        didSet { UserDefaults.standard.set(pageTintEnabled, forKey: "pageTint") }
    }
    /// Night glass: only by the button (never automatic). Saved.
    var nightOn: Bool = UserDefaults.standard.bool(forKey: "nightOn") {
        didSet { UserDefaults.standard.set(nightOn, forKey: "nightOn"); if nightOn != oldValue { glassChanged() } }
    }
    var nightFactor: Double { nightOn ? 1 : 0 }
    /// Follows macOS Light/Dark appearance.
    var systemDark = false { didSet { if systemDark != oldValue { applyPageAppearance(); applyDarkPages(); reloadPagesThatMissedTheSwitch() } } }
    @ObservationIgnored private let launchedAt = CACurrentMediaTime()

    /// Many sites pick their light or dark theme once, while loading (YouTube, sites that read the setting in
    /// script), and never look again. A little after the Mac changes, every open page that still looks like the
    /// old appearance is reloaded, so it comes back in the new one. Never while media plays, while text is being
    /// typed, or on a page that came from a submitted form; a site that looks the same after the reload has one
    /// theme and is remembered, so it isn't reloaded again.
    func reloadPagesThatMissedTheSwitch() {
        guard CACurrentMediaTime() - launchedAt > 8 else { return }            // not the first reading at launch
        let dark = systemDark
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.systemDark == dark else { return }
                for tab in self.tabs + [self.peek].compactMap({ $0 }) where !tab.isAsleep { self.followSwitch(tab, dark: dark, triesLeft: 15) }
            }
        }
    }
    /// One tab after a Light/Dark switch. A tab that is busy (loading, playing, being typed in) is looked at again
    /// every 20 s for five minutes instead of being skipped for good.
    private func followSwitch(_ tab: Tab, dark: Bool, triesLeft: Int) {
        guard systemDark == dark, !tab.isAsleep, let url = tab.webView.url, let host = url.host,
              ["http", "https"].contains(url.scheme ?? ""), tab.lastMainFrameMethod == "GET",
              !LookMemory.shared.hasOneTheme(host) else { return }
        func again() {
            guard triesLeft > 0 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self, weak tab] in
                MainActor.assumeIsolated { if let self, let tab, self.tabs.contains(where: { $0 === tab }) || self.peek === tab { self.followSwitch(tab, dark: dark, triesLeft: triesLeft - 1) } }
            }
        }
        if tab.webView.isLoading { again(); return }
        themeProbe(tab) { [weak self, weak tab] lum, busy, ready in
            guard let self, let tab, self.systemDark == dark else { return }
            guard ready, !busy else { again(); return }
            guard Self.looksWrong(lum, dark: dark) else { return }
            tab.webView.reload()
            self.judgeReload(tab, host: host, dark: dark, waited: 0)
        }
    }
    /// Did the reload change anything? Asked only once the page has really finished loading; a page that still looks
    /// like the other appearance then has one theme (or the user chose one there) and is left alone for two weeks.
    private func judgeReload(_ tab: Tab, host: String, dark: Bool, waited: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self, weak tab] in
            MainActor.assumeIsolated {
                guard let self, let tab, self.systemDark == dark, tab.webView.url?.host == host, !tab.isPrivate, !tab.isAsleep else { return }
                if tab.webView.isLoading { if waited < 6 { self.judgeReload(tab, host: host, dark: dark, waited: waited + 1) }; return }
                self.themeProbe(tab) { [weak self, weak tab] lum, _, ready in
                    guard let self, let tab else { return }
                    if !ready { if waited < 6 { self.judgeReload(tab, host: host, dark: dark, waited: waited + 1) }; return }
                    LookMemory.shared.noteOneTheme(host, Self.looksWrong(lum, dark: dark))
                }
            }
        }
    }
    private static func looksWrong(_ lum: Double, dark: Bool) -> Bool { dark ? lum > 0.5 : lum < 0.2 }
    private func themeProbe(_ tab: Tab, _ done: @escaping @MainActor (_ lum: Double, _ busy: Bool, _ ready: Bool) -> Void) {
        tab.webView.callAsyncJavaScript(PageLook.coreJS + PageLook.themeProbeJS, arguments: [:], in: nil, in: Login.world) { r in
            MainActor.assumeIsolated {
                guard case .success(let v) = r, let a = v as? [Double], a.count == 4 else { return }
                done(a[0], a[1] > 0 || a[2] > 0, a[3] > 0)
            }
        }
    }

    /// What pages are told by `prefers-color-scheme`: the Mac's (or Cam's chosen) Light/Dark, and nothing else.
    /// Cam's own interface takes its ink from the glass colour (`glassIsDark`), which follows the page; if pages
    /// inherited that, a dark page kept the window dark and so kept itself dark after the Mac turned light.
    func applyPageAppearance(to tab: Tab? = nil) {
        let look = NSAppearance(named: systemDark ? .darkAqua : .aqua)
        for t in tab.map({ [$0] }) ?? (tabs + [peek].compactMap { $0 }) where t.webView.appearance?.name != look?.name {
            t.webView.appearance = look
        }
    }
    /// In Dark Mode, darken light pages that have no dark design of their own (adaptive dark: hue kept, photos untouched).
    /// Saved, on by default. Takes over the old "forceDarkPages" choice.
    var adaptiveDark: Bool = UserDefaults.standard.object(forKey: "adaptiveDark") as? Bool
        ?? UserDefaults.standard.object(forKey: "forceDarkPages") as? Bool ?? true {
        didSet { UserDefaults.standard.set(adaptiveDark, forKey: "adaptiveDark"); applyDarkPages() }
    }
    /// Adaptive dark is on hold (not shipped yet): its code stays, but it never runs and its toggle is hidden.
    static let adaptiveDarkShipped = false
    var darkPagesActive: Bool { Self.adaptiveDarkShipped && systemDark && adaptiveDark }

    /// New page loads get it from a user script; open tabs are updated right away.
    /// All page scripts in one place, so turning one feature off never drops another.
    func installUserScripts() {
        let ucc = configuration.userContentController
        ucc.removeAllUserScripts()
        ucc.addUserScript(Login.userScript)        // password vault: always on
        ucc.addUserScript(NotificationBridge.userScript())   // site notifications (with saved answers)
        ucc.addUserScript(Privacy.signalsScript)             // GPC / DNT on every page
        ucc.addUserScript(Media.userScript)                  // 🔊 indicator, mute, speed, PiP
        if cookieBannersEnabled { ucc.addUserScript(CookieBanners.earlyScript); ucc.addUserScript(CookieBanners.userScript) }
        // Page looks (PageLook.swift): the colour engine, adaptive dark, then Glass Mode on its sites.
        ucc.addUserScript(WKUserScript(source: PageLook.coreJS, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: Login.world))
        if darkPagesActive {
            ucc.addUserScript(WKUserScript(source: PageLook.darkEarlyJS(hosts: LookMemory.shared.darkHosts),
                                           injectionTime: .atDocumentStart, forMainFrameOnly: true, in: Login.world))
            ucc.addUserScript(WKUserScript(source: PageLook.darkJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: Login.world))
        }
        if !LookMemory.shared.glassSites.isEmpty {
            ucc.addUserScript(WKUserScript(source: PageLook.glassEarlyJS(hosts: Array(LookMemory.shared.glassSites)),
                                           injectionTime: .atDocumentStart, forMainFrameOnly: true, in: Login.world))
            ucc.addUserScript(WKUserScript(source: PageLook.glassJS(glassConfig), injectionTime: .atDocumentEnd,
                                           forMainFrameOnly: true, in: Login.world))
        }
        if adBlockEnabled { ucc.addUserScript(AdBlock.youtubeScript); ucc.addUserScript(AdBlock.gapsScript) }
        if let hidden = HiddenElements.shared.userScript { ucc.addUserScript(hidden) }      // elements you hid
    }

    func applyAdBlock() {
        installUserScripts()
        let ucc = configuration.userContentController
        ucc.removeAllContentRuleLists()
        guard adBlockEnabled else { return }
        Task {
            if adRules == nil { adRules = await AdBlock.ruleList() }
            if adBlockEnabled, let r = adRules { configuration.userContentController.add(r) }
        }
    }

    func applyDarkPages() {
        let on = darkPagesActive
        installUserScripts()
        refreshGlassAfterAppearanceChange()
        for tab in tabs where tab.url != nil && !tab.isAsleep {
            let w = tab.webView
            if on {
                w.evaluateJavaScript(PageLook.coreJS + PageLook.darkJS, in: nil, in: Login.world) { _ in
                    if tab.glassOn { w.evaluateJavaScript(PageLook.glassJS(self.glassConfig, now: true), in: nil, in: Login.world) { _ in } }
                }
            } else {
                w.evaluateJavaScript(PageLook.darkOffJS, in: nil, in: Login.world) { _ in
                    if tab.glassOn { w.evaluateJavaScript(PageLook.glassJS(self.glassConfig, now: true), in: nil, in: Login.world) { _ in } }
                }
            }
        }
    }

    /// The Mac switched between light and dark: sites restyle themselves a moment later (prefers-color-scheme), so
    /// every Glass Mode tab is rebuilt once the new colours are in, and once more for slow pages. No reload needed.
    func refreshGlassAfterAppearanceChange() {
        for delay in [0.45, 1.6] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.rebuildGlassPages()
                }
            }
        }
    }

    /// Every open Glass Mode page again, with the glass as it is now (appearance, the glass slider, night glass…).
    func rebuildGlassPages() {
        for tab in tabs + [peek].compactMap({ $0 }) where tab.glassOn && tab.url != nil && !tab.isAsleep {
            tab.webView.evaluateJavaScript(PageLook.coreJS + PageLook.glassJS(glassConfig, now: true), in: nil, in: Login.world) { _ in }
        }
    }
    @ObservationIgnored private var glassChangeWork: DispatchWorkItem?
    /// The glass got clearer or more solid: pages were fitted to the old glass, so fit them again (once the slider rests).
    func glassChanged() {
        glassChangeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.installUserScripts(); self?.rebuildGlassPages() } }
        glassChangeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    // MARK: Glass Mode

    /// How Glass Mode draws: how much of the page's own colour stays on the frosted glass behind the page, and the
    /// darkest / lightest that glass shows over any desktop picture (measured on macOS 27 with Cam's frosted layer).
    var glassConfig: (light: PageLook.GlassConfig, dark: PageLook.GlassConfig) {
        PageLook.glassConfigs(appDark: systemDark, opacity: effectiveOpacity)
    }

    /// ⌥⌘G and the address bar button: Glass Mode on or off for the site of the current tab, remembered.
    func toggleGlass() {
        guard let tab = selected, let host = tab.url?.host, ["http", "https"].contains(tab.url?.scheme ?? "") else { return }
        // A private tab: Glass Mode for this tab only, until it moves on. Its site is never written anywhere.
        let on = tab.isPrivate ? !tab.glassOn : !LookMemory.shared.glass(host)   // the saved choice: the tab lags while it fades
        if !tab.isPrivate { LookMemory.shared.setGlass(on, host: host); installUserScripts() }
        let same = (tabs + [peek].compactMap { $0 }).filter { !$0.isAsleep && !$0.isPrivate && $0.url?.host.map({ LookMemory.site($0) }) == LookMemory.site(host) }
        for t in tab.isPrivate ? [tab] : same {
            if on {
                setGlass(true, for: t)
                t.webView.evaluateJavaScript(PageLook.coreJS + PageLook.glassJS(glassConfig, now: true), in: nil, in: Login.world) { _ in }
            } else {
                // The page fades back to its own colours first; its solid background returns once that is done.
                t.webView.evaluateJavaScript(PageLook.glassOffJS, in: nil, in: Login.world) { _ in }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) { [weak self, weak t] in
                    MainActor.assumeIsolated {
                        guard let self, let t, t.isPrivate || !LookMemory.shared.glass(t.webView.url?.host) else { return }
                        self.setGlass(false, for: t)
                    }
                }
            }
        }
        showToast(on ? L("Glass Mode on for \(LookMemory.site(host))") : L("Glass Mode off"))
    }

    /// What Glass Mode draws behind this tab's page: its own colour (until the page reports it, a neutral one), or nil.
    func glassBacking(for tab: Tab) -> NSColor? {
        guard tab.glassOn else { return nil }
        return tab.glassPageColor ?? (systemDark ? NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1) : .white)
    }

    /// The web view's own background: none in Glass Mode (Cam's frosted glass shows behind the page).
    func setGlass(_ on: Bool, for tab: Tab) {
        if !on { tab.glassPageColor = nil; tab.glassFill = nil }
        let changed = tab.glassOn != on
        tab.glassOn = on
        // Written every time, not only on change: a tab that slept has a new web view, and a page that moved to
        // another web process (a cross-site redirect, as when Gmail opens) starts over with its own white background.
        tab.webView.setValue(!on, forKey: "drawsBackground")
        tab.webView.underPageBackgroundColor = on ? .clear : nil
        if changed, !on { tab.refreshPageColor() }
    }

    /// A new page is about to be drawn in this tab: give it Glass Mode (or take it away) before its first frame.
    func lookCommitted(_ tab: Tab) {
        applyPageAppearance(to: tab)
        // A new page: the last page's colour no longer says anything about this one.
        if tab.glassOn { tab.glassPageColor = nil; tab.glassFill = nil }
        setGlass(LookMemory.shared.glass(tab.webView.url?.host), for: tab)
    }
    @ObservationIgnored private var appearanceObservation: NSKeyValueObservation?

    /// What the glass actually shows. Never writes back to the user's glassOpacity.
    var effectiveOpacity: Double {
        if isFullScreen { return 1 }
        if tourPlaying { return max(glassOpacity, 0.5) }       // the tour is there to be read
        return introPlaying ? 0 : max(currentSpace?.opacity ?? glassOpacity, 0.35 * nightFactor)
    }
    /// What tints the glass: the space's own colour if it has one, else the page's.
    var tintSource: NSColor? { currentSpace?.color ?? (pageTintEnabled ? selected?.pageColor : nil) }
    /// The colour the glass is filled with (page background when enabled).
    var glassColor: NSColor {
        GlassColor.base(page: tintSource, night: nightFactor, dark: systemDark, chosen: currentSpace?.color != nil)
    }
    /// A light wash of that colour on the glass itself, so even 0% opacity carries the hue.
    var glassTint: NSColor? {
        tintSource != nil || nightFactor > 0.01 || systemDark
            ? glassColor.withAlphaComponent(systemDark && currentSpace?.color != nil ? 0.55 : 0.35) : nil
    }
    /// Dark page backgrounds get light sidebar text.
    var glassIsDark: Bool { GlassColor.luminance(glassColor) < 0.4 }

    // Ask-the-page panel.
    var askOpen = false
    /// Settings → Agents: the control port runs only while this is on (off by default).
    var agentControlEnabled: Bool = UserDefaults.standard.bool(forKey: "agentControlEnabled") {
        didSet {
            UserDefaults.standard.set(agentControlEnabled, forKey: "agentControlEnabled")
            if agentControlEnabled { ControlServer.shared.start(model: self) } else { ControlServer.shared.stop() }
        }
    }
    /// Second switch: lets an agent run its own JavaScript in pages (/eval).
    var agentEvalEnabled: Bool = UserDefaults.standard.bool(forKey: "agentEvalEnabled") {
        didSet { UserDefaults.standard.set(agentEvalEnabled, forKey: "agentEvalEnabled") }
    }
    /// First-run welcome sheet.
    var onboardingOpen = false
    /// The intro is on: the page area stays empty and the glass fully clear, only the welcome lines show.
    var introPlaying = false
    var tourPlaying = false

    /// First launch: the sunrise intro, then the setup sheet. Called once, when the window exists.
    func welcomeIfNew(_ window: NSWindow) {
        guard !UserDefaults.standard.bool(forKey: "onboarded") else { return }
        if Intro.seen { onboardingOpen = true } else { welcome(window) }
    }

    /// Intro, then setup (also Settings → Show Welcome Again).
    func welcome(_ window: NSWindow?) {
        guard let window, !introPlaying else { onboardingOpen = true; return }
        introPlaying = true
        window.alphaValue = 0                      // nothing of Cam shows before the sunrise
        window.makeKeyAndOrderFront(nil)
        // The intro's coordinates are bottom-left based, `pageArea` counts from the top.
        var words = pageArea(of: window)
        words.origin.y = window.frame.height - words.maxY
        Intro.shared.play(over: window, words: words, covered: { window.alphaValue = 1 }) { [weak self] skipAll in
            let setup = { [weak self] in
                Motion.run(.smooth(duration: 0.5)) { self?.introPlaying = false }
                self?.onboardingOpen = true
            }
            if skipAll { setup() } else { self?.playTour(in: window, then: setup) }
        }
    }

    /// Help → Take the Tour.
    func takeTour() {
        guard let window = WindowConfigurator.lights.window, !introPlaying, window.attachedSheet == nil else { return }
        window.makeKeyAndOrderFront(nil)
        Motion.run(Motion.fade) { introPlaying = true }
        playTour(in: window) { [weak self] in Motion.run(.smooth(duration: 0.5)) { self?.introPlaying = false } }
    }

    private func playTour(in window: NSWindow, then done: @escaping () -> Void) {
        tourPlaying = true
        Tour.shared.play(over: window, dark: glassIsDark, page: { [weak self] in self?.pageArea(of: window) ?? window.frame }) { [weak self] in
            self?.tourPlaying = false
            done()
        }
    }

    /// The page's rounded rectangle in the window, y down.
    private func pageArea(of window: NSWindow) -> NSRect {
        TourAnchors.page ?? NSRect(origin: .zero, size: window.frame.size)
    }
    var onboardingStep = 0
    var askQuestion = ""
    var askAnswer = ""
    var askBusy = false
    var askFocusRequest = 0

    @ObservationIgnored let configuration: WKWebViewConfiguration
    @ObservationIgnored private lazy var uiDelegate = PopupDelegate(model: self)
    @ObservationIgnored private lazy var loginHandler = LoginMessageHandler(model: self)
    @ObservationIgnored private lazy var navHandler = NavigationHandler(model: self)
    /// Private tabs share one in-memory data store (cookies, cache, storage), gone when Cam quits.
    @ObservationIgnored lazy var privateConfiguration: WKWebViewConfiguration = {
        let c = configuration.copy() as! WKWebViewConfiguration
        c.websiteDataStore = .nonPersistent()
        c.webExtensionController = nil                     // extensions never run in private tabs
        return c
    }()

    func newPrivateTab() {
        newTab(isPrivate: true)
        focusAddressRequest += 1
    }
    @ObservationIgnored private lazy var notificationBridge = NotificationBridge(model: self)
    @ObservationIgnored private lazy var mediaHandler = MediaHandler(model: self)
    @ObservationIgnored private lazy var hideHandler = HideHandler(model: self)
    @ObservationIgnored private lazy var lookHandler = LookMessageHandler(model: self)

    init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()          // logins/cookies persist
        // Without "Safari" in the UA some sites serve a degraded page.
        config.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15"
        config.preferences.isElementFullscreenEnabled = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = false   // pop-ups only after a click
        // Picture in Picture is off for apps embedding WebKit unless this preference is on (Safari
        // turns it on too). It's not public API, so only set it if this WebKit has it.
        if config.preferences.responds(to: NSSelectorFromString("_setAllowsPictureInPictureMediaPlayback:")) {
            config.preferences.setValue(true, forKey: "allowsPictureInPictureMediaPlayback")
        }
        // Browser extensions (WebKit's Web Extension engine). Private tabs get a copy without it.
        config.webExtensionController = ExtensionManager.shared.controller
        configuration = config
        Login.install(on: config.userContentController, handler: loginHandler)
        config.userContentController.add(notificationBridge, name: "camNotify")   // page world
        config.userContentController.add(mediaHandler, contentWorld: Login.world, name: "camMedia")
        config.userContentController.add(hideHandler, contentWorld: Login.world, name: "camHide")
        config.userContentController.add(lookHandler, contentWorld: Login.world, name: "camLook")
        config.userContentController.addUserScript(Login.userScript)
        buddy.model = self
        race.model = self
        if !restoreSession() { newTab(space: spaceID) }
        applyAdBlock()
        // Every 15 s: save the session; put long-unseen tabs to sleep.
        Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.housekeeping() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveSession() }
        }
        // NSApp doesn't exist yet while the App struct is being created: hook up on the next runloop turn.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let app = NSApp else { return }
                let wasDark = self.systemDark
                self.systemDark = app.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                if self.systemDark == wasDark { self.applyDarkPages() }       // didSet already did it when the value changed
                self.appearanceObservation = app.observe(\.effectiveAppearance) { [weak self] app, _ in
                    Task { @MainActor in
                        self?.systemDark = app.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                    }
                }
            }
        }
    }

    // MARK: agent (Claude driving Cam through the control port)

    var agentActive = false
    /// Where Claude is acting, in the selected page's viewport CSS pixels.
    var agentPoint: CGPoint?
    var agentAction = ""
    var agentLastClick = Date.distantPast
    @ObservationIgnored private var agentLastActivity = Date.distantPast

    /// Every control-port action lights the edges; they fade after a few quiet seconds.
    func agentPing(_ action: String) {
        agentActive = true
        if !action.isEmpty { agentAction = action }
        agentLastActivity = Date()
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            if Date().timeIntervalSince(agentLastActivity) >= 3.9 {
                agentActive = false
                agentPoint = nil
                agentAction = ""
            }
        }
    }

    func agentMove(to point: CGPoint, action: String) {
        agentPing(action)
        agentPoint = point
    }

    func agentClicked() { agentLastClick = Date() }

    // MARK: password vault

    /// Saved logins for the selected page (only while a login form is visible).
    var loginMatches: [LoginEntry] {
        guard TabSettings.shared.offerToFillPasswords, let tab = selected, tab.loginFormPresent else { return [] }
        _ = Vault.shared.count
        return Vault.shared.matches(for: tab.url)
    }

    /// Touch ID, then fill — re-checking the site right before filling.
    func fill(_ entry: LoginEntry) async {
        guard let tab = selected else { return }
        let site = tab.url?.host.map(Vault.site)
        guard !tabs.contains(where: { $0.agentScriptedSinceNav && $0.url?.host.map(Vault.site) == site }) else {
            showToast(L("An agent ran scripts on this page. Reload it to fill passwords."))
            return
        }
        guard !tab.webView.isLoading else { return }
        guard tab.isPrivate || Vault.confirmExtensions(ExtensionManager.shared.namesWithAccess(to: tab.webView.url), site: site ?? "") else { return }
        guard await Vault.shared.authenticate(reason: L("Fill the saved password for \(entry.host)")) else { return }
        guard !tab.webView.isLoading, !tab.agentScriptedSinceNav,
              let s = Vault.eligible(tab.webView.url), Vault.site(entry.host) == s else { return }
        // The page itself re-checks where it is (location), so a stale/pending URL can't redirect the fill.
        let r = try? await tab.webView.callAsyncJavaScript(Login.fillJS,
            arguments: ["username": entry.username, "password": entry.password, "site": s],
            in: nil, contentWorld: Login.world)
        if let d = r as? [String: Any], d["pass"] as? Bool == true || d["user"] as? Bool == true {
            tab.vaultFilledSinceNav = true
        }
    }

    func savePending(_ tab: Tab) {
        guard let p = tab.pendingSave else { return }
        Vault.shared.upsert(url: p.url, username: p.username, password: p.password)
        tab.pendingSave = nil
    }

    /// Asks the AI about the selected page; shows the answer in the panel too.
    @discardableResult
    func ask(_ question: String) async -> String {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !askBusy else { return askAnswer }
        askOpen = true
        askQuestion = q
        askBusy = true
        askAnswer = ""
        defer { askBusy = false }
        guard let tab = selected else { return askAnswer }
        // No page open (start page): a plain question, nothing from a page is sent.
        guard tab.url != nil else {
            do {
                askAnswer = try await AI.complete(AIRequest(
                    system: "You are Spark, a friendly helper built into the Cam browser. Answer briefly and concretely in short markdown.",
                    prompt: q, tier: .smart))
            } catch {
                askAnswer = "⚠️ " + error.localizedDescription
            }
            return askAnswer
        }
        guard !tab.isPrivate else {
            askAnswer = L("Spark is off in private tabs: nothing from them is sent to an AI.")
            return askAnswer
        }
        let text = (try? await tab.webView.callAsyncJavaScript(
            "return document.body ? document.body.innerText : ''", arguments: [:], contentWorld: .defaultClient)) as? String ?? ""
        do {
            askAnswer = try await AskEngine.ask(question: q, title: tab.title,
                                                url: tab.url?.absoluteString ?? "", pageText: text)
        } catch {
            askAnswer = "⚠️ " + error.localizedDescription
        }
        return askAnswer
    }

    var selected: Tab? { tabs.first { $0.id == selectedID } ?? tabs.first { $0.spaceID == spaceID } ?? tabs.first }

    @discardableResult
    func newTab(url: URL? = nil, configuration: WKWebViewConfiguration? = nil, select: Bool = true,
                isPrivate: Bool = false, space: UUID? = nil, after opener: Tab? = nil) -> Tab {
        let sid = space ?? opener?.spaceID ?? spaceID
        let isolated = !isPrivate && spaces.first { $0.id == sid }?.isolated == true
        let tab = Tab(configuration: configuration ?? (isPrivate ? privateConfiguration : self.configuration(forSpace: sid)),
                      isPrivate: isPrivate, space: sid, isolated: isolated)
        wire(tab)
        // Right after the tab it came from, when that is an ordinary tab of the same space; else at the end.
        let anchor = opener ?? tabs.first { $0.id == selectedID }
        let insertAt = anchor.flatMap { a in a.spaceID == sid && !a.pinned ? tabs.firstIndex { $0.id == a.id } : nil }
            .map { $0 + 1 } ?? tabs.count
        Motion.run(Motion.snappy) {
            tabs.insert(tab, at: insertAt)
            if select { selectedID = tab.id }
        }
        if !tab.noExtensions { ExtensionManager.shared.tabOpened(tab) }
        if let url { tab.load(url) }
        else if !isPrivate, let home = StartPageSettings.shared.newTabTarget { tab.load(home) }
        return tab
    }

    func wire(_ tab: Tab) {
        applyPageAppearance(to: tab)
        tab.uiDelegate = uiDelegate
        tab.navigationDelegate = navHandler
        tab.onTitleChange = { [weak self] in self?.updateDockBadge() }
        tab.onURLChange = { [weak self, weak tab] u in
            guard let self, let tab, self.selected?.id == tab.id else { return }
            self.race.pageChanged(u)
        }
        tab.onPageLoaded = { [weak self] t in
            // Belt and braces: when the visible page finishes loading, the address bar shows it.
            if let self, self.selected?.id == t.id { self.syncAddressBar(to: t.url) }
            guard !t.isPrivate else { return }
            self?.history.record(url: t.url, title: t.title)
            self?.scheduleSessionSave()
        }
    }

    // MARK: session restore & sleeping tabs

    private static let sessionKey = "session"
    @ObservationIgnored private var sessionDirty = false
    @ObservationIgnored private var sessionSaveTask: Task<Void, Never>?

    /// Saves half a second after the last change (opening/closing/switching tabs, a page loading),
    /// so even a crash or force-quit keeps your tabs. Coalesces bursts into one write.
    func scheduleSessionSave() {
        sessionDirty = true
        sessionSaveTask?.cancel()
        sessionSaveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            saveSession()
        }
    }

    func saveSession() {
        // Every value is a string, so an older Cam can still read the tab list.
        var sel = 0
        var list: [[String: String]] = []
        for t in tabs where !t.isPrivate {
            guard let u = (t.url ?? t.pinnedURL)?.absoluteString else { continue }
            if t.id == selectedID { sel = list.count }
            var d = ["url": u, "title": t.title, "space": t.spaceID.uuidString,
                     "seen": String(Int(t.lastActive.timeIntervalSince1970))]
            if t.pinned {
                d["pinned"] = "1"
                d["home"] = t.pinnedURL?.absoluteString ?? u
                if let pt = t.pinnedTitle { d["homeTitle"] = pt }
            }
            if let f = t.folderID { d["folder"] = f.uuidString }
            if lastSelectedInSpace[t.spaceID] == t.id { d["last"] = "1" }
            list.append(d)
        }
        UserDefaults.standard.set(["tabs": list, "selected": sel, "space": spaceID.uuidString,
                                   "spaces": spaces.map(\.stored), "folders": folders.map(\.stored)],
                                  forKey: Self.sessionKey)
        sessionDirty = false
    }

    /// Restores last session's spaces and tabs asleep; only the selected one loads.
    private func restoreSession() -> Bool {
        let d = UserDefaults.standard.dictionary(forKey: Self.sessionKey) ?? [:]
        spaces = (d["spaces"] as? [[String: String]] ?? []).compactMap(Space.init(stored:))
        if spaces.isEmpty { spaces = [Space(name: L("Home"), symbol: "house.fill")] }      // first run, or an older Cam's session
        folders = (d["folders"] as? [[String: String]] ?? []).compactMap(TabFolder.init(stored:))
            .filter { f in spaces.contains { $0.id == f.spaceID } }
        spaceID = (d["space"] as? String).flatMap(UUID.init(uuidString:)).flatMap { id in spaces.first { $0.id == id }?.id } ?? spaces[0].id
        guard let list = d["tabs"] as? [[String: String]], !list.isEmpty else { return false }
        var restored: [Tab] = []
        for item in list {
            guard let s = item["url"], let u = URL(string: s) else { continue }
            let sid = item["space"].flatMap(UUID.init(uuidString:)).flatMap { id in spaces.first { $0.id == id }?.id } ?? spaces[0].id
            let tab = Tab(configuration: configuration(forSpace: sid), restoring: u, title: item["title"], space: sid,
                          isolated: spaces.first { $0.id == sid }?.isolated == true)
            if item["pinned"] == "1" {
                tab.pinned = true
                tab.pinnedURL = item["home"].flatMap(URL.init(string:)) ?? u
                tab.pinnedTitle = item["homeTitle"]
                tab.folderID = item["folder"].flatMap(UUID.init(uuidString:)).flatMap { id in folders.first { $0.id == id && $0.spaceID == sid }?.id }
            }
            if let seen = item["seen"].flatMap(Double.init) { tab.lastActive = Date(timeIntervalSince1970: seen) }
            if item["last"] == "1" { lastSelectedInSpace[sid] = tab.id }
            wire(tab)
            restored.append(tab)
        }
        guard !restored.isEmpty else { return false }
        tabs = restored
        let saved = (d["selected"] as? Int) ?? (d["selected"] as? String).flatMap(Int.init) ?? 0
        let sel = tabs[min(max(0, saved), tabs.count - 1)]
        // The window opens on the space it was in; if that space has no tab left, on the selected tab's.
        if let here = tabs.first(where: { $0.id == sel.id && $0.spaceID == spaceID })
            ?? lastSelectedInSpace[spaceID].flatMap({ id in tabs.first { $0.id == id } })
            ?? tabs.first(where: { $0.spaceID == spaceID }) {
            selectedID = here.id
        } else {
            selectedID = sel.id
        }
        return true
    }

    private var housekeepingTick = 0
    private func housekeeping() {
        if sessionDirty { saveSession() }
        if !usageOpen { sampleUsage() }        // sidebar total + runaway-tab check (a few syscalls)
        housekeepingTick += 1
        guard housekeepingTick % 4 == 0 else { return }      // once a minute
        let cutoff = Date().addingTimeInterval(-10 * 60)     // unseen for 10 minutes
        let notifying = Set(SitePermissions.notifications.filter { $0.value == "granted" }.keys)
        archiveOldTabs()
        let shown = shownIDs
        for tab in tabs where !shown.contains(tab.id) && !tab.isAsleep && tab.url != nil && tab.lastActive < cutoff {
            // Sites allowed to notify (WhatsApp, Gmail…) must stay awake or they can't.
            if let h = tab.url?.host, notifying.contains(h) { continue }
            // Never put a tab playing sound/video to sleep.
            tab.webView.requestMediaPlaybackState { state in
                MainActor.assumeIsolated {
                    if state == .none || state == .paused { tab.sleep() }
                }
            }
        }
    }

    // MARK: find in page & zoom

    func find(backwards: Bool = false) {
        guard let w = selected?.webView, !findText.isEmpty else { findNotFound = false; return }
        findPage = w
        let cfg = WKFindConfiguration()
        cfg.backwards = backwards
        cfg.wraps = true
        cfg.caseSensitive = false
        w.find(findText, configuration: cfg) { [weak self] result in
            MainActor.assumeIsolated { self?.findNotFound = !result.matchFound }
        }
    }

    /// The bar closed: the match loses its highlight and the keyboard goes back to the page.
    private func endFind() {
        findNotFound = false
        findPage?.evaluateJavaScript("window.getSelection().removeAllRanges()", in: nil, in: .defaultClient)
        findPage = nil
        focusPage()
    }

    /// Puts the keyboard in the page, so Space and the arrows scroll it. A page that was just chosen
    /// reaches the window a moment later, hence the few tries.
    func focusPage(tries: Int = 8) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let t = self.selected, t.url != nil, !self.bar.open, !self.findOpen, !self.addressEditing else { return }
                guard let w = t.webView.window else { if tries > 0 { self.focusPage(tries: tries - 1) }; return }
                guard w.attachedSheet == nil, self.peek == nil else { return }
                if let v = w.firstResponder as? NSView, v.isDescendant(of: t.webView) { return }
                w.makeFirstResponder(t.webView)
            }
        }
    }

    func zoom(_ delta: Double?) {
        guard let w = selected?.webView else { return }
        let steps: [Double] = [0.5, 0.67, 0.75, 0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2, 2.5, 3]
        let cur = w.pageZoom
        let next: Double
        if let delta {
            next = delta > 0 ? (steps.first { $0 > cur + 0.001 } ?? 3) : (steps.last { $0 < cur - 0.001 } ?? 0.5)
        } else {
            next = 1
        }
        w.pageZoom = next
        showToast("%\(Int((next * 100).rounded()))")
    }

    func showToast(_ text: String, seconds: Double = 1.2) {
        toastID += 1
        let id = toastID
        toast = text
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            if toastID == id { toast = nil }
        }
    }

    func close(_ tab: Tab) {
        guard let i = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        endSplit(containing: tab)
        let wasSelected = selectedID == tab.id
        let order = orderedTabs(in: tab.spaceID)
        let at = order.firstIndex { $0.id == tab.id }
        if tab.pinned {
            // A pinned tab doesn't go away: it goes home, and you go back to where you were.
            tab.resetToPinned()
            guard wasSelected else { return }
            if let back = order.filter({ $0.id != tab.id && !$0.isAsleep }).max(by: { $0.lastActive < $1.lastActive })
                ?? order.first(where: { $0.id != tab.id && !$0.pinned }) {
                Motion.run(Motion.snappy) { selectedID = back.id }
            } else {
                newTab(space: tab.spaceID)
                focusAddressRequest += 1
            }
            return
        }
        rememberClosed(tab, at: i)
        if !tab.noExtensions { ExtensionManager.shared.tabClosed(tab) }
        tab.retire()
        Motion.run(Motion.snappy) { tabs.remove(at: i) }
        updateDockBadge()
        guard wasSelected || selected == nil else { return }
        // The tab that takes its place: the next ordinary tab, else the one before, else the last one you used.
        let rest = order.filter { $0.id != tab.id }
        let open = rest.filter { !$0.pinned }
        if let at, let next = order[(at + 1)...].first(where: { !$0.pinned }) ?? open.last
            ?? rest.filter({ !$0.isAsleep }).max(by: { $0.lastActive < $1.lastActive }) {
            Motion.run(Motion.snappy) { selectedID = next.id }
        } else {
            newTab(space: tab.spaceID)
            focusAddressRequest += 1
        }
    }

    func closeSelected() {
        if peek != nil { closePeek(); return }
        if let s = selected { close(s) }
    }

    func select(offset: Int) {
        let order = orderedTabs(in: spaceID)
        guard let s = selected, let i = order.firstIndex(where: { $0.id == s.id }) else { return }
        Motion.run(Motion.snappy) { selectedID = order[(i + offset + order.count) % order.count].id }
    }

    func select(index: Int) {
        let order = orderedTabs(in: spaceID)
        guard order.indices.contains(index) else { return }
        Motion.run(Motion.snappy) { selectedID = order[index].id }
    }

    /// What the user typed in the address bar → load it in the current tab.
    func submit(_ input: String) {
        guard let url = AddressResolver.url(for: input) else { return }
        if let tab = selected { tab.load(url) } else { newTab(url: url) }
    }
}

/// target=_blank links and window.open() → open as a new tab.
final class PopupDelegate: NSObject, WKUIDelegate {
    weak var model: BrowserModel?
    init(model: BrowserModel) { self.model = model }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        MainActor.assumeIsolated { () -> WKWebView? in
            // WebKit loads the request into the view we return (same configuration as the opener).
            let opener = model?.tab(for: webView)
            if let model, model.peek?.id == opener?.id, opener != nil { model.keepPeek() }   // a peek that opens windows becomes a tab
            return model?.newTab(configuration: configuration, isPrivate: opener?.isPrivate ?? false, after: opener).webView
        }
    }
}
