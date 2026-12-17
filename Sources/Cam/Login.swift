import WebKit

/// A login the page just submitted, waiting for "save?" (kept in memory only).
struct PendingLogin: Equatable {
    let url: URL
    let username: String
    let password: String
}

/// Login-form detection, fill and capture. Runs in Cam's own JS world ("cam"),
/// which page scripts can't see or tamper with.
enum Login {
    static let world = WKContentWorld.world(name: "cam")

    static let detectJS = #"""
    (() => {
      if (window.__camLogin) return; window.__camLogin = true;
      const post = m => { try { webkit.messageHandlers.camLogin.postMessage(m); } catch (e) {} };
      const visible = el => { const r = el.getBoundingClientRect();
        return r.width > 0 && r.height > 0 && getComputedStyle(el).visibility !== 'hidden'; };
      // Really on screen: not faded out, off to the side, or inside a closed/inert dialog.
      const shown = el => visible(el) && !el.disabled && !el.closest('[inert],[aria-hidden=true]') &&
        (!el.checkVisibility || el.checkVisibility({ opacityProperty: true, visibilityProperty: true })) &&
        el.getBoundingClientRect().right > 0;
      const pwFields = () => [...document.querySelectorAll('input[type=password]')].filter(visible);
      const userLike = () => [...document.querySelectorAll(
        'input[autocomplete~=username],input[type=email],input[name*=user i],input[name*=email i],input[id*=user i],input[id*=email i]')]
        .filter(el => visible(el) && el.type !== 'password' && el.type !== 'hidden');
      window.__camUserFor = pw => {
        const scope = pw.form || document;
        const inputs = [...scope.querySelectorAll('input')].filter(i => visible(i) && /^(text|email|tel|)$/.test(i.type));
        const before = inputs.filter(i => i.compareDocumentPosition(pw) & Node.DOCUMENT_POSITION_FOLLOWING);
        return before.pop() || null;
      };
      // An e-mail box alone is not a sign-in: settings, newsletter and contact forms have one too.
      const loginWords = /(?<!b)log[io]n|(?<![a-z])log[-_ ]in(?![a-z])|(?<![a-z])sign[-_ ]?[io]n(?!g)|(?<![a-z])auth(?!or)|\bsso\b|giri[sş]|oturum/i;
      const signsIn = el => {
        const auto = (el.getAttribute('autocomplete') || '').toLowerCase().split(/\s+/);
        if (auto.includes('username') || auto.includes('webauthn')) return true;
        const f = el.form;
        return loginWords.test([location.hostname, location.pathname, el.name, el.id,
          f && f.id, f && f.getAttribute('name'), f && f.getAttribute('action'), f && f.className].join(' '));
      };
      // A field Cam has filled needs no second offer, unless the page empties it again.
      const open = el => shown(el) && !el.readOnly && !(el.__camFilled && el.value);
      const newPassword = el => /new-password/i.test(el.getAttribute('autocomplete') || '');
      let last = null;
      const scan = () => {
        const all = pwFields().filter(shown), pw = all.filter(p => !newPassword(p));
        const has = all.length ? pw.some(open) : userLike().some(u => open(u) && signsIn(u));
        if (has !== last) { last = has; post({ type: 'form', has }); }
      };
      const capture = () => {
        const pw = pwFields().find(p => p.value);
        if (pw) { const u = window.__camUserFor(pw); post({ type: 'submit', username: u ? u.value : '', password: pw.value }); return; }
        const u = userLike().find(i => i.value);
        if (u) post({ type: 'user', username: u.value });   // first step of two-step sign-ins
      };
      // Only real user actions (a page script can't fake a "save this password?").
      document.addEventListener('submit', e => { if (e.isTrusted) capture(); }, true);
      document.addEventListener('click', e => {
        if (e.isTrusted && e.target.closest && e.target.closest('button,input[type=submit],[role=button]')) capture();
      }, true);
      document.addEventListener('keydown', e => {
        if (e.isTrusted && e.key === 'Enter' && e.target && e.target.tagName === 'INPUT') capture();
      }, true);
      // Throttled, not debounced: a page that never stops moving must still be looked at.
      let t = null; const soon = () => { if (t === null) t = setTimeout(() => { t = null; scan(); }, 300); };
      window.__camLoginScan = soon;
      new MutationObserver(soon).observe(document.documentElement, { childList: true, subtree: true, attributes: true,
        attributeFilter: ['type', 'style', 'class', 'hidden', 'open', 'inert', 'aria-hidden', 'disabled', 'readonly'] });
      for (const e of ['transitionend', 'animationend', 'input']) document.addEventListener(e, soon, true);
      addEventListener('popstate', soon);
      addEventListener('pageshow', e => { if (e.persisted) { last = null; soon(); } });
      scan();
    })();
    """#

    /// Fills the visible login form. `username` and `password` arrive as arguments.
    static let fillJS = #"""
    const host = location.hostname.toLowerCase();
    const local = host === 'localhost' || host === '127.0.0.1' || host === '[::1]';
    if (!(location.protocol === 'https:' || (location.protocol === 'http:' && local))) return { user: false, pass: false };
    if (!(host === site || host.endsWith('.' + site))) return { user: false, pass: false };
    const visible = el => { const r = el.getBoundingClientRect();
      return r.width > 0 && r.height > 0 && getComputedStyle(el).visibility !== 'hidden'; };
    const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
    const put = (el, v) => { el.focus(); setter.call(el, v); el.__camFilled = true;
      el.dispatchEvent(new Event('input', { bubbles: true })); el.dispatchEvent(new Event('change', { bubbles: true })); };
    const pw = [...document.querySelectorAll('input[type=password]')].find(visible);
    let u = pw && window.__camUserFor ? window.__camUserFor(pw) : null;
    if (!u) u = [...document.querySelectorAll(
      'input[autocomplete~=username],input[type=email],input[name*=user i],input[name*=email i]')].find(visible) || null;
    if (u && username) { if (u.value !== username) put(u, username); else u.__camFilled = true; }
    if (pw) put(pw, password);
    if (window.__camLoginScan) window.__camLoginScan();
    return { user: !!u, pass: !!pw };
    """#

    static func install(on ucc: WKUserContentController, handler: WKScriptMessageHandler) {
        ucc.removeScriptMessageHandler(forName: "camLogin", contentWorld: world)
        ucc.add(handler, contentWorld: world, name: "camLogin")
    }

    static var userScript: WKUserScript {
        WKUserScript(source: detectJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world)
    }
}

/// Receives login-form messages from pages and updates the matching tab.
final class LoginMessageHandler: NSObject, WKScriptMessageHandler {
    weak var model: BrowserModel?
    init(model: BrowserModel) { self.model = model }

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated {
            guard message.frameInfo.isMainFrame,
                  let model, let tab = model.tab(for: message.webView),
                  let body = message.body as? [String: Any], let type = body["type"] as? String,
                  // Use the URL WebKit reports, never anything the page claims.
                  let url = message.webView?.url, let site = Vault.eligible(url),
                  // The frame that sent the message must really be that site (not a page still on screen
                  // while another URL loads).
                  Vault.site(message.frameInfo.securityOrigin.host) == site else { return }
            switch type {
            case "form":
                tab.loginFormPresent = (body["has"] as? Bool) ?? false
                if tab.loginFormPresent, TabSettings.shared.offerToFillPasswords { Vault.shared.loadIfNeeded() }
            case "user":
                if let u = body["username"] as? String, !u.isEmpty { tab.lastUsername = u }
            case "submit":
                guard TabSettings.shared.offerToSavePasswords else { return }
                guard let pw = body["password"] as? String, !pw.isEmpty else { return }
                var user = (body["username"] as? String) ?? ""
                if user.isEmpty { user = tab.lastUsername ?? "" }
                guard !Vault.shared.isKnown(url: url, username: user, password: pw) else { return }
                tab.pendingSave = PendingLogin(url: url, username: user, password: pw)
            default:
                break
            }
        }
    }
}
