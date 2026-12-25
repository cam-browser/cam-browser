# Cam — a Liquid Glass browser for macOS

Cam is a small native macOS browser: SwiftUI + WebKit (`WKWebView`), a clear Liquid Glass window,
vertical or horizontal tabs, privacy shield, password vault, and AI features ("Spark", the
mascot) that work with the AI provider the user chooses. A loopback control port + MCP server let an
AI agent drive the browser.

## Build & run

- macOS 26+, Swift 6 toolchain. Xcode is **not** required: Command Line Tools + SwiftPM are enough.
- `./build.sh` → `swift build -c release`, assembles `build/Cam.app` (Info.plist written inline, icon,
  MCP server, localizations), signs ad-hoc (or with `CAM_SIGN_IDENTITY`). It installs nothing.
- `./make-dmg.sh` → `build/Cam-<version>.dmg` and `build/Cam.dmg` + `.sha256` files (plain by default; with `CAM_SIGN_IDENTITY` = a Developer ID Application certificate and `CAM_NOTARY_PROFILE` = a `notarytool store-credentials` profile, the app and the image are notarized and stapled: releases are made this way). Upload all four to a GitHub release.
  **Every release keeps the sunrise window** (the maintainer's standing wish): the script fails instead of making a plain grey image, and checks the finished file. Don't work around it with `CAM_PLAIN_DMG=1` for a release; open the DMG and look before publishing.
  The window's look (picture `icon/dmg-background.tiff`, drawn by `icon/MakeDMGBackground.swift`; icon positions in the script) is set by Finder over AppleScript: the first run asks to control Finder, without it the image is plain.
- `install.sh` (users: `curl -fsSL …/install.sh | bash`) downloads `releases/latest/download/Cam.dmg`, verifies the checksum, replaces only an app whose bundle id is `app.cam.browser`. Test with `CAM_INSTALL_BASE` (local server) and `CAM_INSTALL_DIR` (temp folder).
- The repository is `cam-browser/cam-browser`; a fork changes it in `AppIdentity.githubRepo`, `install.sh` and README.
- Release: bump `CAM_VERSION`, update CHANGELOG, `CAM_VERSION=x.y.z ./make-dmg.sh`. Releases are immutable on GitHub: create the release as a **draft**, upload the two DMGs and their `.sha256` files, check them, then publish. A published release can't be fixed; a mistake means a new version.
- Release builds use `-Osize` (Package.swift): the app is about 3.8 MB since 0.2.0 (`du -sh build/Cam.app`). README, benchmarks and the website quote the size; measure before changing it.
- Debug builds only (`swift build -c debug`): `CAM_EXPORT_DIR=<folder> Cam.app/Contents/MacOS/Cam` (from a bundle) draws the interface pieces alone, 4x, on a clear background (`ExportElements.swift`) for videos and the website. `ImageRenderer` can't draw AppKit-backed parts (`.contextMenu`, `Menu`, `TextField`, glass), so each row has a plain `…Label` view that the real row wraps.
- Run: `open build/Cam.app`. `.build/` and `build/` are generated; safe to delete.
- Data: `~/Library/Application Support/Cam Browser/` (history, bookmarks, magnet, vault.bin, control.json),
  UserDefaults domain `app.cam.browser`, Keychain items prefixed `Cam Browser`.

## Hard constraints (learned the hard way)

- **No `@State` / SwiftUI macros**: the `SwiftUIMacros` plugin ships only with Xcode. View state
  lives on the `@Observable` model (`BrowserModel`, `Tab`). `@Observable`, `@FocusState`,
  `@Namespace`, `@Bindable`, `phaseAnimator` all work.
- **Swift 5 language mode** (`Package.swift`), types are `@MainActor`; delegate/KVO callbacks hop
  with `Task { @MainActor in … }` or `MainActor.assumeIsolated`.
- **`NSApp` is nil while `CamApp.init` runs** (the model is created there). Anything touching
  `NSApp` goes in `DispatchQueue.main.async` — this crashed the app once.
- **Never animate per frame in SwiftUI** (`TimelineView(.animation)` + blur took 97 % CPU). Use
  Core Animation layers (see `GlowView`), `drawingGroup()`, or one-shot `phaseAnimator`.
  Measure: `ps -o %cpu= -p <pid>` idle should be ~0 %.
- All AI goes through `AI.complete(AIRequest)` (`AI.swift`); never call a provider directly. Page/clip
  text is always untrusted data in `input`, tagged (`<page>`, `<clip>`), and the system prompt says so.
  Claude Code CLI backend: `claude -p` denies tools unless pre-approved, so `--allowedTools` must match `--tools`.
- Features must degrade by provider capability (`AI.canSearchWeb`, `AICapabilities.inputBudget`): hide or
  disable, don't fail. Apple's on-device model has a small context (`SystemLanguageModel.contextSize`).
- Address bar: never decide "the user is typing" from focus (macOS auto-focuses the first text field
  of a new window). Use `syncAddressBar(to:)`: it replaces the text unless it differs from
  `addressSynced` (= the user typed). At launch focus goes back to the page.
- No SwiftUI `.shadow` / `.clipShape` on the page-sized web area: they force an offscreen pass every
  frame of window animations (Stage Manager). The web view is rounded by its layer
  (`WebViewHost.cornerRadius`).
- WebKit only routes real input to the **key window**: automation brings Cam to the front.
- **The UI is English only.** Plain `String`s (alerts, ternaries, model values) go through `L("…")`,
  which wraps `String(localized:)`, so translations can be added later as `<lang>.lproj` files
  without touching call sites. AI prompts ask for English replies.
- All page user-scripts are installed in one place, `BrowserModel.installUserScripts()` —
  WebKit can only remove *all* scripts, so never add/remove scripts anywhere else.

## Files (`Sources/Cam/`)

| File | What |
|---|---|
| `CamApp.swift` | App entry, single `Window`, menus & shortcuts (⌘T ⌘W ⌘L ⌘J ⌘S ⌘D ⌘F ⌘G ⌘+/−/0 ⌘1–9, ⌥⇧⌘V paste and match style, ⌘⇧M magnet, ⌘⇧B buddy, ⌘⇧R race; menu Spaces: ⌃1–9, ⌥⌘←/→, ⌥⌘P pin; Navigate: ⌥⌘R reader, ⌃⇧= split, ⌥⇧⌘H hide element, ⌃Tab last tab; View: ⌥⌘G Glass Mode) |
| `BrowserModel.swift` | `Tab` (one `WKWebView`, KVO mirror, **sleep/wake**; `spaceID`, `pinned`/`pinnedURL`/`pinnedTitle`, `folderID`, `isolated`) and `BrowserModel` (**`tabs` is every tab of every space in one flat array**, in sidebar order; session restore, glass/night/dark settings, agent state, vault glue, find, zoom, housekeeping timer). `selected` falls back to a tab of the current space. `close` sends a pinned tab home instead of removing it. Session = `["tabs": […all strings…], "selected", "space", "spaces", "folders"]`: an older Cam still reads the tab list, an older session becomes the "Home" space |
| `Spaces.swift` | **Spaces** (`Space`: name, SF Symbol or emoji, optional glass colour/clarity, `isolated` = own `WKWebsiteDataStore(forIdentifier: space.id)` via `configuration(forSpace:)`, no extensions there: `Tab.noExtensions`), **folders** of pinned tabs (`TabFolder`), `orderedTabs(in:)` (pinned, folders, open: the order ⌘1–9 and next/previous use), `tab(for: webView)` (**look tabs up with this, never `tabs.first { $0.webView === … }`: a Peek isn't in `tabs`**), switching, the editor sheet (`SpaceDraft`), moving tabs between spaces (a tab that changes data store is replaced by a sleeping copy), pin/unpin. Views: `SpaceHeader`, `SpaceDock` (vertical), `SpaceMenuButton`, `HFolderPill` (horizontal), `FolderRow` |
| `CommandBar.swift` | **Command bar** (⌘T, `newTabCommand()`; `TabSettings.commandBar` off = old new-tab page): `refreshBar()` builds `BarRow`s when the text changes or suggestions arrive (never in `body`): the typed address/search, open tabs of every space, `barActions()`, favorites/history/engine suggestions from its own `Suggester`, "Ask Spark". `SiteSearch` = name + Tab searches a site. `forSplit` opens the choice beside the page. New command → add it to `barActions()` |
| `Split.swift` | **Split View** (`splits: [SplitPair]`, not saved; `SplitArea` draws two `WebViewHost`s and the handle; a click in the other pane selects it via `CamWebView.mouseDown` → `paneClicked`; the partner is kept awake) and **Peek** (`model.peek`, a `Tab` outside `tabs`, private if its opener is; Esc through `PeekKeys` local monitor; `keepPeek` makes it a tab; ✨ = `summarizePeek`). ⇧-click and ⌥-click are caught in `NavigationHandler` |
| `Archive.swift` | **Tab archive** (`ArchiveStore`, `archive.json`, `afterHours` 0 = never; `archiveOldTabs()` once a minute from `housekeeping`: never pinned, private, playing, selected or split tabs) and **Tidy Tabs** (`Tidy`: titles + hosts → "Name: 1, 4" lines from the fast model, parsed defensively; falls back to grouping by site) |
| `Tools.swift` | `TabSettings` (command bar on ⌘T, auto PiP, light/dark), Copy Link, Reload Without Cache, Clear Cookies for This Site, Capture Page (clipboard), **Reader** (`Reader.js`: the article cloned without scripts/attributes into a closed shadow root over the page), automatic Picture in Picture on leaving a playing tab (a real ⌥⇧O key event, see `Media.swift`; back on the tab `__camPiPBack`), `NowPlayingCard`, ⌃Tab (`selectLastUsed`) |
| `Hide.swift` | **Hide an Element**: pick mode in Cam's script world (outline, click, Esc), selector built from id/classes/`nth-of-type`, stored per site in `hidden-elements.json` (`HiddenElements`), re-applied by a user script from `installUserScripts()`. The site is taken from the tab's address, never from the page; nothing is saved from private tabs |
| `ExportElements.swift` | Debug builds only: renders the interface pieces to PNG (see Build & run) |
| `Hover.swift` | `hoverLight` (what is under the pointer lights up) and `fieldClick` (a whole text field takes the click, I-beam, first click selects all; leave room for a trailing button) |
| `Views.swift` | Whole UI: sidebar (traffic-light gap, nav, address + history suggestions, ask panel, login strip, tab list, downloads, bottom buttons), web area, peek sidebar, full screen, panels, `BehindWindowBlur` (`NSGlassEffectView` `.clear`), `WindowConfigurator`. `WebViewHost.Holder`: when two hosts ask for one page (leaving Split View), the newest live one keeps it, and one that goes away hands it on |
| `AI.swift` | **Bring your own AI**: `AIProvider` protocol + `AppleProvider` (FoundationModels), `AnthropicProvider` (Messages API, web search tool), `OpenAICompatibleProvider` (OpenAI itself and OpenRouter web search through `/responses`, everyone else `/chat/completions`; `openAIModels` = the models offered, check OpenAI's deprecations page before a release, http only for localhost), `ClaudeCLIProvider`; `AISettings` (choice, model ids, keys in Keychain) |
| `AppIdentity.swift` | Support folder name, Keychain prefix, control port, MCP name — change these when forking |
| `Settings.swift` | Settings window (⌘,): General, AI, Agents (MCP snippet), Import |
| `Intro.swift` | **First-launch intro** (plays once, `introSeen`): the icon's Sunrise sea drawn full screen part by part on a transparent borderless window above everything, then fully clear so Cam's own empty glass window shows, then inside it (glass at 0%) "welcome to / cam browser. / cam means “glass” in Turkish." (JetBrains Mono + Space Mono from `Resources/Fonts`), then the tour, then setup. All Core Animation scheduled in `IntroView.start()` (times in `At`); click/any key goes to the tour, Esc to setup, leaving the app ends it, Reduce Motion only fades. `BrowserModel.introPlaying` keeps the page area empty and the glass at 0 meanwhile; the main window stays key. Geometry is flipped on `stage`, not on the view's own layer (AppKit resets that one) |
| `Tour.swift` | **Feature tour** after the welcome lines (also Help → Take the Tour): 19 `TourCard`s on a child window over the main one, Core Animation loops drawn by `TourArt`, orange ring around the real control (`.tourAnchor(…)` in Views records frames), 7 s each (more for `seconds`), click/arrows/space/Esc, pressing the shown shortcut advances. Runs on the glass at ≥50% (`tourPlaying`); ink follows `glassIsDark` (`TourInk`). New feature → add a card |
| `Permissions.swift` | Last setup step: notifications, camera, microphone, Downloads, Notes; each asks with macOS's own dialog, one after another on request. Never ask without a click |
| `Onboarding.swift` | First-run sheet (4 steps): tab layout, AI provider, import + default browser, permissions |
| `Extensions.swift` | **Web extensions** via `WKWebExtensionController` (set on the shared `WKWebViewConfiguration`; private tabs get a copy without it). `ExtensionManager` (install with a permission summary, `extensions.json`, copies of Chrome-family extension folders in `Extensions/`, Safari `.appex` bundles found with `pluginkit` used in place), `ExtTab`/`ExtWindow` adapters, toolbar `ExtensionButtons` (popover anchored via `buttonFrames`), Settings → Extensions. BrowserModel calls `tabOpened/tabClosed/tabActivated/tabChanged` |
| `StartPage.swift` | New-tab **start page** (native SwiftUI): greeting, search + Ask Spark, Favorites (drag to reorder, + to add), Frequently visited (right-click Remove), import card for new users, Customize popover (sections, background: Glass/Sunrise/Mountain/Dusk/Photo). `StartPageSettings` also holds Settings → General → New tabs open with (start page / blank / website) |
| `UpdateChecker.swift` | Once-a-day check of GitHub's latest release (`AppIdentity.githubRepo`); notify only, offers the install command / release page; Cam menu → Check for Updates… |
| `Importers.swift` | Bookmarks and history from Safari, Chrome, Dia, Helium, Brave, Edge, Opera, Vivaldi, Chromium (most recently used profile), Firefox, Zen, and Netscape HTML files. `runWithFeedback` shows the result and the Full Disk Access route for Safari |
| `Features.swift` | `AskEngine` (Ask the page via `AI.complete`), `GlassColor` (page-bg tint, night amber, dark-mode darkening of the glass) |
| `PageLook.swift` | **Page looks**, in Cam's script world (`Login.world`), installed from `installUserScripts()`. `coreJS` = `__cam` colour engine (any CSS colour via a 1×1 canvas, OKLab, WCAG contrast, `fixInk` = nearest same-hue ink reaching a contrast). **Glass Mode** (`glassJS`, ⌥⌘G / address-bar cube / command bar, per registrable domain in `LookMemory.glassSites`, never saved from private tabs): the page sits straight on the window's glass (`drawsBackground` false, written on every commit: a new web view or web process starts opaque again), with a wash of the page's own tone (`GlassBacking`, `Tab.glassFill`). One top-down, resumable walk (5 ms slices for later content) turns every solid, image-less background into a pane by geometry: `page` clear, `wide`, `card` (edge light), `bar` and `float` frosted, `field`; surfaces far from the glass keep their tone; top-layer popovers, modal dialogs, photos, gradients and small coloured controls stay as drawn; a solid fixed layer under everything is the page background (Gmail), a painted one is a sheet backdrop. Styles go into constructed sheets (`adoptedStyleSheets`): strict CSP blocks injected `<style>`. Ink is fixed against the darkest/lightest the glass can be (`windowGlassRange`, from the user's glass setting; clearer glass = more wash), then `GlassCheck` snapshots the web view (in memory only; never private tabs, vault-filled pages or pages with a visible password field), measures each line's real contrast, re-inks failures, raises the wash if none works, and undoes inks that didn't help. Reads before writes; sheets rewritten only for new rules (a rewrite restyles the whole page). **Light/Dark**: pages get the Mac's appearance (`applyPageAppearance`), never the glass colour (that looped: dark page → dark window → page stays dark); `reloadPagesThatMissedTheSwitch` reloads pages that pick their theme at load (not mid-media, mid-typing or after a POST; one-theme hosts remembered two weeks). **Adaptive dark** (`darkJS`) is written but held back (`BrowserModel.adaptiveDarkShipped = false`); the old invert filter is gone |
| `AgentOverlay.swift` | Orange edge glow (Core Animation) + mascot **Spark** shown while an agent drives Cam |
| `Automation.swift` | Page map (`data-cam-ref`), real `NSEvent` clicks/keys/typing (`isTrusted == true`), wait |
| `ControlServer.swift` | HTTP control port `127.0.0.1:47810`, token auth, all routes |
| `Vault.swift` / `Login.swift` | Password vault (AES-GCM file + Keychain key, Touch ID), CSV import from Apple Passwords, login detection/fill/save in an isolated JS world. Detection: a visible, unfilled password field, or a username/e-mail field with a sign-in hint (`signsIn`); never an e-mail field alone |
| `AdBlock.swift` | `WKContentRuleList` ad/tracker blocking + YouTube ad skipper script |
| `Downloads.swift` | `WKDownload` → `~/Downloads`, progress list |
| `History.swift` | History JSON, address suggestions, most-visited tiles |
| `SearchSuggestions.swift` | `SearchEngine` (search + suggest URLs, all answer the same OpenSearch JSON), `SearchSettings`, `Suggester` (favorites + history at once, engine suggestions after 150 ms; rows computed on text change, never in `body`), `SuggestionList` shared by the address bar and start page. `maySend` decides what may leave the Mac; keep private tabs, URLs, paths and local hosts out |
| `Essentials.swift` | Reopen closed tab, tab reorder/context menu (`TabActions`), print, crashed-page recovery, clear browsing data, HTTP login sheet (`SiteLogin`, only for the page's own host, dismissed on tab switch), `Inspector`, `HistoryView` |
| `AddressResolver.swift` | Address vs search rule (localhost/IP → http, `node.js` → search) |
| `WebUI.swift` | `WKUIDelegate` jobs: file upload panel, alert/confirm/prompt sheets, camera/mic permission (per site, saved), `NotificationBridge` (page-world `Notification` shim → macOS Notification Center; click opens the tab) |
| `NativeMac.swift` | Dock menu (open tabs + New Tab), unread badges from titles ("(3) …", "Inbox (3)") on tabs and the Dock icon, `CamWebView` right-click items (open link in new tab, search selection in Cam, ask Spark about page/selection). `BrowserModel.current` = the model for AppKit callbacks |
| `Magnet.swift` / `MagnetViews.swift` | **Magnet**: collect text/images/links (right-click "Add to Magnet", ⌘⇧M, drag onto the panel or the 📎 button) into cards stored in `Application Support/Cam Browser/magnet/`; "More sources" (needs a provider with web search → JSON → ✨ cards); "Merge" with user-editable `MagnetTemplates` → Markdown note previewed in a sheet; save to Notes (AppleScript) or `.md`. Routes `/magnet`, `/magnet/add`, `/magnet/research`, `/magnet/merge` |
| `WatchBuddy.swift` | **Watch buddy** (⌘⇧B, menu Spark): while a video plays, one short comment ~every 55 s (fast model, no tools). YouTube captions are read from the player itself (turned on invisibly, a MutationObserver logs lines; caption files need a token now). 📎 saves the moment to the Magnet with a `&t=` link. Route `/buddy {on}` |
| `WikiRace.swift` / `FunViews.swift` | **Wikipedia race** (⌘⇧R): random start → famous target on English Wikipedia; you click in the tab, Spark races via the Wikipedia API (link lists + fast-model pick every 5 s, no web view). Routes `/race/start`, `/race`, `/race/giveup`. `FunViews` = buddy bubble (still Spark, `animated: false`) + race panel (`Text(timerInterval:)`) |
| `Bookmarks.swift` | **Favorites**: ⌘D / ★ in the address bar toggle, above the tabs as an icon grid (`FavoritesSection`, sidebar) or chips (`FavoritesBar`, top bar), both made of `FavoriteButton`; tab right-click or dropping a tab there adds it (`dropOnFavorites`), ★ matches first in address suggestions; `bookmarks.json`. **Default browser**: Info.plist registers http/https/cam + HTML docs, `AppDelegate.application(_:open:)` → `openExternal` (reuses an empty tab); settings button calls `NSWorkspace.setDefaultApplication` (macOS asks the user). `cam://open?url=…` works from Shortcuts. Routes `/bookmarks`, `/bookmark` |
| `CookieBanners.swift` / `Privacy.swift` | **Privacy shield** (each part has a settings toggle): cookie banners get "Reject" (known CMP selectors → generic reject/"No, thank you" text inside a cookie box → informational OK → else hide + restore scroll; never clicks Accept; runs 12 s after load in all frames, consent-platform iframes count as the box; result in `<html data-cam-cookie>`). Tracking params stripped before main-frame loads (`NavigationHandler`). GPC + DNT on every page. Notification prompts without a user gesture are silently answered "default". Trackers/session-replay/miners + third-party `ping` beacons blocked in `AdBlock` (bump `identifier` when rules change; GTM and bank fingerprinting deliberately not blocked) |
| `TabMemory.swift` | **Tab memory panel** (click "N tabs · X MB" in the sidebar corner): per-tab footprint + CPU from each tab's WebKit process (`_webProcessIdentifier` via KVC, guarded by `responds(to:)`; `proc_pid_rusage`), heaviest first, Sleep/Close. Sampled every 2 s only while open, else every 15 s in `housekeeping` for the total and the runaway-tab strip (background tab >60 % CPU twice → "Sleep"). WebKit already throttles background timers; Web Workers are what still burn CPU. Routes `/usage`, `/usage/panel`, `/usage/sleep {index}` |
| `TabLayout.swift` | **Tab layout** (settings picker, ⌥⌘T): vertical = sidebar (width drag handle on its edge, 190–420 pt, saved as `sidebarWidth`); horizontal = Safari-like top bar (`topBars`: nav · address · buttons) + favorites chips + `HTabPill` strip, panels float top-right over the page (`floatingPanels`), in full screen the bars stay (`topBarsInFullScreen`, toggled by Show/Hide Sidebar); hidden, they slide down when the pointer hits the top edge (`topPeek`). `Views.swift` builds both from shared pieces: `navButtons`, `panelsStack`, `bottomButtons`, `addressField`. Route `/layout {tabs, sidebarWidth}` |
| `Media.swift` | **Media pack** (menu Media): page script (Cam world, all frames) reports play/pause/volume events → 🔊/🔇 `SpeakerButton` on tabs (click = mute via `__camSetMuted`); speed `[` `]` `\` (Option allowed for keyboard layouts that need it) and ⌘⇧. ⌘⇧, ; Picture in Picture ⌘⇧P — needs WebKit's private `allowsPictureInPictureMediaPlayback` pref (set via KVC if present) **and** a real user gesture, so Cam sends the page a real ⌥⇧P key event (`Automation.press`) that the script turns into PiP; Now Playing / media keys via `MPNowPlayingInfoCenter` + `MPRemoteCommandCenter` (untested: needs physical keys). Route `/media {action}` |
| `TrafficLights.swift` | Red/yellow/green buttons centred on Cam's first row (`centerY` = 25 pt): the transparent title-bar container is made taller and the buttons re-centred, re-applied on resize/focus/full-screen exit (macOS resets them). Keep Cam's first row centred at 25 pt in both layouts (vertical: 11 pt top padding + 28 pt row; horizontal: 8 + 34) |
| `Motion.swift` | Animation presets (respect Reduce Motion), pressable button style, trackpad haptics |

Other: `Sources/CamMCP/main.swift` (the `cam-mcp` stdio MCP server, Swift, shipped as `Cam.app/Contents/MacOS/cam-mcp`),
`cam` (curl helper), `icon/MakeIcon.swift` (renders the "Sunrise sea" icon) + `icon/make-icns.sh` (builds `AppIcon.icns`).

## Control port & MCP (how an agent drives Cam)

- Port/token: `~/Library/Application Support/Cam Browser/control.json` (0600, only while agent control is on). Header `Authorization: Bearer <token>`.
  Bound to 127.0.0.1 only. `./cam GET /tabs`, `./cam POST /open '{"url":"…","newTab":true}'`.
- Routes: `/tabs /open /select /close /back /forward /reload /wait /page?q= /click {ref|x,y}
  /type {text,ref,clear} /key {key} /scroll /text /eval {js} /screenshot /ask {question}
  /opacity {value} /night {force:on|off} /glass /sidebar {visible} /fullscreen` and the feature routes above.
- `cam-mcp` (Swift target `Sources/CamMCP`, stdio JSON-RPC, no runtime needed) lives in `Cam.app/Contents/MacOS/`. Settings → Agents
  shows the config snippet for Claude Desktop / Claude Code / Cursor (server name `cam-browser`) and can
  add it to Claude Desktop's config after an explicit click (with a backup).
- `AgentLink` (AgentConnect.swift) drives the status line in Settings → Agents: an authorized request sets "Connected: <X-Cam-Agent>".
  `cam-mcp` sends the client's name with every call and a `/hello` at `initialize`.
- Every control request lights the glow/mascot (`agentPing`); `/click` and `/type` move Spark first.

## Site permissions

- UserDefaults: `mediaPermissions` (`host|type` → Bool), `notificationPermissions` (host → granted/denied).
- Tabs of sites allowed to notify are never put to sleep. Notifications only while the tab is open.
- Camera/mic also trigger macOS's own permission prompt (usage strings in `build.sh`).

## Ads, banners, closing tabs: how they work (0.2.0)

- `CookieBanners.earlyScript` makes known banners' boxes invisible at document start (opacity, not `display`: their
  buttons must stay clickable); the style is removed once the banner is dealt with, or after 3 s if nothing can be rejected.
- `AdBlock.gapsJS` closes empty ad boxes; `youtubeJS` seeks an ad only within `video.buffered` (seeking past it
  stalls the player about 10 s). Bump `AdBlock.identifier` when the rules change.
- A tab that goes away must go through `Tab.retire()` (ends media, pop-out video and the page), not just leave `tabs`.
- `MiddleClick`: an `AreaView` behind each tab; `visibleRect` alone is the whole strip, intersect it with `bounds`.

## Safety rules (keep them)

- The vault is **never** reachable from the control port/MCP: no route touches it, and once the vault
  fills a page (`Tab.vaultFilledSinceNav`) `/eval`, `/screenshot` and `/magnet/add` return 403 and
  `/page` hides input values until the tab navigates. After an agent's `/eval`
  (`Tab.agentScriptedSinceNav`) autofill is refused until the next navigation. Both reset in
  `NavigationHandler.webView(_:didCommit:)`.
- Fill only on exact site match (`Vault.site`, with `sharedHostingSuffixes` like github.io) and https
  (or localhost); re-check right before filling, and `Login.fillJS` checks `location` inside the page.
  Login messages must come from a frame whose `securityOrigin` is that site; capture needs trusted events.
- Both vault locks work per *site*, not per tab (`window.opener` reaches across tabs): `/eval` is refused while any
  tab of that site is vault-filled, and filling is refused while any tab of that site had `/eval`.
- `Vault.site`: on `sharedHostingSuffixes` only the exact host matches. When adding a host, think about who owns its subdomains.
- Private tabs are invisible to the control port (`ControlServer.tabRoutes` → 403; add new tab routes there), to
  extensions, and leave no site permissions or notifications behind.
- Agents can't paste (`/key cmd+v` → 403): the clipboard often holds a password.
- Address bar at rest shows only the site, cut at the front (`shownSite`), so a long fake host can't pass for a real one. With `TabSettings.fullAddress` the path follows it in a second `Text` with lower layout priority, cut at its end: the site keeps its room first.
- Extensions may open only http(s), about: and their own pages (`ExtensionManager.mayOpen`). AI requests refuse redirects.
- `/open` and `cam://open` accept only http/https (`AddressResolver.webURL`).
- Control port is **off by default** (`BrowserModel.agentControlEnabled`, Settings → Agents); new token per
  start, `Authorization: Bearer`, requests with `Origin` or a foreign `Host` → 403; `/eval` needs
  `agentEvalEnabled` too.
- Address bar: a new host is shown only after `didCommit` (`Tab.commitURL`), never during a pending load.
- Private tabs (`Tab.isPrivate`, `.nonPersistent()` store): no history, session, Magnet, AI or Now Playing (`MediaHandler`).
- Extensions with access to a page can read a filled password there: `Vault.confirmExtensions` asks before the first fill per site and set of extensions (`ExtensionManager.namesWithAccess`). Don't claim extensions "can't reach the vault" without that caveat.
- Anything fetched because a page named the address goes through `PublicWeb.allows` (Magnet images): public hosts only, also after redirects.
- The Claude Code backend gets `WebSearch` only, never `WebFetch`: page text could talk it into sending clips to an address.
- Cloud AI asks once per destination (`AISettings.confirmCloudUse`).
- Hardened runtime; entitlements only in `Cam.entitlements` (camera, microphone, Apple Events). Don't add
  JIT/unsigned-memory/library-validation exceptions: WebKit's JIT runs in Apple's WebContent process.
- Downloads: plain file names only, quarantined (`kLSQuarantineTypeWebDownload`) when finished.
- Magnet preview runs with JavaScript off and shows only local Magnet images.
- Never create a new vault key unless the Keychain says `errSecItemNotFound` **and** no vault file exists.
- AI keys only in the Keychain; never in UserDefaults, logs, error messages or the control port.
- Page text sent to any AI is untrusted data; CLI backend runs with `--strict-mcp-config` and only the
  tools a feature needs.
- Imports (bookmarks, history, passwords CSV) only on an explicit user action.

## Testing recipes

- Local test pages: `python3 -m http.server <port> --bind 127.0.0.1`; kill it afterwards.
- AI without a key: a tiny OpenAI-compatible mock on 127.0.0.1 (`/v1/chat/completions`) and the
  OpenAI-compatible provider pointed at `http://127.0.0.1:<port>/v1`.
- Can't be automated: Touch ID, haptics, trackpad gestures, macOS permission prompts.

## Video full screen (YouTube) — don't break it
- A page's element full screen opens **WebKit's own window** and moves the WKWebView into it, leaving a placeholder.
  `NSWindow.will{Enter,Exit}FullScreenNotification` fire for that window too: Views.swift only reacts when the object is
  Cam's main window (`WindowConfigurator.lights.window`).
- `WebViewHost` never re-parents the web view while `webView.fullscreenState != .notInFullscreen`, and its coordinator
  KVO-watches `fullscreenState` to re-attach it edge to edge once the video exits. (Before this fix the page ended up
  detached: grey window, `webView.window == nil`.)
