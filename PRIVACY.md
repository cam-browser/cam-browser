# Privacy

Cam is a browser, so it handles everything you do on the web. Here is exactly what happens
with it. Every sentence below describes how the code in this repository behaves.

## What Cam never does

- **No telemetry, analytics, crash reporting or accounts.** Cam doesn't phone home.
- **Update check:** once a day Cam asks GitHub's public releases API whether a newer version exists
  (`api.github.com/repos/…/releases/latest`). The request carries no identifier besides what any web
  request has (your IP address reaches GitHub). Turn it off in Settings → General → Updates.
  Nothing is downloaded or installed without you.

## What stays on your Mac

- History, favorites, session (open tabs, spaces, folders), archived tabs (`archive.json`), the elements you hid
  on pages (`hidden-elements.json`), Magnet clips and settings:
  `~/Library/Application Support/Cam Browser/` and the preferences domain `app.cam.browser`.
- Cookies, website data and cache: WebKit's storage for `app.cam.browser`. A space with **its own logins** has a
  separate store of its own; sites in it don't see the cookies of your other spaces. Clearing browsing data
  clears every store, and deleting such a space removes its store.
- Saved passwords: an AES-GCM encrypted file in the folder above; its key is in your macOS Keychain.
- API keys for AI providers: only in your macOS Keychain ("Cam Browser AI"), never in preferences or logs.

## Private tabs (⌘⇧N)

Private tabs use an in-memory data store: their cookies, storage and cache disappear when Cam
quits, and they are never written to history, the session, the tab archive, the Magnet or sent to any AI
(a Peek opened from a private tab is private too; Tidy Tabs leaves private tabs out; an element you hide in a
private tab is hidden for now but not remembered).
Camera and microphone answers given in them aren't remembered, they can't send notifications, and
agents connected to Cam can't see or use them.
They don't hide you from websites, your network or your employer, and files you download from
them stay in your Downloads folder.

## macOS permissions

Cam can use notifications, the camera, the microphone, your Downloads folder and the Notes app. The last setup
step lets you answer macOS's questions one after another; all are optional and nothing is asked there without
your click. Websites still need your permission for the camera, microphone and notifications, each on its own.
Cam doesn't ask for your location, screen recording or accessibility.

## What leaves your Mac, and when

- **Websites you visit** receive normal browser requests. Cam blocks many ad/tracker hosts,
  rejects cookie banners, strips common tracking parameters from links and sends
  Global Privacy Control / Do Not Track.
- **Search**: text you type in the address bar that isn't an address goes to your search engine
  (Google by default; DuckDuckGo, Brave Search or Ecosia in Settings → General → Search).
- **Search suggestions**: while you type in the address bar or the start page's search field, the text
  goes to that same search engine to get suggestions, without cookies. Not in private tabs, and not for
  full addresses, paths, local machines, or pasted text that is long or looks like a key or token. Turn it off in Settings → General → Search.
- **Sites that ask for a login** (HTTP authentication): what you type goes to that site only; Cam keeps
  it in memory until it quits.
- **Favicons** of your favorites and most-visited sites are loaded from those sites themselves.
- **AI features** (Ask, Magnet merge/research, Watch Buddy, Wikipedia race) send the page text,
  your clips or the video's captions **only when you use them**, and only to the provider you
  picked in Settings → AI:
  - Apple Intelligence: runs on your Mac; nothing leaves it. This is the default when available.
  - Anthropic API, an OpenAI-compatible service or Claude Code: the text goes to that service under
    its own privacy policy. Cam asks once before the first request to each service.
  - Password field contents and private tabs are never sent.
- **Tidy Tabs** sends the titles and site names of the open tabs of the current space (never private tabs) to your
  AI provider to name the groups. With Apple Intelligence that stays on your Mac; with no provider, tabs are
  grouped by site and nothing is sent.
- **Peek's ✨ button** sends the text of the page in the Peek to your AI provider, like Ask does.
- **Wikipedia race** asks Wikipedia's public API for article links.
- **Agent control** (off by default) only listens on 127.0.0.1; nothing is sent over the network.

## Extensions

Extensions you add can read and change the pages they were allowed to access, like in any browser.
Cam shows what each one asks for before adding it, never runs them in private tabs, and they can't
reach Cam's password vault file or the agent control port. Once Cam fills a saved password into a page,
an extension with access to that page can read it there, as in any browser: Cam tells you which
extensions those are before the first fill on a site. What an extension sends elsewhere is up to that
extension.

## Private tabs and media

What plays in a private tab is not shown in macOS's Now Playing (Control Center, lock screen), and the
media keys don't control it.

## The website

Cam's website (cam-browser.github.io) is separate from the app. It counts page views and presses of the
download button with [GoatCounter](https://www.goatcounter.com), an open-source counter whose script is
served from the site itself. It sets no cookies. It sends the page's address and title, the page you came
from and your screen width, along with what every web request carries (browser type and IP address);
GoatCounter says it does not store IP addresses. To switch it off in your browser, open
`https://cam-browser.github.io/#toggle-goatcounter`. The app itself still sends nothing of this kind.

## Imports

Importing bookmarks, history or a passwords CSV happens only when you click Import, reads the
files on your Mac and sends nothing anywhere.
