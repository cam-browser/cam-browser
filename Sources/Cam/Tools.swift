import SwiftUI
import WebKit

// Small tools: copy the page's link, Reader, capture the page, clear one site's cookies, light or
// dark at will, a video that pops out when you leave its tab, and the sidebar's now-playing card.

/// Choices in Settings → General → Tabs (saved).
@MainActor @Observable
final class TabSettings {
    static let shared = TabSettings()
    /// ⌘T and the + button open the command bar (off: a new tab page, as in Cam 0.1).
    var commandBar = UserDefaults.standard.object(forKey: "commandBarOnNewTab") as? Bool ?? true {
        didSet { UserDefaults.standard.set(commandBar, forKey: "commandBarOnNewTab") }
    }
    /// A playing video pops out when you leave its tab.
    var autoPiP = UserDefaults.standard.object(forKey: "autoPiP") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoPiP, forKey: "autoPiP") }
    }
    /// "Save password?" after you sign in somewhere.
    var offerToSavePasswords = UserDefaults.standard.object(forKey: "offerToSavePasswords") as? Bool ?? true {
        didSet { UserDefaults.standard.set(offerToSavePasswords, forKey: "offerToSavePasswords") }
    }
    /// "Fill with Touch ID" on a sign-in page you have a password for.
    var offerToFillPasswords = UserDefaults.standard.object(forKey: "offerToFillPasswords") as? Bool ?? true {
        didSet { UserDefaults.standard.set(offerToFillPasswords, forKey: "offerToFillPasswords") }
    }
    /// The address bar at rest shows the page's whole address, not only the site.
    var fullAddress = UserDefaults.standard.bool(forKey: "showFullAddress") {
        didSet { UserDefaults.standard.set(fullAddress, forKey: "showFullAddress") }
    }
    /// "", "light" or "dark".
    var appearance = UserDefaults.standard.string(forKey: "appearance") ?? "" {
        didSet { UserDefaults.standard.set(appearance, forKey: "appearance"); BrowserModel.applyAppearance() }
    }
}

extension BrowserModel {
    /// ⌃Tab: back to the tab you were on before this one (any space).
    func selectLastUsed() {
        guard let last = tabs.filter({ $0.id != selectedID && ($0.url != nil || $0.spaceID == spaceID) })
            .max(by: { $0.lastActive < $1.lastActive }) else { return }
        Motion.run(Motion.snappy) { selectedID = last.id }
    }

    // MARK: copy link

    func copyLink(markdown: Bool = false) {
        guard let tab = selected, let url = tab.url else { return }
        let title = tab.title.replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(markdown ? "[\(title)](\(url.absoluteString))" : url.absoluteString, forType: .string)
        showToast(markdown ? L("Link copied as Markdown") : L("Link copied"))
        Haptic.tick()
    }

    // MARK: reload

    func hardReload() { selected?.webView.reloadFromOrigin() }

    /// Removes this site's cookies and stored data (signs you out there), then reloads.
    func clearSiteData() {
        guard let tab = selected, let host = tab.url?.host else { return }
        let store = tab.webView.configuration.websiteDataStore
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        store.fetchDataRecords(ofTypes: types) { [weak self] records in
            MainActor.assumeIsolated {
                // WebKit files data under the site's own domain: the page's host, or a parent of it.
                // Never the other way round (a record that merely ends in this name is another site).
                let h = host.lowercased()
                let mine = records.filter { r in
                    let name = r.displayName.lowercased()
                    return name.contains(".") && (name == h || h.hasSuffix("." + name))
                }
                guard !mine.isEmpty else { self?.showToast(L("Nothing stored for this site")); return }
                let names = Set(mine.map { $0.displayName }).sorted().joined(separator: ", ")
                store.removeData(ofTypes: types, for: mine) {
                    MainActor.assumeIsolated {
                        self?.showToast(L("Cookies cleared for \(names)"), seconds: 2.5)
                        tab.webView.reload()
                    }
                }
            }
        }
    }

    // MARK: appearance

    /// "dark", "light" or "" (follow macOS). Remembered.
    func setAppearance(_ name: String) { TabSettings.shared.appearance = name }

    static func applyAppearance() {
        switch UserDefaults.standard.string(forKey: "appearance") ?? "" {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: NSApp.appearance = nil
        }
    }

    // MARK: capture

    /// A picture of what the page shows now, on the clipboard.
    func capturePage() {
        guard let tab = selected, tab.url != nil, !tab.isAsleep else { return }
        tab.webView.takeSnapshot(with: nil) { [weak self] image, _ in
            MainActor.assumeIsolated {
                guard let image else { self?.showToast(L("Couldn't capture this page")); return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([image])
                self?.showToast(L("Page captured: paste it anywhere"))
                Haptic.tick()
            }
        }
    }

    // MARK: reader

    func toggleReader() {
        guard let tab = selected, tab.url != nil, !tab.isAsleep else { return }
        Task {
            let r = try? await tab.webView.callAsyncJavaScript(Reader.js, arguments: ["close": L("Close Reader")],
                                                               in: nil, contentWorld: Login.world)
            if r as? String == "none" { showToast(L("Reader has nothing to show on this page")) }
        }
    }

    // MARK: a playing video pops out when you leave its tab

    func autoPictureInPicture(leaving oldID: UUID?) {
        guard TabSettings.shared.autoPiP, !agentActive, let now = selected, !now.isAsleep else { return }
        // Back on a tab whose video popped out: it returns to the page.
        if now.url != nil {
            Task { await mediaCall("window.__camPiPBack ? window.__camPiPBack() : false", on: now) }
        }
        guard let old = tabs.first(where: { $0.id == oldID }), old.id != now.id, !old.isAsleep,
              old.isPlayingAudio, !old.isMuted, splitPartner(of: now)?.id != old.id,
              old.webView.window != nil else { return }
        // The page only allows this inside a real key press (see the media script: ⌥⇧O).
        _ = Automation.press(old.webView, combo: "alt+shift+o")
    }

    /// The tab (not the one in front) that is playing sound now.
    var playingElsewhere: Tab? {
        let shown = Set([selectedID, splitPartner(of: selected)?.id].compactMap { $0 })
        return tabs.first { $0.isPlayingAudio && !shown.contains($0.id) && !$0.isPrivate }
    }
}

/// Reader: the page's article alone, in a quiet column. Runs in Cam's isolated script world;
/// the article is copied (no scripts, no styles, no forms) into an overlay the page can't style.
enum Reader {
    static let js = #"""
    const ID = 'cam-reader-host';
    const old = document.getElementById(ID);
    const force = document.getElementById('cam-force-dark');
    if (old) {
      // The same way out as its own button and Esc, so the Esc listener goes too.
      if (window.__camReaderShut) window.__camReaderShut();
      else { old.remove(); document.documentElement.style.overflow = old.dataset.overflow || ''; if (force) force.disabled = false; }
      return 'closed';
    }
    const textLen = el => (el.textContent || '').trim().length;
    // The article is where the paragraphs are: the element whose own paragraphs hold the most text
    // (its parent counts half, for articles split into sections).
    let best = null, bestLen = 0;
    const score = new Map();
    for (const p of document.querySelectorAll('p')) {
      const n = textLen(p); if (n < 80) continue;
      const a = p.parentElement, b = a && a.parentElement;
      if (a) score.set(a, (score.get(a) || 0) + n);
      if (b) score.set(b, (score.get(b) || 0) + n / 2);
    }
    for (const [el, n] of score) if (n > bestLen && el !== document.body && el !== document.documentElement) { best = el; bestLen = n; }
    if (!best || bestLen < 600) {
      for (const el of document.querySelectorAll('[itemprop="articleBody"], article, main, [role="main"]')) {
        const n = [...el.querySelectorAll('p')].reduce((s, p) => s + textLen(p), 0);
        if (n > bestLen) { best = el; bestLen = n; }
      }
    }
    if (!best || bestLen < 600) return 'none';
    const copy = best.cloneNode(true);
    // What the page itself hides (menus, collapsed lists) stays out: same order in the page and the copy.
    const shown = [...best.querySelectorAll('*')], copied = [...copy.querySelectorAll('*')];
    shown.forEach((el, i) => {
      if (copied[i] && el.getClientRects().length === 0 && el.textContent.trim() && !el.closest('picture, svg, math')) copied[i].remove();
    });
    copy.querySelectorAll('script, style, link, iframe, form, button, input, select, textarea, nav, aside, footer, svg, canvas, object, embed, noscript, template, dialog, [aria-hidden="true"], [hidden], [role="navigation"], [role="complementary"], [role="dialog"], .mw-editsection, .mw-jump-link, .navbox, .noprint, .toc, #toc, sup.reference, [class*="share" i], [class*="social" i], [class*="newsletter" i], [class*="related" i], [class*="advert" i], [id*="advert" i], [class*="promo" i], [class*="comment" i]').forEach(n => n.remove());
    for (const el of copy.querySelectorAll('*')) {
      const href = el.tagName === 'A' ? el.href : null;
      let src = null;
      if (el.tagName === 'IMG') src = el.currentSrc || el.src || el.getAttribute('data-src') || '';
      const span = el.tagName === 'TD' || el.tagName === 'TH' ? [el.getAttribute('colspan'), el.getAttribute('rowspan')] : null;
      for (const a of [...el.attributes]) el.removeAttribute(a.name);
      if (href && /^https?:/.test(href)) el.setAttribute('href', href);
      if (span) { if (/^\d+$/.test(span[0] || '')) el.setAttribute('colspan', span[0]); if (/^\d+$/.test(span[1] || '')) el.setAttribute('rowspan', span[1]); }
      if (el.tagName === 'IMG') { if (/^https?:/.test(src)) el.setAttribute('src', src); else el.remove(); }
    }
    copy.querySelectorAll('p, div, span, li, ul, ol, section').forEach(n => { if (!n.textContent.trim() && !n.querySelector('img')) n.remove(); });
    const dark = matchMedia('(prefers-color-scheme: dark)').matches || !!force;
    if (force) force.disabled = true;
    const host = document.createElement('div');
    host.id = ID;
    host.dataset.overflow = document.documentElement.style.overflow;
    host.style.cssText = 'all:initial;position:fixed;top:0;left:0;right:0;bottom:0;z-index:2147483647;display:block;';
    const root = host.attachShadow({ mode: 'closed' });
    const style = document.createElement('style');
    style.textContent = `
      .page { position: fixed; inset: 0; overflow-y: auto; background: ${dark ? '#1b1a19' : '#f4efe6'}; color: ${dark ? '#e9e4da' : '#2a2622'};
        font: 19px/1.65 ui-serif, "New York", Georgia, serif; -webkit-font-smoothing: antialiased; }
      .col { max-width: 680px; margin: 0 auto; padding: 64px 28px 120px; }
      h1.t { font: 700 34px/1.2 ui-serif, "New York", Georgia, serif; margin: 0 0 8px; }
      .by { font: 13px/1.4 -apple-system, system-ui, sans-serif; opacity: .6; margin: 0 0 36px; }
      h1, h2, h3, h4 { line-height: 1.25; margin: 1.6em 0 .5em; } h2 { font-size: 25px; } h3 { font-size: 21px; }
      p, ul, ol, blockquote, pre, figure, table { margin: 0 0 1.1em; }
      a { color: ${dark ? '#f4a340' : '#c2521f'}; text-decoration: underline; text-underline-offset: 2px; }
      img { max-width: 100%; height: auto; border-radius: 8px; display: block; margin: 1.2em auto; }
      figcaption { font: 13px/1.4 -apple-system, system-ui, sans-serif; opacity: .65; text-align: center; }
      blockquote { border-left: 3px solid ${dark ? '#f4a340' : '#c2521f'}; padding-left: 16px; opacity: .9; }
      pre, code { font: 14px/1.5 ui-monospace, Menlo, monospace; } pre { overflow-x: auto; padding: 12px; border-radius: 8px; background: ${dark ? '#262422' : '#e9e2d6'}; }
      table { border-collapse: collapse; font-size: 16px; } td, th { border: 1px solid ${dark ? '#3a3734' : '#d8cfc0'}; padding: 6px 10px; }
      button.x { position: fixed; top: 14px; right: 18px; font: 600 12px -apple-system, system-ui, sans-serif; padding: 7px 12px; border-radius: 999px;
        border: 0; cursor: pointer; background: ${dark ? '#35322f' : '#e2d9ca'}; color: inherit; }
      button.x:focus-visible { outline: 2px solid ${dark ? '#f4a340' : '#c2521f'}; outline-offset: 2px; }`;
    const page = document.createElement('div'); page.className = 'page';
    const col = document.createElement('div'); col.className = 'col';
    const h = document.createElement('h1'); h.className = 't';
    const h1 = document.querySelector('h1');
    h.textContent = ((h1 && h1.innerText) || document.title || '').trim();
    const by = document.createElement('p'); by.className = 'by'; by.textContent = location.hostname.replace(/^www\./, '');
    const first = copy.querySelector('h1');
    if (first && first.textContent.trim() === h.textContent) first.remove();
    const x = document.createElement('button'); x.className = 'x'; x.textContent = close + ' (Esc)';
    const shut = () => { host.remove(); document.documentElement.style.overflow = host.dataset.overflow || ''; if (force) force.disabled = false;
      document.removeEventListener('keydown', onKey, true); window.__camReaderShut = null; };
    window.__camReaderShut = shut;
    const onKey = e => { if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); shut(); } };
    x.addEventListener('click', shut);
    document.addEventListener('keydown', onKey, true);
    col.append(h, by, copy); page.append(col, x); root.append(style, page);
    document.documentElement.appendChild(host);
    document.documentElement.style.overflow = 'hidden';
    return 'open';
    """#
}

/// A tab playing somewhere else: its name, play/pause, mute, and a click to go there.
struct NowPlayingCard: View {
    let model: BrowserModel
    let tab: Tab

    var body: some View {
        NowPlayingContent(model: model, tab: tab)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct NowPlayingContent: View {
    let model: BrowserModel
    let tab: Tab

    var body: some View {
        HStack(spacing: 8) {
            Button { Motion.run(Motion.snappy) { model.selectedID = tab.id } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "waveform").font(.system(size: 11, weight: .semibold))
                        .symbolEffect(.variableColor.iterative, isActive: !Motion.reduce)
                        .foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(tab.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        Text(tab.url?.host ?? "").font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .help("Go to the tab that's playing")
            Button { model.togglePlayback(tab) } label: {
                Image(systemName: "playpause.fill").font(.system(size: 11)).frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.pressable).help("Play or pause")
            Button { model.toggleMute(tab) } label: {
                Image(systemName: "speaker.slash.fill").font(.system(size: 11)).frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.pressable).help("Mute")
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
    }
}
