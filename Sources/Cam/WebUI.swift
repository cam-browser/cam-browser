import AppKit
import UserNotifications
import WebKit

// Things WebKit asks the *app* to do. Without these a page's "Choose file", alert/confirm,
// camera/microphone requests and notifications silently do nothing.

extension PopupDelegate {

    // MARK: file upload (<input type=file>)

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor ([URL]?) -> Void) {
        MainActor.assumeIsolated {
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = parameters.allowsMultipleSelection
            panel.canChooseDirectories = parameters.allowsDirectories
            panel.canChooseFiles = true
            panel.message = L("Choose a file for \(frame.securityOrigin.host)")
            if let window = webView.window {
                panel.beginSheetModal(for: window) { r in completionHandler(r == .OK ? panel.urls : nil) }
            } else {
                completionHandler(panel.runModal() == .OK ? panel.urls : nil)
            }
        }
    }

    // MARK: alert / confirm / prompt

    private func sheet(_ webView: WKWebView, frame: WKFrameInfo, text: String,
                       buttons: [String], field: NSTextField? = nil,
                       done: @escaping (NSApplication.ModalResponse) -> Void) {
        let a = NSAlert()
        let host = frame.securityOrigin.host
        a.messageText = host.isEmpty ? L("The page says") : L("\(host) says")
        a.informativeText = String(text.prefix(2000))
        buttons.forEach { a.addButton(withTitle: $0) }
        if let field { a.accessoryView = field; a.window.initialFirstResponder = field }
        if let window = webView.window {
            a.beginSheetModal(for: window, completionHandler: done)
        } else {
            done(a.runModal())
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor () -> Void) {
        MainActor.assumeIsolated {
            sheet(webView, frame: frame, text: message, buttons: [L("OK")]) { _ in completionHandler() }
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (Bool) -> Void) {
        MainActor.assumeIsolated {
            sheet(webView, frame: frame, text: message, buttons: [L("OK"), L("Cancel")]) {
                completionHandler($0 == .alertFirstButtonReturn)
            }
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor (String?) -> Void) {
        MainActor.assumeIsolated {
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
            field.stringValue = defaultText ?? ""
            sheet(webView, frame: frame, text: prompt, buttons: [L("OK"), L("Cancel")], field: field) {
                completionHandler($0 == .alertFirstButtonReturn ? field.stringValue : nil)
            }
        }
    }

    // MARK: camera & microphone

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) {
        MainActor.assumeIsolated {
            let host = origin.host
            let ask: String
            switch type {
            case .camera: ask = L("\(host) wants to use your camera.")
            case .microphone: ask = L("\(host) wants to use your microphone.")
            default: ask = L("\(host) wants to use your camera and microphone.")
            }
            let key = "\(host)|\(type.rawValue)"
            let isPrivate = model?.tabs.first { $0.webView === webView }?.isPrivate ?? false
            if let saved = SitePermissions.media[key] { decisionHandler(saved ? .grant : .deny); return }
            sheet(webView, frame: frame, text: ask,
                  buttons: [L("Allow"), L("Don't Allow")]) { r in
                let ok = r == .alertFirstButtonReturn
                if !isPrivate { SitePermissions.media[key] = ok }     // remembered for this site (never from a private tab)
                decisionHandler(ok ? .grant : .deny)
            }
        }
    }
}

/// Per-site decisions, saved in UserDefaults.
enum SitePermissions {
    static var media: [String: Bool] {
        get { UserDefaults.standard.dictionary(forKey: "mediaPermissions") as? [String: Bool] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "mediaPermissions") }
    }
    /// host → "granted" | "denied"
    static var notifications: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "notificationPermissions") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "notificationPermissions") }
    }
}

// MARK: - Site notifications → macOS Notification Center

/// Pages see a normal `Notification` API (a small page-world shim); Cam forwards each one to
/// macOS. Works while the tab is open — sites with permission are never put to sleep.
final class NotificationBridge: NSObject, WKScriptMessageHandler, UNUserNotificationCenterDelegate {
    weak var model: BrowserModel?
    init(model: BrowserModel) {
        self.model = model
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    /// Injected at document start in the page's own world, with this site's saved answer.
    static func shimJS() -> String {
        let perms = (try? JSONSerialization.data(withJSONObject: SitePermissions.notifications))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return """
        (() => {
          if (window.__camNotif) return; window.__camNotif = true;
          const post = m => { try { webkit.messageHandlers.camNotify.postMessage(m); } catch (e) {} };
          const saved = \(perms)[location.hostname];
          let perm = saved || 'default';
          class CamNotification extends EventTarget {
            constructor(title, opts) {
              super(); opts = opts || {};
              this.title = String(title); this.body = String(opts.body || ''); this.tag = String(opts.tag || '');
              this.onclick = null; this.onclose = null; this.onshow = null; this.onerror = null;
              if (perm === 'granted') post({ type: 'show', title: this.title, body: this.body, tag: this.tag });
            }
            close() {}
            static get permission() { return perm; }
            static requestPermission(cb) {
              return new Promise(res => {
                if (perm !== 'default') { cb && cb(perm); res(perm); return; }
                // Pages that ask on load (no click from you) get a silent "not now".
                if (navigator.userActivation && !navigator.userActivation.isActive) { cb && cb('default'); res('default'); return; }
                window.__camPermResolve = p => { perm = p; cb && cb(p); res(p); };
                post({ type: 'request' });
              });
            }
          }
          window.Notification = CamNotification;
          window.__camSetPerm = p => { perm = p; };
        })();
        """
    }

    static func userScript() -> WKUserScript {
        WKUserScript(source: shimJS(), injectionTime: .atDocumentStart, forMainFrameOnly: true)
    }

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated {
            guard message.frameInfo.isMainFrame, let webView = message.webView,
                  let host = webView.url?.host, let body = message.body as? [String: Any],
                  let type = body["type"] as? String else { return }
            // Notification Center keeps what it shows, so private tabs can't notify.
            if model?.tabs.first(where: { $0.webView === webView })?.isPrivate == true {
                if type == "request" { webView.evaluateJavaScript("window.__camPermResolve && window.__camPermResolve('denied')") }
                return
            }
            switch type {
            case "request":
                // Ask once per site; never stack sheets (a page could loop the request).
                if let saved = SitePermissions.notifications[host] {
                    webView.evaluateJavaScript("window.__camPermResolve && window.__camPermResolve('\(saved == "granted" ? "granted" : "denied")')")
                } else if webView.window?.attachedSheet == nil {
                    askPermission(host: host, webView: webView)
                }
            case "show":
                guard SitePermissions.notifications[host] == "granted" else { return }
                let tabID = model?.tabs.first { $0.webView === webView }?.id
                post(title: body["title"] as? String ?? host, body: body["body"] as? String ?? "",
                     host: host, tag: body["tag"] as? String ?? "", tabID: tabID)
            default: break
            }
        }
    }

    @MainActor private func askPermission(host: String, webView: WKWebView) {
        let a = NSAlert()
        a.messageText = L("\(host) wants to send notifications")
        a.informativeText = L("If you allow it, this site's notifications appear in macOS Notification Center. Works while the tab stays open.")
        a.addButton(withTitle: L("Allow"))
        a.addButton(withTitle: L("Don't Allow"))
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] r in
            let p = r == .alertFirstButtonReturn ? "granted" : "denied"
            var all = SitePermissions.notifications
            all[host] = p
            SitePermissions.notifications = all
            webView.evaluateJavaScript("window.__camPermResolve && window.__camPermResolve('\(p)')")
            self?.model?.installUserScripts()            // new loads see the saved answer
            if p == "granted" {
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
            }
        }
        if let w = webView.window { a.beginSheetModal(for: w, completionHandler: finish) } else { finish(a.runModal()) }
    }

    private func post(title: String, body: String, host: String, tag: String, tabID: UUID?) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.subtitle = host
        c.sound = .default
        if let tabID { c.userInfo = ["tab": tabID.uuidString] }
        let id = tag.isEmpty ? UUID().uuidString : "\(host)|\(tag)"   // same tag replaces the old one
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
    }

    // Show banners even while Cam is in front, unless you're already looking at that tab.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let tab = notification.request.content.userInfo["tab"] as? String
        DispatchQueue.main.async {
            let looking = NSApp.isActive && self.model?.selectedID?.uuidString == tab
            completionHandler(looking ? [] : [.banner, .sound])
        }
    }

    // Clicking a notification brings Cam forward on that tab.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let tab = response.notification.request.content.userInfo["tab"] as? String
        DispatchQueue.main.async {
            if let tab, let id = UUID(uuidString: tab), self.model?.tabs.contains(where: { $0.id == id }) == true {
                self.model?.selectedID = id
            }
            NSApp.activate()
            completionHandler()
        }
    }
}
