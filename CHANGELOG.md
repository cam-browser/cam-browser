# Changelog

## 0.2.5

- **Signed and notarized by Apple.** Cam opens like any other downloaded app: no more System Settings → Privacy &
  Security → Open Anyway on the first launch. Updating from 0.2.4 or earlier, macOS may ask for your login password
  once for each of Cam's Keychain items, because the signature changed; choose Always Allow. Later updates don't ask.
- **Glass Mode** (⌥⌘G, the cube in the address bar, or "Glass Mode" in the command bar): the site's own background turns
  into Cam's glass, so your desktop shows through the page the way it does through the sidebar. Cards, bars and menus
  become panes of the same glass; photos, video and coloured buttons stay as they are. Remembered per site.
  - Text is checked against what is really behind it and gets a darker or lighter ink of its own colour when it needs one.
    The picture Cam takes for that check stays in memory, is never saved or sent, and isn't taken in private tabs or on
    sign-in pages.
  - The clearer you set Cam's glass, the more of the page's own tone stays on it, so text stays readable over any desktop.
  - Known limits: with the glass set fully clear, windows behind Cam show through a page as they are. Some pages keep a
    line or two that reads worse than without Glass Mode (rotating banners, sale badges).
- **Light and Dark**: pages now follow your Mac. Before, a dark page could keep Cam's window dark and so stay dark after
  the Mac turned light. Sites that only pick their theme while loading (YouTube) are reloaded a moment after the switch,
  never while something plays, while you type, or on a page that came from a form.
- **"Darken pages in Dark Mode" is gone for now.** It turned pages negative; a better way is being worked on.
- **Full address**: Settings → General → "Show the full address in the address bar" shows what follows the site name
  too. The site always stays whole; a long address is cut at its end.
- **Paste and Match Style** (⌥⇧⌘V, Edit menu): pasted text takes the style of the text around it, in pages and in
  Cam's own fields.
- **Import**: Arc is no longer offered as a source for bookmarks, history, spaces or extensions. A bookmarks file
  exported as HTML still imports from Settings → Import.

## 0.2.4

- **Passwords**: with both password offers turned off, or no password saved, Cam no longer touches its Keychain item,
  so macOS doesn't ask about the "Cam Browser password vault key" on login pages. If you deny that question, pages
  don't bring it up again until you restart Cam.
- **Clear Browsing Data**: has a shortcut (⇧⌘⌫) and remembers what you cleared last time. The slider button's panel opens
  the same dialog; its old button cleared the history at once, without asking.
- **Right-click a selection**: the menu names your own search engine instead of always saying Google.
- macOS's "find devices on local networks" question now says why it appears: a website you opened asked for it.
- Settings → Extensions says why ad blockers made only for Safari don't show up there.
- **Keyboard**: after you switch tabs, open an address or close Find, the keyboard is in the page: Space and the arrows
  scroll it right away. Closing Find also removes the highlight.
- **Setup**: if macOS keeps Safari's files closed, the import step explains it first; System Settings opens only when you ask.
- **First launch**: the welcome lines turn dark when a light window is behind the glass. The tour's progress bars no longer
  run into the key hints.
- On keyboards where macOS moves menu shortcuts to other keys (Turkish, for example), ⌘, and ⌃⇧= work too.
- A short Spark answer gets a short box. Finished and failed downloads say so. "Zoom In" is in the menu once.

## 0.2.3

- **Settings → AI**: deleting a Magnet template quit Cam. It now just deletes the template.

## 0.2.2

- **Split View**: separating the two pages could leave the window blank until you switched tabs. The page now stays.
- **Text fields**: click anywhere in the address bar or the start page's search field, its icon and edges included, and
  type. The first click selects the whole address, so what you type replaces it. The pointer turns into the I-beam.
- **Under the pointer**: tabs, folders, favorites, spaces and buttons light up softly, so you can see what you're about to click.
- **Spaces in Dark Mode**: light glass colours (purple, green, yellow…) keep their colour instead of fading to grey.
- A Peek no longer flashes white as it closes.
- The import step in the setup says that Arc's spaces come too, and shows its whole result line.

## 0.2.1

- **Command bar (⌘T)**: a full address (pasting `https://…`) opens the page. In 0.2.0 it was sent to your search
  engine as a search instead. The address bar (⌘L) was never affected.
- After a YouTube ad your own playback speed comes back (it was reset to 1×).
- A box closed as an empty ad space comes back whenever it gets real content, however late.
- Closing a Peek also clears it from Control Center. Middle-click does nothing to tabs under the open command bar.

## 0.2.0

For people coming from Arc: spaces, pinned tabs and folders, a command bar, Split View and Peek.

- **Spaces**: a set of tabs for each part of your day, switched with ⌃1 … ⌃9 or the icons at the bottom of the
  sidebar (a menu at the start of the tab strip when tabs are on top). Each space has a name and an icon, and
  optionally its own glass colour and clarity and **its own logins** (a separate cookie store; extensions don't
  run in such a space). Your existing tabs become the first space, "Home".
- **Pinned tabs and folders**: pinned tabs stay in the sidebar; closing one sends it back to its page, asleep.
  Folders hold pinned tabs. Right-click a tab, or drag it among the pinned tabs or onto a folder.
- **Command bar** on ⌘T: addresses, searches, open tabs of every space, and commands. A site's name then Tab
  searches that site. Settings → General → "⌘T opens the command bar" turns it off.
- **Split View**: two tabs side by side with a handle to resize. ⌥-click a link, ⌃⇧=, or right-click a tab or link.
- **Peek**: ⇧-click a link to open it over the page. Esc lets it go, ⌘O keeps it as a tab, and ✨ asks Spark
  what the page is.
- **Tabs that tidy themselves**: optionally, tabs you haven't looked at for 12 hours to 30 days go to a searchable
  archive (Spaces → Archived Tabs). Off until you choose a time. **Tidy Tabs** sorts open tabs into named folders.
- **Arc import** now brings your spaces, their pinned tabs and their folders, not only bookmarks and history.
  Tested against a file laid out the way Arc writes its sidebar, not yet against every Arc version.
- **Page tools**: Reader (⌥⌘R), Hide an Element (⌥⇧⌘H, remembered per site), Copy Link (⇧⌘C) and as Markdown
  (⌥⇧⌘C), Capture Page (⇧⌘2), history on right-clicking Back and Forward, "Reload Without Cache" and "Clear Cookies
  for This Site" on right-clicking Reload.
- **Media**: a playing video pops out into Picture in Picture when you leave its tab and returns when you come back
  (Settings → General to turn it off); a tab playing elsewhere shows a card with play/pause and mute. ⌃Tab goes
  to the tab you used last.
- **Light or dark**: Settings → General → Appearance, or type "dark" in the command bar.
- **The settings balloon** (the slider button) is always readable now: it is filled with the glass's colour instead
  of being see-through.
- **From your feedback**:
  - Middle-click a tab to close it, in the sidebar and in the top strip.
  - Settings → General → Passwords: turn off "Offer to save passwords" and "Offer to fill saved passwords".
    The save question also has a "Never offer to save passwords" link.
  - Cookie banners of the common consent platforms no longer flash before Cam rejects them. A wall that only lets
    you accept or pay is shown after a moment, for you to answer.
  - The empty space a blocked ad leaves is closed up (boxes with any text, picture or control are never touched).
  - YouTube: ad boxes are hidden before they are drawn, with the space around them, and video ads no longer get
    stuck. They still take a few silent seconds: YouTube sends them from its own servers.
- **Closing a tab ends its sound and its popped-out video** for certain.
- With tabs on top, the tab you're on is scrolled into view.
- **Tour**: three new cards (spaces, the command bar, two pages side by side).
- **Agents**: `/tabs` says which space a tab is in and whether it is pinned; `/click` accepts `"modifiers"`
  (`shift`, `alt`, `cmd`).
- The app is about 3.8 MB (was 3.2 MB).

Still missing: more than one window, page translation, sync between Macs.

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
