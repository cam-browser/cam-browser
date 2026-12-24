import AppKit
import WebKit

/// One file being downloaded into ~/Downloads.
@MainActor @Observable
final class DownloadItem: Identifiable {
    enum State { case running, done, failed }
    let id = UUID()
    var filename: String
    var destination: URL?
    var source: URL?
    var progress = 0.0
    var state = State.running
    @ObservationIgnored var observation: NSKeyValueObservation?

    init(filename: String) { self.filename = filename }

    func reveal() {
        guard let destination else { return }
        if state == .done { NSWorkspace.shared.activateFileViewerSelecting([destination]) }
    }
}

/// Navigation delegate shared by all tabs: decides what becomes a download and runs it.
final class NavigationHandler: NSObject, WKNavigationDelegate, WKDownloadDelegate {
    weak var model: BrowserModel?
    private var items: [ObjectIdentifier: DownloadItem] = [:]
    init(model: BrowserModel) { self.model = model }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 preferences: WKWebpagePreferences,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        if navigationAction.targetFrame?.isMainFrame == true, navigationAction.navigationType != .reload {
            MainActor.assumeIsolated { model?.tab(for: webView)?.pendingMainFrameMethod = navigationAction.request.httpMethod ?? "GET" }
        }
        // ⌘-click or middle-click on a link: a new tab behind this one (⌘⇧-click: in front).
        // WebKit reports the middle button as 4 (a button mask), not NSEvent's 2.
        if navigationAction.navigationType == .linkActivated,
           navigationAction.modifierFlags.contains(.command) || navigationAction.buttonNumber == 4,
           let url = navigationAction.request.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            decisionHandler(.cancel, preferences)
            let front = navigationAction.modifierFlags.contains(.shift)
            MainActor.assumeIsolated {
                let opener = model?.tab(for: webView)
                model?.newTab(url: url, select: front, isPrivate: opener?.isPrivate ?? false, after: opener)
            }
            return
        }
        // ⇧-click: a Peek over the page. ⌥-click: beside the page, in Split View.
        if navigationAction.navigationType == .linkActivated, navigationAction.targetFrame?.isMainFrame != false,
           navigationAction.modifierFlags.intersection([.shift, .option, .command, .control]) == .shift
            || navigationAction.modifierFlags.intersection([.shift, .option, .command, .control]) == .option,
           let url = navigationAction.request.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            decisionHandler(.cancel, preferences)
            let peek = navigationAction.modifierFlags.contains(.shift)
            MainActor.assumeIsolated {
                guard let model, let opener = model.tab(for: webView) else { return }
                if model.peek?.id == opener.id { opener.load(url); return }      // inside a Peek, links just open
                if peek { model.openPeek(url, from: opener) } else { model.openInSplit(url, beside: opener) }
            }
            return
        }
        // Strip tracking parameters from page loads: cancel and load the clean address instead.
        if MainActor.assumeIsolated({ model?.cleanLinksEnabled ?? false }),
           navigationAction.targetFrame?.isMainFrame == true, !navigationAction.shouldPerformDownload,
           let url = navigationAction.request.url, let clean = Privacy.cleaned(url),
           navigationAction.request.httpMethod?.uppercased() != "POST" {
            decisionHandler(.cancel, preferences)
            var req = navigationAction.request
            req.url = clean
            webView.load(req)
            return
        }
        // Other apps' links: never open silently. Only from the main frame after a click.
        if let url = navigationAction.request.url, let scheme = url.scheme?.lowercased(),
           !["http", "https", "about", "data", "blob", "file", "javascript", "cam"].contains(scheme) {
            decisionHandler(.cancel, preferences)
            if navigationAction.targetFrame?.isMainFrame != false, navigationAction.navigationType == .linkActivated {
                MainActor.assumeIsolated { Self.confirmExternal(url, in: webView) }
            }
            return
        }
        decisionHandler(navigationAction.shouldPerformDownload ? .download : .allow, preferences)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
        let disposition = (navigationResponse.response as? HTTPURLResponse)?
            .value(forHTTPHeaderField: "Content-Disposition")?.lowercased() ?? ""
        let isAttachment = disposition.hasPrefix("attachment")
        decisionHandler(navigationResponse.canShowMIMEType && !isAttachment ? .allow : .download)
    }

    /// A new page is on screen: the vault/agent locks of the previous page no longer apply.
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        MainActor.assumeIsolated {
            guard let tab = model?.tab(for: webView) else { return }
            tab.vaultFilledSinceNav = false
            tab.agentScriptedSinceNav = false
            tab.commitURL()
            // Only a load that really replaced the page counts (a ⌘-clicked or cancelled link never gets here).
            if let m = tab.pendingMainFrameMethod { tab.lastMainFrameMethod = m; tab.pendingMainFrameMethod = nil }
            tab.lookReport = [:]
            model?.lookCommitted(tab)
            if model?.selected?.id == tab.id {
                model?.syncAddressBar(to: tab.url)
                // Opened from a field that let go of the keyboard (address bar, start page): the page takes it.
                if let w = webView.window, w.firstResponder === w { model?.focusPage() }
            }
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        MainActor.assumeIsolated { model?.pageCrashed(webView) }
    }

    /// A site asks for a user name and password (HTTP authentication). Only for the page's own host:
    /// an image or frame from somewhere else can't put up a login window.
    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
                 completionHandler: @escaping @MainActor @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        MainActor.assumeIsolated {
            guard SiteLogin.methods.contains(space.authenticationMethod), !space.isProxy(),
                  space.host == webView.url?.host,
                  let window = webView.window, window.attachedSheet == nil else {
                completionHandler(.performDefaultHandling, nil)
                return
            }
            SiteLogin.ask(space, failed: challenge.previousFailureCount > 0, in: window) { credential in
                completionHandler(credential == nil ? .performDefaultHandling : .useCredential, credential)
            }
        }
    }

    /// A page that couldn't load: show why (certificate problems get a clear warning, no bypass).
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let e = error as NSError
        if e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled { return }
        if e.domain == "WebKitErrorDomain" && (e.code == 102 || e.code == 204) { return }   // interrupted / plug-in
        guard let failing = (e.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? webView.url,
              ["http", "https"].contains(failing.scheme ?? "") else { return }
        let certCodes = [NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate,
                         NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid,
                         NSURLErrorClientCertificateRejected, NSURLErrorSecureConnectionFailed]
        let cert = e.domain == NSURLErrorDomain && certCodes.contains(e.code)
        MainActor.assumeIsolated {
            let title = cert ? L("This connection isn't private") : L("Cam can't open this page")
            let body = cert
                ? L("The site's certificate isn't valid, so someone could be pretending to be \(failing.host ?? "this site") or reading what you send. Cam won't load it.")
                : e.localizedDescription
            webView.loadSimulatedRequest(URLRequest(url: failing), responseHTML: ErrorPage.html(title: title, body: body, warning: cert))
        }
    }

    /// Links to other apps (mailto:, zoommtg:, facetime:…): ask before opening them.
    @MainActor static func confirmExternal(_ url: URL, in webView: WKWebView) {
        guard webView.window?.attachedSheet == nil,
              let app = NSWorkspace.shared.urlForApplication(toOpen: url) else { return }
        let name = FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
        let a = NSAlert()
        a.messageText = L("Open \(name)?")
        a.informativeText = L("\(webView.url?.host ?? "This page") wants to open \(name) (\(url.scheme ?? "")://).")
        a.addButton(withTitle: L("Open"))
        a.addButton(withTitle: L("Cancel"))
        let go: (NSApplication.ModalResponse) -> Void = { r in if r == .alertFirstButtonReturn { NSWorkspace.shared.open(url) } }
        if let w = webView.window { a.beginSheetModal(for: w, completionHandler: go) } else { go(a.runModal()) }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    // MARK: WKDownloadDelegate

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping @MainActor (URL?) -> Void) {
        MainActor.assumeIsolated {
            let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
            // Only a plain file name: never a path the server chose.
            var name = (suggestedFilename as NSString).lastPathComponent.replacingOccurrences(of: ":", with: "-")
            // Invisible and direction-changing characters can disguise "fdp.app" as "ppa.pdf".
            name = String(String.UnicodeScalarView(name.unicodeScalars.filter {
                ![.control, .format, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory)
            }))
            while name.hasPrefix(".") { name.removeFirst() }
            let dest = Self.uniqueURL(in: dir, name: name.isEmpty ? "download" : name)
            let item = DownloadItem(filename: dest.lastPathComponent)
            item.destination = dest
            item.source = download.originalRequest?.url
            item.observation = download.progress.observe(\.fractionCompleted) { [weak item] p, _ in
                Task { @MainActor in item?.progress = p.fractionCompleted }
            }
            items[ObjectIdentifier(download)] = item
            model?.downloads.insert(item, at: 0)
            completionHandler(dest)
        }
    }

    func downloadDidFinish(_ download: WKDownload) {
        MainActor.assumeIsolated {
            if let item = items.removeValue(forKey: ObjectIdentifier(download)) {
                item.state = .done
                item.progress = 1
                item.observation = nil
                // Gatekeeper must check downloaded apps/scripts: mark the file as downloaded from the web.
                if let dest = item.destination, !Self.quarantine(dest, from: item.source) {
                    BrowserModel.current?.showToast(L("macOS couldn't mark \(dest.lastPathComponent) as a web download, so it won't be checked when opened."))
                }
                // Bounce the Downloads stack in the Dock, like Safari.
                if let dest = item.destination {
                    DistributedNotificationCenter.default().post(
                        name: .init("com.apple.DownloadFileFinished"), object: dest.path)
                }
            }
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        MainActor.assumeIsolated {
            if let item = items.removeValue(forKey: ObjectIdentifier(download)) {
                item.state = .failed
                item.observation = nil
            }
        }
    }

    @discardableResult
    static func quarantine(_ file: URL, from source: URL?) -> Bool {
        var props: [String: Any] = [kLSQuarantineAgentNameKey as String: "Cam",
                                    kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String]
        if let source, ["http", "https"].contains(source.scheme ?? "") { props[kLSQuarantineDataURLKey as String] = source }
        var url = file
        var values = URLResourceValues()
        values.quarantineProperties = props
        do { try url.setResourceValues(values); return true } catch { return false }
    }

    /// "file.pdf" → "file (1).pdf" if taken.
    static func uniqueURL(in dir: URL, name: String) -> URL {
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var url = dir.appendingPathComponent(name)
        var n = 1
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent(ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)")
            n += 1
        }
        return url
    }
}

/// Built-in error page (no scripts, no remote resources).
enum ErrorPage {
    static func html(title: String, body: String, warning: Bool) -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        return """
        <!doctype html><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
        <title>\(esc(title))</title>
        <style>body{font:15px -apple-system,system-ui;margin:0;display:grid;place-items:center;height:100vh;color:#222;background:#f6f6f7}
        @media(prefers-color-scheme:dark){body{color:#eee;background:#1d1d1f}}
        main{max-width:520px;padding:32px}h1{font-size:24px;margin:0 0 12px}.w{color:#d70015}p{line-height:1.5;opacity:.85}</style>
        <main><h1 class="\(warning ? "w" : "")">\(warning ? "⚠︎ " : "")\(esc(title))</h1><p>\(esc(body))</p></main>
        """
    }
}
