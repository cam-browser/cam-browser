import SwiftUI
import WebKit

// Hide an element: click a part of a page (a banner, a sidebar, a "sign up" box) and it's gone,
// and stays gone on that site. The rules are plain CSS selectors kept on this Mac.

@MainActor @Observable
final class HiddenElements {
    static let shared = HiddenElements()
    /// Site (without "www.") → CSS selectors hidden there.
    private(set) var rules: [String: [String]] = [:]

    private static let file = AppIdentity.supportDir.appendingPathComponent("hidden-elements.json")

    init() {
        if let data = try? Data(contentsOf: Self.file),
           let d = try? JSONDecoder().decode([String: [String]].self, from: data) { rules = d }
    }

    static func key(_ host: String?) -> String? {
        guard var h = host?.lowercased(), !h.isEmpty else { return nil }
        if h.hasPrefix("www.") { h.removeFirst(4) }
        return h
    }

    func count(for host: String?) -> Int { Self.key(host).flatMap { rules[$0]?.count } ?? 0 }

    func add(_ selector: String, host: String?) {
        guard let k = Self.key(host), !selector.isEmpty, selector.count <= 300,
              !selector.contains("{"), !selector.contains("}"), !selector.contains("<") else { return }
        var list = rules[k] ?? []
        guard !list.contains(selector), list.count < 200 else { return }
        list.append(selector)
        rules[k] = list
        save()
    }

    func clear(host: String?) {
        guard let k = Self.key(host) else { return }
        rules[k] = nil
        save()
    }

    private func save() {
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(rules).write(to: Self.file, options: .atomic)
    }

    /// Applies the saved rules as each page loads. nil when nothing is hidden anywhere.
    var userScript: WKUserScript? {
        guard !rules.isEmpty, let data = try? JSONEncoder().encode(rules), let json = String(data: data, encoding: .utf8) else { return nil }
        let js = """
        (() => {
          const list = (\(json))[location.hostname.replace(/^www\\./, '')];
          if (!list || !list.length || document.getElementById('cam-hidden')) return;
          const st = document.createElement('style'); st.id = 'cam-hidden';
          st.textContent = list.map(s => s + '{display:none!important}').join('\\n');
          (document.head || document.documentElement).appendChild(st);
        })();
        """
        return WKUserScript(source: js, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: Login.world)
    }

    /// Pick mode: the element under the pointer is outlined; a click hides it; Esc ends.
    static let pickJS = #"""
    if (window.__camHideOff) { window.__camHideOff(); return 'off'; }
    const post = m => { try { webkit.messageHandlers.camHide.postMessage(m); } catch (e) {} };
    const box = document.createElement('div');
    box.style.cssText = 'position:fixed;z-index:2147483646;pointer-events:none;border:2px solid #f26b3a;background:rgba(242,107,58,.18);border-radius:6px;display:none;box-sizing:border-box';
    const tip = document.createElement('div');
    tip.textContent = label;
    tip.style.cssText = 'position:fixed;z-index:2147483647;top:12px;left:50%;transform:translateX(-50%);pointer-events:none;font:600 13px -apple-system,system-ui,sans-serif;color:#fff;background:rgba(30,26,24,.92);padding:8px 14px;border-radius:999px;box-shadow:0 4px 18px rgba(0,0,0,.3)';
    document.documentElement.append(box, tip);
    const good = s => s && s.length < 40 && !/\d{3,}/.test(s);
    const part = el => {
      if (el.id && good(el.id)) return '#' + CSS.escape(el.id);
      let p = el.tagName.toLowerCase();
      const cls = [...el.classList].filter(good).slice(0, 3);
      if (cls.length) p += cls.map(c => '.' + CSS.escape(c)).join('');
      const same = el.parentElement ? [...el.parentElement.children].filter(x => x.tagName === el.tagName) : [];
      if (same.length > 1) p += ':nth-of-type(' + (same.indexOf(el) + 1) + ')';
      return p;
    };
    const selector = el => {
      const parts = [];
      for (let e = el, i = 0; e && i < 6 && e !== document.body && e !== document.documentElement; e = e.parentElement, i++) {
        const p = part(e); parts.unshift(p);
        if (p[0] === '#') break;
        try { if (document.querySelectorAll(parts.join(' > ')).length === 1) break; } catch (x) {}
      }
      return parts.join(' > ');
    };
    let cur = null;
    const move = e => {
      const el = document.elementFromPoint(e.clientX, e.clientY);
      if (!el || el === document.documentElement || el === document.body || el === box || el === tip) { box.style.display = 'none'; cur = null; return; }
      cur = el;
      const r = el.getBoundingClientRect();
      box.style.display = 'block';
      box.style.left = r.left + 'px'; box.style.top = r.top + 'px'; box.style.width = r.width + 'px'; box.style.height = r.height + 'px';
    };
    const stop = e => { e.preventDefault(); e.stopPropagation(); e.stopImmediatePropagation(); };
    const click = e => {
      stop(e);
      // The element under the click itself (the pointer may not have moved since pick mode began).
      const at = document.elementFromPoint(e.clientX, e.clientY);
      if (at && at !== document.documentElement && at !== document.body && at !== box && at !== tip) cur = at;
      if (!cur) return;
      const s = selector(cur);
      cur.style.setProperty('display', 'none', 'important');
      box.style.display = 'none'; cur = null;
      if (s) post({ selector: s });
    };
    const key = e => { if (e.key === 'Escape') { stop(e); window.__camHideOff(); } };
    const events = [['mousemove', move], ['click', click], ['mousedown', stop], ['mouseup', stop], ['keydown', key]];
    events.forEach(([n, f]) => document.addEventListener(n, f, true));
    window.__camHideOff = () => {
      events.forEach(([n, f]) => document.removeEventListener(n, f, true));
      box.remove(); tip.remove(); window.__camHideOff = null; post({ done: true });
    };
    return 'on';
    """#
}

/// Receives the selector of each element the user hid.
final class HideHandler: NSObject, WKScriptMessageHandler {
    weak var model: BrowserModel?
    init(model: BrowserModel) { self.model = model }

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated {
            guard let model, message.frameInfo.isMainFrame, let tab = model.tab(for: message.webView),
                  let body = message.body as? [String: Any] else { return }
            if let s = body["selector"] as? String {
                // Private tabs: hidden for now, never written down.
                guard !tab.isPrivate else { return }
                // The address Cam shows, not anything the page says about itself.
                HiddenElements.shared.add(s, host: tab.webView.url?.host)
                model.installUserScripts()
                model.showToast(L("Hidden. It stays hidden on this site."))
            }
        }
    }
}

extension BrowserModel {
    /// Turns pick mode on (or off) on the page in front.
    func hideElement() {
        guard let tab = selected, tab.url != nil, !tab.isAsleep, ["http", "https"].contains(tab.url?.scheme ?? "") else { return }
        tab.webView.window?.makeFirstResponder(tab.webView)
        Task {
            _ = try? await tab.webView.callAsyncJavaScript(HiddenElements.pickJS,
                arguments: ["label": L("Click what you want gone. Esc when you're done.")], in: nil, contentWorld: Login.world)
        }
    }

    var hiddenHere: Int { HiddenElements.shared.count(for: selected?.url?.host) }

    /// Everything hidden on this site comes back.
    func showHiddenElements() {
        guard let tab = selected, hiddenHere > 0 else { return }
        HiddenElements.shared.clear(host: tab.url?.host)
        installUserScripts()
        tab.webView.reload()
        showToast(L("Hidden elements are back"))
    }
}
