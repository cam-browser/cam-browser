import AppKit
import Network
import Security
import WebKit

/// Tiny HTTP control port on 127.0.0.1 so an AI agent (or a script) can drive Cam.
/// OFF by default: it runs only while Settings → Agents → "Let AI agents use Cam" is on.
/// Each start makes a new random 256-bit token, written with the port to
/// ~/Library/Application Support/Cam Browser/control.json (mode 0600, deleted on stop).
/// Every request needs `Authorization: Bearer <token>`; requests from web pages (Origin
/// header, foreign Host) are refused. /eval needs a second switch (Settings → Agents).
@MainActor
final class ControlServer {
    static let shared = ControlServer()
    static let port: UInt16 = AppIdentity.controlPort

    private weak var model: BrowserModel?
    private var listener: NWListener?
    private var token = ""

    var isRunning: Bool { listener != nil }

    private static var controlFile: URL { AppIdentity.supportDir.appendingPathComponent("control.json") }

    func start(model: BrowserModel) {
        self.model = model
        guard listener == nil else { return }
        token = writeFreshToken()

        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1",
                                                 port: NWEndpoint.Port(rawValue: Self.port)!)
        do {
            let l = try NWListener(using: params)
            l.newConnectionHandler = { [weak self] conn in
                MainActor.assumeIsolated {
                    conn.start(queue: .main)
                    self?.receive(conn, buffer: Data())
                }
            }
            // Port taken by another program: don't leave a token behind for it to collect.
            l.stateUpdateHandler = { [weak self] state in
                guard case .failed = state else { return }
                MainActor.assumeIsolated {
                    NSLog("Cam control server failed to start")
                    self?.stop()
                    AgentLink.shared.failed()
                }
            }
            l.start(queue: .main)
            listener = l
            AgentLink.shared.started()
        } catch {
            NSLog("Cam control server failed to start")
            AgentLink.shared.failed()
            try? FileManager.default.removeItem(at: Self.controlFile)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        token = ""
        AgentLink.shared.stopped()
        try? FileManager.default.removeItem(at: Self.controlFile)
    }

    // MARK: token

    /// A new random token for every start (32 bytes from the system CSPRNG), file mode 0600.
    private func writeFreshToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return "" }
        let t = bytes.map { String(format: "%02x", $0) }.joined()
        let dir = AppIdentity.supportDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let json = (try? JSONSerialization.data(withJSONObject: ["port": Int(Self.port), "token": t], options: [.prettyPrinted])) ?? Data()
        try? FileManager.default.removeItem(at: Self.controlFile)
        FileManager.default.createFile(atPath: Self.controlFile.path, contents: json, attributes: [.posixPermissions: 0o600])
        return t
    }

    // MARK: HTTP plumbing

    private func receive(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                var buf = buffer
                if let data { buf.append(data) }
                if let req = HTTPRequest(parsing: buf) {
                    Task { @MainActor in
                        let res = await self.route(req)
                        conn.send(content: res.serialized(), completion: .contentProcessed { _ in conn.cancel() })
                    }
                } else if done || error != nil || buf.count > 1 << 20 {
                    conn.cancel()
                } else {
                    self.receive(conn, buffer: buf)
                }
            }
        }
    }

    // MARK: routes

    private func route(_ req: HTTPRequest) async -> HTTPResponse {
        // A web page can reach 127.0.0.1 with fetch(): browsers always send Origin (and the page's Host
        // under DNS rebinding). Agents and scripts don't. Refuse both before looking at anything else.
        if req.headers["origin"] != nil { return .json(["error": "forbidden"], status: 403) }
        if let host = req.headers["host"]?.lowercased(),
           !["127.0.0.1:\(Self.port)", "localhost:\(Self.port)"].contains(host) {
            return .json(["error": "forbidden"], status: 403)
        }
        let auth = req.headers["authorization"] ?? ""
        let given = auth.lowercased().hasPrefix("bearer ") ? String(auth.dropFirst(7)) : ""
        guard !token.isEmpty, Self.constantTimeEqual(given, token) else {
            return .json(["error": "unauthorized"], status: 401)
        }
        AgentLink.shared.seen(req.headers["x-cam-agent"])
        if req.path == "/hello" { return .json(["ok": true]) }       // an agent started up: only the status changes
        guard let model else { return .json(["error": "no model"], status: 500) }

        // Light up the window edges while Claude works; the bubble says what it's doing.
        let actions: [String: String] = [
            "/open": L("🔗 opening a page"), "/page": L("👀 looking at the page"), "/text": L("📖 reading"),
            "/screenshot": L("📸 taking a look"), "/eval": L("🛠️ inspecting"), "/click": L("👆 clicking"),
            "/type": L("⌨️ typing"), "/key": L("⌨️ pressing a key"), "/scroll": L("🖱️ scrolling"),
            "/wait": L("⏳ waiting"), "/back": L("↩️ back"), "/forward": L("↪️ forward"), "/reload": L("🔄 reloading"),
            "/ask": L("✨ thinking"), "/select": L("🗂️ switching tabs"), "/close": L("🗂️ closing a tab"),
        ]
        if let a = actions[req.path] { model.agentPing(a) }
        // Navigating or just reading: Spark returns to its corner.
        if ["/open", "/select", "/back", "/forward", "/wait", "/text", "/page", "/screenshot"].contains(req.path) {
            model.agentPoint = nil
        }

        let body = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any] ?? [:]
        func arg(_ key: String) -> Any? { body[key] ?? req.query[key] }
        func intArg(_ key: String) -> Int? {
            if let i = arg(key) as? Int { return i }
            if let s = arg(key) as? String { return Int(s) }
            return nil
        }
        // Target tab: ?index=N, else the selected one.
        var tab: Tab? { intArg("index").flatMap { model.tabs.indices.contains($0) ? model.tabs[$0] : nil } ?? model.selected }

        // Private tabs don't exist for agents: not readable, not drivable, title and address hidden.
        if Self.tabRoutes.contains(req.path), tab?.isPrivate == true { return Self.privateTab }

        switch (req.method, req.path) {
        case ("GET", "/tabs"):
            let list = model.tabs.enumerated().map { i, t -> [String: Any] in
                if t.isPrivate { return ["index": i, "private": true, "active": t.id == model.selected?.id] }
                return ["index": i, "title": t.title, "url": t.url?.absoluteString ?? "",
                 "loading": t.isLoading, "active": t.id == model.selected?.id,
                 "loginForm": t.loginFormPresent, "savePrompt": t.pendingSave != nil,
                 "space": model.spaces.first { $0.id == t.spaceID }?.name ?? "", "pinned": t.pinned]
            }
            return .json(["tabs": list])

        case ("POST", "/open"):
            // Web pages only: no file:, data: or about: (an agent must not read local files this way).
            guard let input = arg("url") as? String, let url = AddressResolver.webURL(for: input) else {
                return .json(["error": "url required"], status: 400)
            }
            if (arg("newTab") as? Bool) == true || tab == nil || tab?.isPrivate == true {
                model.newTab(url: url)
            } else {
                tab?.load(url)
            }
            return .json(["ok": true, "url": url.absoluteString])

        case ("POST", "/select"):
            guard let i = intArg("index"), model.tabs.indices.contains(i) else { return .json(["error": "index"], status: 400) }
            // The index counts every tab (as /tabs lists them); selecting one in another space goes there.
            model.selectedID = model.tabs[i].id
            return .json(["ok": true])

        case ("POST", "/close"):
            if let t = tab { model.close(t) }
            return .json(["ok": true])

        case ("POST", "/back"):    tab?.webView.goBack();    return .json(["ok": true])
        case ("POST", "/forward"): tab?.webView.goForward(); return .json(["ok": true])
        case ("POST", "/reload"):  tab?.webView.reload();    return .json(["ok": true])

        case ("POST", "/opacity"):
            // {"value": 0...1}
            if let v = (arg("value") as? Double) ?? (arg("value") as? String).flatMap(Double.init) {
                model.glassOpacity = min(1, max(0, v))
            }
            return .json(["opacity": model.glassOpacity])

        case ("POST", "/ask"):
            // {"question": "..."} — same path as the sidebar panel.
            guard let q = arg("question") as? String else { return .json(["error": "question required"], status: 400) }
            let answer = await model.ask(q)
            return .json(["answer": answer])

        case ("POST", "/night"):
            // {"force": "on" | "off" | "auto"} to preview night glass.
            // {"force": "on" | "off"} — same as the moon button.
            if let f = arg("force") as? String { model.nightOn = (f == "on") }
            return .json(["night": model.nightOn])

        case ("GET", "/glass"):
            let c = model.selected?.pageColor?.usingColorSpace(.sRGB)
            return .json(["opacity": model.glassOpacity, "effectiveOpacity": model.effectiveOpacity,
                          "night": model.nightOn, "systemDark": model.systemDark, "address": model.selected?.isPrivate == true ? "" : model.addressText, "addressEditing": model.addressEditing, "dockBadge": NSApp.dockTile.badgeLabel ?? "", "adaptiveDark": model.adaptiveDark, "glassMode": model.selected?.glassOn ?? false, "look": (model.selected?.isPrivate ?? true) ? [:] : (model.selected?.lookReport ?? [:]), "pageTint": model.pageTintEnabled,
                          "pageColor": c.map { String(format: "#%02X%02X%02X", Int($0.redComponent * 255),
                                                      Int($0.greenComponent * 255), Int($0.blueComponent * 255)) } ?? NSNull()])

        case ("GET", "/magnet"):
            let list = model.magnet.items.map { i -> [String: Any] in
                ["kind": i.kind.rawValue, "text": String(i.text.prefix(200)), "link": i.linkURL ?? "",
                 "title": i.linkTitle ?? "", "page": i.pageURL, "found": i.foundBySpark, "image": i.imageFile ?? ""]
            }
            return .json(["items": list, "busy": model.magnetBusy, "lastRaw": model.magnetLastRaw])

        case ("POST", "/magnet/add"):
            // {} = current selection; {"x","y","prefer":"image|link|text"} = element at a point.
            if tab?.vaultFilledSinceNav == true { return Self.vaultLocked }
            let pt: CGPoint? = (arg("x") as? Double).flatMap { x in (arg("y") as? Double).map { CGPoint(x: x, y: $0) } }
            await model.addToMagnet(at: pt, prefer: (arg("prefer") as? String) ?? "text")
            return .json(["count": model.magnet.items.count])

        case ("POST", "/magnet/research"):
            await model.researchMagnet()
            return .json(["count": model.magnet.items.count])

        case ("POST", "/magnet/merge"):
            // {"instruction": "..."} → returns the Markdown note (also shown in Cam's preview).
            // {"template": "<name>"} = one of the user's Merge templates.
            let byName = (arg("template") as? String).flatMap { n in MagnetTemplates.shared.items.first { $0.name == n } }
            let instruction = byName?.instruction
                ?? (arg("instruction") as? String) ?? L("Write a short, well-organised summary of these clips.")
            await model.mergeMagnet(instruction)
            return .json(["markdown": model.magnetResult ?? ""])

        case ("GET", "/usage"):
            model.sampleUsage()
            let rows = model.tabs.map { t -> [String: Any] in
                let u = model.usage[t.id] ?? TabUsage()
                return ["title": t.isPrivate ? "Private tab" : t.title, "asleep": t.isAsleep, "pid": Int(u.pid), "mb": Int(u.memory / 1_048_576),
                        "cpu": (u.cpu * 10).rounded() / 10]
            }
            return .json(["tabs": rows, "camMB": Int(model.camUsage.memory / 1_048_576),
                          "totalMB": Int(model.usageTotal / 1_048_576)])

        case ("POST", "/usage/sleep"):
            // {"index": N} — same as the panel's Sleep button (not for the visible tab).
            guard let t = tab, t.id != model.selectedID else { return .json(["error": "can't sleep the visible tab"], status: 400) }
            model.sleepTab(t)
            return .json(["ok": true, "asleep": t.isAsleep])

        case ("POST", "/usage/panel"):
            model.openUsagePanel((arg("open") as? Bool) ?? !model.usageOpen)
            return .json(["open": model.usageOpen])

        case ("GET", "/bookmarks"):
            return .json(["items": model.bookmarks.items.map { ["title": $0.title, "url": $0.url] },
                          "defaultBrowser": model.isDefaultBrowser])

        case ("POST", "/bookmark"):
            // Toggles the current page (same as ⌘D).
            model.toggleBookmark()
            return .json(["count": model.bookmarks.items.count])

        case ("POST", "/buddy"):
            // {"on": true|false}
            if let on = arg("on") as? Bool { model.buddy.enabled = on }
            return .json(["on": model.buddy.enabled, "bubble": model.buddy.bubble ?? "", "note": model.buddy.lastNote])

        case ("POST", "/race/start"):
            await model.race.begin()
            return .json(["start": model.race.start, "target": model.race.target])

        case ("POST", "/race/giveup"):
            model.race.giveUp()
            return .json(["ok": true])

        case ("GET", "/race"):
            let r = model.race
            return .json(["phase": "\(r.phase)", "start": r.start, "target": r.target, "you": r.myPath,
                          "spark": r.botPath, "message": r.message])

        case ("POST", "/media"):
            // {"action": "mute" | "toggle" | "pip" | "faster" | "slower" | "normal", "index"?}
            guard let t = tab else { return .json(["error": "no tab"], status: 400) }
            switch arg("action") as? String {
            case "mute": model.toggleMute(t)
            case "toggle": model.togglePlayback(t)
            case "pip": model.pictureInPicture()
            case "faster": model.changeSpeed(0.25)
            case "slower": model.changeSpeed(-0.25)
            case "normal": model.changeSpeed(0)
            default: return .json(["error": "unknown action"], status: 400)
            }
            try? await Task.sleep(for: .milliseconds(300))
            return .json(["audible": t.isPlayingAudio, "muted": t.isMuted])

        case ("POST", "/layout"):
            // {"tabs": "vertical" | "horizontal", "sidebarWidth": 190…420}
            if let t = arg("tabs") as? String, let l = TabLayout(rawValue: t) { model.tabLayout = l }
            if let w = arg("sidebarWidth") as? Double { model.sidebarWidth = min(420, max(190, w)); model.saveSidebarWidth() }
            return .json(["tabs": model.tabLayout.rawValue, "sidebarWidth": model.sidebarWidth])

        case ("POST", "/sidebar"):
            // {"visible": true|false} — for the current mode (window or full screen).
            if let v = arg("visible") as? Bool, v != model.sidebarShown { model.toggleSidebar() }
            return .json(["visible": model.sidebarShown, "fullScreen": model.isFullScreen])

        case ("POST", "/fullscreen"):
            // Toggles native full screen (for testing the layout).
            let w = NSApp.windows.first { $0.isVisible && $0.canBecomeMain }
            w?.toggleFullScreen(nil)
            try? await Task.sleep(for: .seconds(1.2))
            return .json(["fullScreen": w?.styleMask.contains(.fullScreen) ?? false])

        case ("GET", "/page"):
            // Numbered map of interactive elements; ?q= filters by name.
            guard let t = tab else { return .json(["error": "no tab"], status: 400) }
            do {
                let v = try await t.webView.callAsyncJavaScript(Automation.pageMapJS,
                    arguments: ["q": (arg("q") as? String) ?? "", "hideValues": t.vaultFilledSinceNav], contentWorld: .page)
                return .json((v as? [String: Any]) ?? ["error": "no map"])
            } catch { return .json(["error": error.localizedDescription], status: 500) }

        case ("POST", "/click"):
            // {"ref": N} from /page, or {"x":..,"y":..} in viewport CSS px. Optional "count": 2.
            guard let t = tab else { return .json(["error": "no tab"], status: 400) }
            await Automation.bringToFront(t, model: model)
            var point: CGPoint?
            if let ref = intArg("ref") {
                point = try? await Automation.locate(ref: ref, in: t.webView)
                if point == nil { return .json(["error": "ref not found, refresh /page"], status: 404) }
            } else if let x = arg("x") as? Double, let y = arg("y") as? Double {
                point = CGPoint(x: x, y: y)
            }
            guard let p = point else { return .json(["error": "ref or x,y required"], status: 400) }
            model.agentMove(to: p, action: L("👆 clicking"))
            try? await Task.sleep(for: .milliseconds(450))   // let Spark fly there first
            model.agentClicked()
            // Optional "modifiers": "shift" (Peek), "alt" (Split View), "cmd" (background tab).
            var flags: NSEvent.ModifierFlags = []
            for m in (arg("modifiers") as? String ?? "").lowercased().split(separator: "+") {
                switch m {
                case "shift": flags.insert(.shift)
                case "alt", "option": flags.insert(.option)
                case "cmd", "command": flags.insert(.command)
                default: break
                }
            }
            let ok = await Automation.click(t.webView, css: p, count: min(3, intArg("count") ?? 1), flags: flags)
            return .json(["ok": ok, "x": p.x, "y": p.y])

        case ("POST", "/type"):
            // {"text": "...", "ref": N?, "clear": true?} — clicks ref first, ⌘A clears.
            guard let t = tab, let text = arg("text") as? String else { return .json(["error": "text required"], status: 400) }
            await Automation.bringToFront(t, model: model)
            if let ref = intArg("ref") {
                guard let p = try? await Automation.locate(ref: ref, in: t.webView) else {
                    return .json(["error": "ref not found, refresh /page"], status: 404)
                }
                model.agentMove(to: p, action: L("⌨️ typing"))
                try? await Task.sleep(for: .milliseconds(450))
                model.agentClicked()
                _ = await Automation.click(t.webView, css: p)
            }
            if (arg("clear") as? Bool) == true {
                _ = Automation.press(t.webView, combo: "cmd+a")
                try? await Task.sleep(for: .milliseconds(80))
                _ = Automation.press(t.webView, combo: "backspace")
                // Key events reach the page asynchronously; let them land before typing.
                try? await Task.sleep(for: .milliseconds(120))
            }
            Automation.type(t.webView, text: text)
            return .json(["ok": true])

        case ("POST", "/key"):
            // {"key": "enter" | "tab" | "down" | "cmd+a" ...}
            guard let t = tab, let key = arg("key") as? String else { return .json(["error": "key required"], status: 400) }
            // Pasting would put the user's clipboard (often a password) where the agent can read it.
            let keys = key.lowercased().split(separator: "+")
            if keys.last == "v", keys.dropLast().contains(where: { ["cmd", "command", "meta"].contains($0) }) {
                return .json(["error": "pasting is off for agents; use /type"], status: 403)
            }
            await Automation.bringToFront(t, model: model)
            let ok = Automation.press(t.webView, combo: key)
            try? await Task.sleep(for: .milliseconds(80))
            return ok ? .json(["ok": true]) : .json(["error": "unknown key"], status: 400)

        case ("POST", "/scroll"):
            // {"dy": 600} or {"ref": N} to scroll an element into view.
            guard let t = tab else { return .json(["error": "no tab"], status: 400) }
            if let ref = intArg("ref") { _ = try? await Automation.locate(ref: ref, in: t.webView) }
            let dy = (arg("dy") as? Double) ?? 0, dx = (arg("dx") as? Double) ?? 0
            return await run("window.scrollBy(\(dx), \(dy)); return { scrollY: Math.round(scrollY), pageHeight: document.documentElement.scrollHeight }", in: t)

        case ("GET", "/wait"):
            // Waits until the page finishes loading. ?timeout=seconds (default 15).
            guard let t = tab else { return .json(["error": "no tab"], status: 400) }
            let timeout = (arg("timeout") as? Double) ?? (arg("timeout") as? String).flatMap(Double.init) ?? 15
            let done = await Automation.waitForLoad(t, timeout: timeout)
            return .json(["loaded": done, "title": t.title, "url": t.url?.absoluteString ?? ""])

        case ("GET", "/text"):
            return await run("return document.body ? document.body.innerText : ''", in: tab)

        case ("POST", "/eval"):
            // `js` is a function body: use `return` to send a value back. `await` works.
            guard let js = arg("js") as? String else { return .json(["error": "js required"], status: 400) }
            guard UserDefaults.standard.bool(forKey: "agentEvalEnabled") else {
                return .json(["error": "eval is off: turn on 'Allow running JavaScript' in Cam → Settings → Agents"], status: 403)
            }
            // Any tab of the same site counts: scripts in one can reach into another (window.opener).
            let site = tab?.url?.host.map(Vault.site)
            if tab?.vaultFilledSinceNav == true
                || model.tabs.contains(where: { $0.vaultFilledSinceNav && $0.url?.host.map(Vault.site) == site }) { return Self.vaultLocked }
            tab?.agentScriptedSinceNav = true
            return await run(js, in: tab)

        case ("GET", "/screenshot"):
            guard let webView = tab?.webView, tab?.url != nil else { return .json(["error": "no page"], status: 400) }
            if tab?.vaultFilledSinceNav == true { return Self.vaultLocked }
            do {
                let image = try await webView.takeSnapshot(configuration: nil)
                guard let tiff = image.tiffRepresentation,
                      let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
                    return .json(["error": "png"], status: 500)
                }
                return HTTPResponse(status: 200, contentType: "image/png", body: png)
            } catch {
                return .json(["error": error.localizedDescription], status: 500)
            }

        default:
            return .json(["error": "unknown route",
                          "routes": ["GET /tabs", "POST /open {url,newTab}", "POST /select {index}",
                                     "POST /close", "POST /back", "POST /forward", "POST /reload",
                                     "POST /opacity {value}", "POST /ask {question}", "POST /night {force}", "GET /glass", "GET /page?q=", "POST /click {ref|x,y}", "POST /type {text,ref,clear}", "POST /key {key}", "POST /scroll {dy|ref}", "GET /wait", "GET /text", "POST /eval {js}", "GET /screenshot"]], status: 404)
        }
    }

    /// After the vault filled a page, reading it (scripts, screenshots, selections) is refused until
    /// the tab navigates, so saved passwords never reach an agent.
    static let vaultLocked = HTTPResponse.json(["error": "This page was filled from the password vault; reading it is blocked until the tab navigates."], status: 403)

    private static let privateTab = HTTPResponse.json(["error": "This is a private tab; agents can't see or use it."], status: 403)
    private static let tabRoutes: Set = ["/select", "/close", "/back", "/forward", "/reload", "/ask", "/magnet/add", "/bookmark",
                                         "/media", "/page", "/click", "/type", "/key", "/scroll", "/wait", "/text", "/eval",
                                         "/screenshot", "/usage/sleep"]

    nonisolated static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count, !y.isEmpty else { return false }
        var diff: UInt8 = 0
        for i in 0..<x.count { diff |= x[i] ^ y[i] }
        return diff == 0
    }

    private func run(_ js: String, in tab: Tab?) async -> HTTPResponse {
        guard let webView = tab?.webView else { return .json(["error": "no tab"], status: 400) }
        do {
            let value = try await webView.callAsyncJavaScript(js, arguments: [:], contentWorld: .page)
            let v: Any = value ?? NSNull()
            return .json(["result": JSONSerialization.isValidJSONObject([v]) ? v : String(describing: v)])
        } catch {
            return .json(["error": error.localizedDescription], status: 500)
        }
    }
}

struct HTTPRequest {
    let method: String
    let path: String
    let query: [String: String]
    let headers: [String: String]
    let body: Data

    /// Returns nil until the whole request (headers + Content-Length body) is in.
    init?(parsing data: Data) {
        guard let sep = data.range(of: Data("\r\n\r\n".utf8)),
              let head = String(data: data[..<sep.lowerBound], encoding: .utf8) else { return nil }
        let lines = head.components(separatedBy: "\r\n")
        let parts = lines[0].split(separator: " ")
        guard parts.count >= 2 else { return nil }

        var h: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let c = line.firstIndex(of: ":") else { continue }
            h[line[..<c].lowercased()] = line[line.index(after: c)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(h["content-length"] ?? "0") ?? 0
        guard length >= 0, length <= 1 << 20 else { return nil }
        let bodyStart = sep.upperBound
        guard data.count - bodyStart >= length else { return nil }

        let comps = URLComponents(string: String(parts[1]))
        method = String(parts[0]).uppercased()
        path = comps?.path ?? "/"
        query = Dictionary((comps?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { $1 })
        headers = h
        body = data.subdata(in: bodyStart..<(bodyStart + length))
    }
}

struct HTTPResponse {
    var status: Int
    var contentType: String
    var body: Data

    static func json(_ obj: [String: Any], status: Int = 200) -> HTTPResponse {
        let data = (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])) ?? Data("{}".utf8)
        return HTTPResponse(status: status, contentType: "application/json; charset=utf-8", body: data)
    }

    func serialized() -> Data {
        let reason = [200: "OK", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found"][status] ?? "Error"
        var out = Data("HTTP/1.1 \(status) \(reason)\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
        out.append(body)
        return out
    }
}
