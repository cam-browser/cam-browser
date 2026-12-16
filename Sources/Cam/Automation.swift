import AppKit
import WebKit

/// Browser automation for the control port: a numbered map of the page's
/// interactive elements, plus *real* AppKit mouse/keyboard events delivered to the
/// WKWebView, so pages see trusted events (isTrusted == true), unlike element.click().
@MainActor
enum Automation {

    // MARK: page map

    /// Tags every visible interactive element with data-cam-ref="N" and lists them.
    /// Password field values are never returned.
    static let pageMapJS = #"""
    const sel = 'a[href],button,input,textarea,select,summary,[role=button],[role=link],[role=checkbox],[role=radio],[role=switch],[role=tab],[role=menuitem],[role=option],[role=textbox],[role=combobox],[role=searchbox],[contenteditable=""],[contenteditable=true],[onclick],[tabindex]:not([tabindex="-1"])';
    const query = (q || '').toLowerCase();
    document.querySelectorAll('[data-cam-ref]').forEach(e => e.removeAttribute('data-cam-ref'));
    const out = []; let n = 0;
    for (const el of document.querySelectorAll(sel)) {
      const r = el.getBoundingClientRect(), st = getComputedStyle(el);
      if (r.width < 2 || r.height < 2 || st.visibility === 'hidden' || st.display === 'none' || el.disabled) continue;
      const name = (el.getAttribute('aria-label') || el.innerText || (el.type === 'password' || (typeof hideValues !== 'undefined' && hideValues) ? '' : el.value) ||
                    el.placeholder || el.title || el.alt || el.name || '').trim().replace(/\s+/g, ' ').slice(0, 80);
      if (query && !name.toLowerCase().includes(query)) continue;
      n++; el.setAttribute('data-cam-ref', String(n));
      const item = { ref: n, tag: el.tagName.toLowerCase(), name, inView: r.bottom > 0 && r.top < innerHeight };
      const role = el.getAttribute('role'); if (role) item.role = role;
      if (el.type && el.tagName !== 'BUTTON') item.type = el.type;
      if (el.href) item.href = el.href.slice(0, 120);
      if (!(typeof hideValues !== 'undefined' && hideValues) && 'value' in el && el.tagName !== 'BUTTON' && el.type !== 'password' && el.value) item.value = String(el.value).slice(0, 80);
      if (el.type === 'checkbox' || el.type === 'radio') item.checked = el.checked;
      out.push(item);
      if (n >= 400) break;
    }
    return { url: location.href, title: document.title, scrollY: Math.round(scrollY),
             pageHeight: document.documentElement.scrollHeight, count: n, elements: out };
    """#

    /// Scrolls the element into view and returns its center in viewport CSS pixels.
    static let locateJS = #"""
    const el = document.querySelector(`[data-cam-ref="${ref}"]`);
    if (!el) return null;
    el.scrollIntoView({ block: 'center', inline: 'center' });
    await new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)));
    const r = el.getBoundingClientRect();
    return { x: r.left + r.width / 2, y: r.top + r.height / 2 };
    """#

    /// A tab must be on screen (in the window) to receive real events.
    static func bringToFront(_ tab: Tab, model: BrowserModel) async {
        // WebKit only routes input to the key window, so Cam must be in front.
        if !NSApp.isActive || !(tab.webView.window?.isKeyWindow ?? false) {
            NSApp.activate()
            tab.webView.window?.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(250))
        }
        if model.selected?.id != tab.id {
            model.selectedID = tab.id
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    static func locate(ref: Int, in webView: WKWebView) async throws -> CGPoint? {
        let v = try await webView.callAsyncJavaScript(locateJS, arguments: ["ref": ref], contentWorld: .page)
        guard let d = v as? [String: Any], let x = d["x"] as? Double, let y = d["y"] as? Double else { return nil }
        return CGPoint(x: x, y: y)
    }

    // MARK: mouse

    /// Real click at a viewport CSS-pixel point.
    static func click(_ webView: WKWebView, css: CGPoint, count: Int = 1, flags: NSEvent.ModifierFlags = []) async -> Bool {
        guard let window = webView.window else { return false }
        let scale = webView.pageZoom * webView.magnification
        var p = CGPoint(x: css.x * scale, y: css.y * scale)
        if !webView.isFlipped { p.y = webView.bounds.height - p.y }
        let loc = webView.convert(p, to: nil)
        window.makeFirstResponder(webView)

        func event(_ type: NSEvent.EventType, clicks: Int) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: loc, modifierFlags: flags,
                               timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                               clickCount: clicks, pressure: type == .leftMouseUp ? 0 : 1)
        }
        if let e = event(.mouseMoved, clicks: 0) { webView.mouseMoved(with: e) }
        try? await Task.sleep(for: .milliseconds(40))
        for i in 1...max(1, count) {
            if let e = event(.leftMouseDown, clicks: i) { webView.mouseDown(with: e) }
            try? await Task.sleep(for: .milliseconds(40))
            if let e = event(.leftMouseUp, clicks: i) { webView.mouseUp(with: e) }
            try? await Task.sleep(for: .milliseconds(40))
        }
        return true
    }

    // MARK: keyboard

    /// Types text into whatever has focus, as real text input.
    static func type(_ webView: WKWebView, text: String) {
        webView.window?.makeFirstResponder(webView)
        webView.insertText(text)
    }

    private static let keyCodes: [String: (UInt16, String)] = {
        func fn(_ v: Int) -> String { String(Character(UnicodeScalar(v)!)) }
        var m: [String: (UInt16, String)] = [
            "enter": (36, "\r"), "return": (36, "\r"), "tab": (48, "\t"), "escape": (53, "\u{1b}"),
            "esc": (53, "\u{1b}"), "backspace": (51, "\u{7f}"), "delete": (117, fn(NSDeleteFunctionKey)),
            "space": (49, " "), "up": (126, fn(NSUpArrowFunctionKey)), "down": (125, fn(NSDownArrowFunctionKey)),
            "left": (123, fn(NSLeftArrowFunctionKey)), "right": (124, fn(NSRightArrowFunctionKey)),
            "pageup": (116, fn(NSPageUpFunctionKey)), "pagedown": (121, fn(NSPageDownFunctionKey)),
            "home": (115, fn(NSHomeFunctionKey)), "end": (119, fn(NSEndFunctionKey)),
        ]
        let letters: [(String, UInt16)] = [("a",0),("s",1),("d",2),("f",3),("h",4),("g",5),("z",6),("x",7),
            ("c",8),("v",9),("b",11),("q",12),("w",13),("e",14),("r",15),("y",16),("t",17),("1",18),("2",19),
            ("3",20),("4",21),("6",22),("5",23),("9",25),("7",26),("8",28),("0",29),("o",31),("u",32),("i",34),
            ("p",35),("l",37),("j",38),("k",40),("n",45),("m",46)]
        for (c, code) in letters { m[c] = (code, c) }
        return m
    }()

    /// Presses a key such as "enter", "tab", "down", "cmd+a", "shift+tab".
    static func press(_ webView: WKWebView, combo: String) -> Bool {
        guard let window = webView.window else { return false }
        var parts = combo.lowercased().split(separator: "+").map(String.init)
        guard let keyName = parts.popLast(), let (code, chars) = keyCodes[keyName] else { return false }
        var flags: NSEvent.ModifierFlags = []
        for p in parts {
            switch p {
            case "cmd", "command", "meta": flags.insert(.command)
            case "shift": flags.insert(.shift)
            case "alt", "option", "opt": flags.insert(.option)
            case "ctrl", "control": flags.insert(.control)
            default: return false
            }
        }
        window.makeFirstResponder(webView)
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil,
                                           characters: chars, charactersIgnoringModifiers: chars,
                                           isARepeat: false, keyCode: code) else { continue }
            if type == .keyDown {
                // ⌘-shortcuts (select all, copy, paste) go through the menu/key-equivalent path.
                if flags.contains(.command), webView.performKeyEquivalent(with: e) { continue }
                webView.keyDown(with: e)
            } else {
                webView.keyUp(with: e)
            }
        }
        return true
    }

    // MARK: waiting

    /// Waits until the tab stops loading (or the timeout passes).
    static func waitForLoad(_ tab: Tab, timeout: Double) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        try? await Task.sleep(for: .milliseconds(150))
        while tab.webView.isLoading && Date() < deadline {
            try? await Task.sleep(for: .milliseconds(150))
        }
        try? await Task.sleep(for: .milliseconds(250))
        return !tab.webView.isLoading
    }
}
