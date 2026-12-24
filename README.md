# Cam

**A browser made of real glass. Native to macOS, with spaces, folders and Split View, and a free AI helper that runs on your Mac.**

**Website:** [cam-browser.github.io](https://cam-browser.github.io/?ref=github-readme)

### [⬇ Download Cam.dmg](https://github.com/cam-browser/cam-browser/releases/latest/download/Cam.dmg)

3.8 MB · free and open source · macOS 26 or later on Apple silicon · [all releases](https://github.com/cam-browser/cam-browser/releases)
· [first launch from the DMG needs one extra step](#install)

![Cam: a browser made of real glass. A clear window over a colourful desktop, next to a list: spaces, folders, Split View, Peek, command bar, Tidy Tabs, on-device AI, Arc import. macOS, native Swift, 3.8 MB, open source.](docs/cam.webp)

## Coming from Arc? You'll feel at home.

New in **0.2**: the things you'd miss most from Arc.

[![Cam's clear glass window over a colourful desktop, with a play button. Click to watch the film.](docs/video.webp)](https://cam-browser.github.io/#video)

▶ [Watch the film](https://cam-browser.github.io/#video) (a minute and a half, with sound)

![A space called Lisbon trip in Cam: pinned tabs, a Places folder with three sites, a closed Food folder, and the glass in the space's own blue](docs/spaces.webp)

| | |
|---|---|
| **Spaces** | Work, home, a trip: each with its own tabs, its own glass colour and, if you like, its own logins. ⌃1 to ⌃9. |
| **Pinned tabs and folders** | They stay in the sidebar. ⌘W sends a pinned tab back to its page instead of closing it. |
| **Command bar** | ⌘T finds open tabs, pages, searches and commands in one field. |
| **Split View** | ⌥-click a link to open it beside the page. |
| **Peek** | ⇧-click a link to look at it over the page. Esc lets it go. |
| **Tidy Tabs and the archive** | Open tabs sorted into folders on your Mac; tabs you stopped looking at put away, if you want. |
| **Import** | Bookmarks and history from Safari, Chrome, Firefox and other browsers; extensions from Chrome-family browsers. [How to move over](#coming-from-arc) |

| Split View | Peek | Command bar |
|---|---|---|
| ![Two pages side by side in one window](docs/split.webp) | ![A link opened over the page it came from](docs/peek.webp) | ![The command bar listing matching tabs from every space](docs/command-bar.webp) |

<sub>Pages shown: Wikipedia, CC BY-SA.</sub>

## Glass, small and private

Same 10 tabs on a MacBook Air M2: **25% less memory than Chrome, 35% less than Arc**, 4% CPU once loaded. [Method and caveats](benchmarks/RESULTS.md) (one run).

[![Cam in motion: the window takes each page's colour and turns from frosted to fully clear. Click to watch the 0.2 video.](docs/demo.gif)](https://youtu.be/Cb_DTEKG79U)

▶ [Watch the 0.2 video](https://youtu.be/Cb_DTEKG79U)

Or install it with one command in Terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/cam-browser/cam-browser/main/install.sh | bash
```

- **Real Liquid Glass.** The window takes the colour of the page. One slider goes from frosted to fully clear. **Glass Mode** (⌥⌘G) turns a site's own background into glass too, so your desktop shows through the page.
- **AI on your Mac.** Spark answers questions about the page with Apple Intelligence: free, and nothing leaves your Mac. Claude, OpenAI or a local model work too.
- **Private by default.** Common ads and trackers blocked, cookie banners rejected, links cleaned, no telemetry. Passwords open with Touch ID.
- **Native and small.** Swift and WebKit, no Electron, no Chromium. Opens in under half a second and runs many of your Chrome extensions.

[![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)](Package.swift)
[![License: MPL-2.0](https://img.shields.io/badge/license-MPL--2.0-blue)](LICENSE)
[![No telemetry](https://img.shields.io/badge/telemetry-none-2ea44f)](PRIVACY.md)
[![As seen on Open Source Alternatives](https://www.opensourcealternatives.to/badge-osa.svg)](https://www.opensourcealternatives.to)

"Cam" means *glass* in Turkish. [Moving from Arc](#coming-from-arc) · [All features](#features) · [Benchmarks](#benchmarks) · [Install help](#install) · [Let AI agents use it](#let-ai-agents-use-cam) · [Known gaps](#known-gaps) · [Website](https://cam-browser.github.io)

| The glass takes the page's colour | Tabs on the side or across the top |
|---|---|
| ![Sidebar layout, blue page](docs/sidebar.png) | ![Top bar layout, orange page](docs/topbar.png) |

<a id="coming-from-arc"></a>

## Moving from Arc, step by step

Cam is built for people who like how Arc feels: tabs down the side, a calm window, the page in front.

1. Install Cam and open it. The short setup has an **Import** step for bookmarks and history from Safari, Chrome,
   Firefox and other browsers on your Mac (nothing is uploaded).
2. Cam can't read Arc's own files, so spaces and pinned tabs are set up by hand: make a space (the icons at the bottom
   of the sidebar), open your sites and pin them. If you have a bookmarks file exported from Arc (HTML),
   **Settings → Import** reads it.
3. Open **Settings → Extensions → Import from Chrome, Helium, Brave or Edge…** to bring the extensions you use.
   Cam shows what each one can access before adding it. Most work; ones that need Chrome-only features may not.
4. Passwords: if you have them as a CSV file (for example from Chrome, Firefox or Apple Passwords), use **Settings → Import** in Cam.

What will feel the same:

| In Arc | In Cam |
|---|---|
| Spaces, ⌃1 … ⌃9 | Spaces, ⌃1 … ⌃9, or the icons at the bottom of the sidebar. Each can have its own glass colour and its own logins. |
| Pinned tabs and folders | The same. ⌘W on a pinned tab sends it back to its page instead of closing it. |
| ⌘T command bar | ⌘T: addresses, searches, open tabs, commands ("pin", "split", "dark"), and a site's name then Tab to search that site. |
| Split View | ⌥-click a link, or ⌃⇧= and choose the page. Drag the handle to resize. |
| Peek | ⇧-click a link. Esc lets it go, ⌘O keeps it as a tab. The ✨ button asks Spark what the page is. |
| Tabs that archive themselves | Settings → General: after 12 hours, a day, 7 or 30 days. Off until you choose. |
| Tidy Tabs | Spaces → Tidy Tabs sorts open tabs into folders, with Apple Intelligence on your Mac. |
| A video pops out when you leave its tab | The same (Settings → General to turn it off). |
| ⌘S hides the sidebar | The same; move the pointer to the left edge to peek at it. |

What isn't here yet: more than one window, Little Arc–style small windows, Easels, live folders and sync between
Macs. Cam uses Apple's WebKit, not Chromium.

You can import again at any time from **Settings → Import**.

More detail: [Coming from Arc, on the website](https://cam-browser.github.io/arc-alternative/)

## Benchmarks

Same 10 websites in Cam, Chrome and Arc on a MacBook Air M2 (8 GB). Shorter bars are better.

![Cam vs Chrome vs Arc](benchmarks/summary.png)

Cam used **25% less memory than Chrome and 35% less than Arc**, sat at **4% CPU** after the pages
loaded (Chrome 62%, Arc 30%), starts in **under half a second**, and the app is **3.8 MB**
(Chrome 769 MB, Arc 893 MB). Memory, CPU and launch time were measured with Cam 0.1.0 and haven't been measured
again since. Method, caveats and the raw numbers: [benchmarks/RESULTS.md](benchmarks/RESULTS.md).

## Install

**One command** (paste it into Terminal):

```bash
curl -fsSL https://raw.githubusercontent.com/cam-browser/cam-browser/main/install.sh | bash
```

It downloads the latest release, checks its SHA-256 checksum, puts Cam in your Applications folder
and opens it. [Read the script](install.sh) first if you like; it's short and never asks for your
password.

**Or download the file.**

1. Download [**Cam.dmg**](https://github.com/cam-browser/cam-browser/releases/latest/download/Cam.dmg),
   open it and drag **Cam** into **Applications**.
2. Open Cam. macOS will say it can't check Cam for malicious software. That's because Cam is a free
   project that isn't signed or notarized with a paid Apple Developer ID yet. To open it anyway:
   1. Click **Done** in that message.
   2. Open **System Settings → Privacy & Security**, scroll down to *"Cam" was blocked…* and click
      **Open Anyway**.
   3. Confirm with **Open Anyway** and your password or Touch ID.

   You only do this once. (Advanced: `xattr -dr com.apple.quarantine /Applications/Cam.app` does
   the same from Terminal.)

A sunrise, a short tour and a short setup then let you choose the tab layout and the AI provider, import from your old
browser and make Cam your default browser. The whole source is here, and you can
[build it yourself](#build-from-source).

<img src="docs/sunrise.png" width="520" alt="The first-launch sunrise over the sea">

## Updating

Cam checks GitHub for a new version once a day (you can turn this off in Settings → General) and
tells you when one is out. To update, run the same install command again, or choose
**Cam → Update to Cam x.y…** and copy the command from there. Your tabs, history, passwords and
settings stay as they are.

## Requirements

- macOS 26 (Tahoe) or later on Apple silicon. (Release builds are arm64.)
- Optional: Apple Intelligence turned on for the free, on-device AI.

## Features

### Spaces, folders, Split View

- **Spaces**: a set of tabs for each part of your day (⌃1 … ⌃9). Each space has a name, an icon, optionally its
  own glass colour and clarity, and optionally **its own logins** (a separate cookie store, so you can stay signed
  in to a second account). Drag a tab onto a space's icon to move it there.
- **Pinned tabs and folders**: pinned tabs stay in the sidebar and go back to their page when you close them;
  folders hold pinned tabs. **Tidy Tabs** sorts your open tabs into named folders (Spark names the groups from
  the tabs' titles; without an AI provider, tabs are grouped by site).
- **Command bar** (⌘T): one field for addresses, searches, open tabs in any space ("Switch to Tab"), and
  commands. Type a site's name and press Tab to search that site (YouTube, Wikipedia, GitHub, Reddit, Maps…).
  A longer question offers "Ask Spark". Settings → General brings back the plain new tab page on ⌘T.
- **Split View and Peek**: two tabs side by side (⌥-click a link, ⌃⇧=, or right-click a tab or link), and a link
  opened over the page to glance at (⇧-click), with Spark's two-line summary if you ask for it.
- **Tabs that tidy themselves** (off until you choose a time): tabs you haven't looked at go to the archive,
  where you can search them and bring them back. Never pinned tabs, private tabs or a tab that's playing.

### The glass and the tabs

- **Liquid Glass window** that takes the page's colour; opacity slider, night glass.
- **Glass Mode** (⌥⌘G, or the cube in the address bar), per site: the page's own background, cards and bars turn into
  glass. Text is checked against what is really behind it and re-inked in its own colour when it needs it. Photos,
  video and coloured buttons stay as they are.
- **Tabs your way**: vertical sidebar (resizable) or horizontal top bar (⌥⌘T); session restore; idle
  tabs go to sleep; a tab memory panel shows which tab uses how much memory and CPU; unread badges;
  ⌃Tab goes back to the tab you were on before.
- **Search suggestions** from your search engine as you type (Google, DuckDuckGo, Brave Search or Ecosia),
  together with your favorites and history; off in private tabs, and you can turn them off everywhere.
- **A first launch worth watching**: a sunrise that turns into glass, then a short animated tour that points at
  the real buttons. Esc skips it; Help → Take the Tour brings it back.
- **The basics**: reopen a closed tab (⌘⇧T), history with search (⌘Y), print (⌘P), ⌘-click or middle-click
  for a background tab, middle-click a tab to close it, drag tabs to reorder, clear browsing data by time range (⇧⌘⌫), Web Inspector.
- **Start page**: your favorites and most visited sites on a glass card over your own wallpaper,
  with a search field and Ask Spark; choose what it shows and its background, or open new tabs on
  a blank page or a website of your choice.

### Extensions, privacy and passwords

- **Extensions**: bring the extensions you use in Chrome, Helium, Brave or Edge, or the Safari
  extensions that came with your Mac apps. They run on Apple's WebKit extension engine (the one Safari
  uses); Cam shows what each one can access before adding it.
- **Private tabs** (⌘⇧N): in-memory cookies and storage, nothing saved to history or sent to AI.
- **Privacy shield**: blocks common ad and tracker hosts (WebKit content blocker), rejects cookie
  banners (never clicks "Accept"), strips tracking parameters from links, sends Global Privacy Control.
- **Password vault** (its save and fill offers can be turned off in Settings → General): AES-GCM encrypted, key in your Keychain, Touch ID (or your Mac password) to fill, fills only
  on the exact site over https. Import a CSV exported from Passwords/Safari, Chrome or Firefox.
- **Safety basics**: "Not Secure" label on http pages, a warning page for invalid certificates, the
  address bar changes only when a new page is really shown, pop-ups only after a click, other apps
  (Zoom, Mail…) open only after you confirm, downloads are quarantined so Gatekeeper checks them.

### Spark, media and page tools

- **Spark (AI)**:
  - **Ask** about the page (⌘J) or a selection (right-click).
  - **Magnet** (⌘⇧M): collect text, images and links from pages, then **Merge** them into a note with
    your own templates (summary, comparison table, study notes, video script…). **More sources** searches
    the web for you (needs Claude, OpenAI or OpenRouter).
  - **Watch Buddy** (⌘⇧B): a short comment about the video you're watching, about once a minute.
  - **Wikipedia race** (⌘⇧R): race Spark from a random article to a famous one.
- **Media**: per-tab mute, playback speed keys, Picture in Picture (⌘⇧P). A playing video pops out by itself when
  you leave its tab and returns when you come back; a tab playing elsewhere shows a small card with play/pause and mute.
- **Page tools**: Reader (⌥⌘R) shows the article alone; **Hide an Element** (⌥⇧⌘H) removes a banner or box you
  click and keeps it hidden on that site; Copy Link (⇧⌘C) or as Markdown (⌥⇧⌘C); Capture Page (⇧⌘2) puts a picture
  of the page on the clipboard; right-click Back or Forward for the tab's history, right-click Reload to reload
  without cache or clear that site's cookies.
- **Address bar** shows only the site, so a long address can't hide where you are; Settings → General can show the
  full address. **Paste and Match Style** (⌥⇧⌘V) pastes text without its old formatting.
- **Favorites** above the tabs (icons in the sidebar, named chips in the top bar): right-click a tab, drag it there or press ⌘D; history suggestions, most-visited tiles, downloads list, find in page, zoom.
- **Import** bookmarks and history from Safari, Chrome, Dia, Helium, Brave, Edge, Opera, Vivaldi, Firefox and Zen,
  or from a bookmarks HTML file.
- **Agent control** (off by default): AI agents such as Claude Desktop, Claude Code
  or Cursor can open pages, read, click and type in Cam through a local MCP server.
- Small: the app is about 3.8 MB.

## AI providers

Open **Settings → AI** (⌘,). Nothing is sent anywhere until you pick a provider and use a feature.

| Provider | You need | Notes |
|---|---|---|
| **Apple Intelligence** (default when available) | A Mac with Apple Intelligence on | Free and private: nothing leaves your Mac. Small model: long pages are shortened, no web search. |
| **Anthropic API** | An API key from [console.anthropic.com](https://console.anthropic.com) | Models editable (default `claude-opus-5-5` and `claude-haiku-5-5`). Supports web search for Magnet. |
| **OpenAI-compatible** | Base URL, model name, key if the service needs one | OpenAI (pick GPT-6.3 Astra, GPT-6.2 Sol or GPT-6.1 Terra, or type another name), OpenRouter, or local Ollama (`http://localhost:11434/v1`) / LM Studio (`http://localhost:1234/v1`). Plain http only for localhost. Web search for Magnet works with OpenAI and OpenRouter; searches may cost extra. |
| **Claude Code** | The `claude` command, signed in | Shown only when it's installed. |

Keys are stored only in your macOS Keychain. Before the first request to a cloud service Cam asks
whether to send page content there. Spark only ever shows text: it doesn't click, fill forms or
open links on its own, and page text is treated as untrusted data in every prompt.

## Let AI agents use Cam

Off by default. Turn on **Settings → Agents → Let AI agents use Cam**, connect your agent with one of the buttons there,
restart that app, and ask it to open a page with `cam-browser`. The same screen says "Connected" when it arrives. While it's on:

- Cam listens on `127.0.0.1:47810` only, with a new random token each time you turn it on, stored in
  `~/Library/Application Support/Cam Browser/control.json` (readable only by you). Requests need
  `Authorization: Bearer <token>`; requests from web pages (with an `Origin` header) are refused.
- An orange icon next to the tab count shows that it's on.
- Agents see the tabs of every space (`/tabs` says which space each is in); selecting a tab in another space
  goes to that space. A Peek isn't a tab and isn't reachable until you keep it.
- Settings → Agents shows the config for Claude Desktop (one click, with a backup of your config),
  Claude Code (`claude mcp add …`) and Cursor.
- **Running JavaScript in pages (`/eval`) is a second, separate switch.** It lets an agent read or
  change anything on the open page, including what you type, so leave it off unless you need it.
- Saved passwords are never reachable: after the vault fills a page, scripts, screenshots and
  Magnet clipping from the agent are blocked until the tab navigates.

## Known gaps

Cam is an early release. Right now there's one window only, no page translation, no warning list for
known phishing sites (WebKit doesn't offer one to other apps), no tab sync with iPhone, not every Chrome extension works (ones that
talk to a desktop app or use Chrome-only features may not, and there's no Chrome Web Store button yet), no
independent security audit and no automatic updates. It isn't signed or notarized by Apple, so the
first launch needs the steps above, and it isn't on Homebrew yet. Safari import of bookmarks and
history needs Full Disk Access (or import an exported HTML file instead). The vault doesn't use Apple
Passwords/iCloud Keychain directly; you import a CSV. The vault's key sits in your login Keychain and Touch ID
is asked by Cam itself: tying the key to Touch ID inside the Keychain needs an Apple Developer ID signature,
which Cam doesn't have yet. Release files are built on the maintainer's Mac, not yet by a public build
service. These are on the roadmap.

## Privacy

No telemetry, no analytics, no accounts. Your history, bookmarks and passwords stay on your Mac;
AI features send content only when you use them, only to the provider you chose (with Apple
Intelligence, nothing leaves your Mac). Details: [PRIVACY.md](PRIVACY.md).

## Build from source

No Xcode needed; the Command Line Tools are enough.

```bash
xcode-select --install          # once, if you don't have the tools
git clone https://github.com/cam-browser/cam-browser.git
cd cam-browser
./build.sh                      # → build/Cam.app (ad-hoc signed, hardened runtime)
open build/Cam.app
```

- `./make-dmg.sh` makes an unsigned `build/Cam-<version>.dmg`.
- Sign with your own certificate: `CAM_SIGN_IDENTITY="Developer ID Application: …" ./build.sh`.
- With ad-hoc signing, macOS asks for your login password the first time a new build opens its
  Keychain items. That's expected.

How the size was measured: `du -sh build/Cam.app` on a release build.

## Contributing & security

See [CONTRIBUTING.md](CONTRIBUTING.md). Architecture notes are in
[CLAUDE.md](CLAUDE.md). Found a vulnerability? Please report it privately, see [SECURITY.md](SECURITY.md).

## License

Source code: [Mozilla Public License 2.0](LICENSE). See [NOTICE](NOTICE).

The name "Cam" and the Cam icon are not covered by the license; forks must use a different name and icon.
"Liquid Glass" describes Apple's design language. Cam is an independent project, not affiliated with or
endorsed by Apple, Anthropic, OpenAI or any other company named here; Claude, Safari, Chrome, Arc and
the other product names are trademarks of their owners and are used only to say what Cam works with.
