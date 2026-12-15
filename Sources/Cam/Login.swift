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
      let last = null;
      const scan = () => {
        const has = pwFields().length > 0 || userLike().length > 0;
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
      let t; new MutationObserver(() => { clearTimeout(t); t = setTimeout(scan, 300); })
        .observe(document.documentElement, { childList: true, subtree: true, attributes: true, attributeFilter: ['type', 'style', 'class'] });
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
    const put = (el, v) => { el.focus(); setter.call(el, v);
      el.dispatchEvent(new Event('input', { bubbles: true })); el.dispatchEvent(new Event('change', { bubbles: true })); };
    const pw = [...document.querySelectorAll('input[type=password]')].find(visible);
    let u = pw && window.__camUserFor ? window.__camUserFor(pw) : null;
    if (!u) u = [...document.querySelectorAll(
      'input[autocomplete~=username],input[type=email],input[name*=user i],input[name*=email i]')].find(visible) || null;
    if (u && username && !u.value) put(u, username);
    else if (u && username && u.value !== username) put(u, username);
    if (pw) put(pw, password);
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
                  let model, let tab = model.tabs.first(where: { $0.webView === message.webView }),
                  let body = message.body as? [String: Any], let type = body["type"] as? String,
                  // Use the URL WebKit reports, never anything the page claims.
                  let url = message.webView?.url, let site = Vault.eligible(url),
                  // The frame that sent the message must really be that site (not a page still on screen
                  // while another URL loads).
                  Vault.site(message.frameInfo.securityOrigin.host) == site else { return }
            switch type {
            case "form":
                tab.loginFormPresent = (body["has"] as? Bool) ?? false
                if tab.loginFormPresent { Vault.shared.loadIfNeeded() }
            case "user":
                if let u = body["username"] as? String, !u.isEmpty { tab.lastUsername = u }
            case "submit":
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
