# Changelog

## 0.1.2

Fixes from an outside security review of 0.1.1.

- **Private tabs**: what plays in a private tab no longer shows up in macOS's Now Playing.
- **Password vault**: before the first fill on a site, Cam names the extensions that can read that page
  (they could read the filled password there) and asks. The "add extension" text no longer says extensions
  can't reach the vault without that caveat. A vault or key that can't be saved now says so.
- **Spark with Claude Code**: research may search the web but no longer fetch arbitrary addresses, so a page
  can't talk it into sending your clips somewhere.
- **Magnet**: images are fetched only from the public web (never from this Mac or the local network), also
  after redirects, and saved only as known image types.
- **Full screen with tabs on top**: the address bar and tabs now stay visible in full screen, like the sidebar does.
  View → Show/Hide Sidebar hides them again; they then slide down from the top edge.
- **Smaller fixes**: a download that can't be marked for Gatekeeper says so; removing an extension only deletes
  folders inside Cam's own folder; media keys can't crash Cam from a background thread; the `cam` helper
  no longer shows the access token in the process list.

## 0.1.1

- **Password vault**: "Fill with Touch ID" no longer stays on screen after you sign in. An ordinary e-mail box
  (settings, newsletter, contact form) is no longer mistaken for a sign-in form, and the offer goes away once Cam
  has filled the form or the sign-in window closes or fades out.

## 0.1.0 (first public release)

The first public version of Cam: a native Liquid Glass browser for macOS.

- **Browsing**: Liquid Glass window tinted by the page, vertical or horizontal tabs, session restore,
  sleeping tabs, tab memory panel, customizable start page, favorites, find in page, downloads, search suggestions
  (Google, DuckDuckGo, Brave Search, Ecosia), history window, print, reopen closed tab.
- **First launch**: a full-screen sunrise intro, an animated tour of the features (Help → Take the Tour replays it),
  then a short setup with all macOS permissions in one place. Everything can be skipped.
- **Privacy & safety**: ad and tracker blocking, cookie banners rejected automatically, clean links,
  Global Privacy Control, private tabs, "Not Secure" label on http, certificate warning page,
  address-bar spoofing protection, quarantined downloads, no telemetry. Private tabs are hidden from agents and extensions.
- **Password vault**: encrypted, Touch ID to fill, exact-site matching, CSV import.
- **Spark (AI)**: ask about a page, Magnet clip merging with editable templates, Watch Buddy,
  Wikipedia race. Works with Apple Intelligence (on device, default), the Anthropic API, any
  OpenAI-compatible endpoint or Claude Code. Keys stay in the Keychain.
- **Extensions**: import from Chrome-family browsers, add Safari extensions from Mac apps, or load a folder.
- **Import** bookmarks and history from Chrome, Arc, Brave, Edge, Vivaldi, Safari and Firefox.
- **Agent control** (off by default): a local MCP server so AI agents can use Cam.

Known gaps: some Chrome extensions don't work, no iPhone sync, not notarized yet (first launch needs
System Settings → Privacy & Security → Open Anyway).
