import AppKit
import Foundation

/// "Is there a newer Cam?" — asks GitHub's public releases API (no account, no identifiers, only
/// the request itself), at most once a day if Settings → General → Check for updates is on, or
/// when you choose Cam → Check for Updates… It never downloads or installs by itself: it shows
/// the new version and offers the release page or the one-line install command.
@MainActor @Observable
final class UpdateChecker {
    static let shared = UpdateChecker()
    private let d = UserDefaults.standard

    var autoCheck: Bool {
        didSet { d.set(autoCheck, forKey: "updates.autoCheck") }
    }
    /// A newer release, once found.
    private(set) var available: (version: String, page: URL, notes: String)?
    private(set) var checking = false

    private init() {
        autoCheck = d.object(forKey: "updates.autoCheck") as? Bool ?? true
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// "0.10.1" > "0.9" — numeric, part by part.
    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            s.trimmingCharacters(in: CharacterSet(charactersIn: "vV ")).split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    /// At launch: quietly, once a day.
    func checkIfDue(model: BrowserModel) async {
        guard autoCheck, AppIdentity.isPublished else { return }
        let last = d.double(forKey: "updates.lastCheck")
        guard Date().timeIntervalSince1970 - last > 24 * 3600 else { return }
        await check(manual: false, model: model)
    }

    func check(manual: Bool, model: BrowserModel?) async {
        guard AppIdentity.isPublished else {
            if manual { alert(L("Update checks start once Cam is published on GitHub."), "") }
            return
        }
        guard !checking else { return }
        checking = true
        defer { checking = false }
        d.set(Date().timeIntervalSince1970, forKey: "updates.lastCheck")
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(AppIdentity.githubRepo)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Cam", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 20
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let tag = obj["tag_name"] as? String,
              let page = (obj["html_url"] as? String).flatMap(URL.init(string:)),
              page.scheme == "https", page.host == "github.com" else {
            if manual { alert(L("Couldn't check for updates."), L("Try again later, or look at the releases page on GitHub.")) }
            return
        }
        let version = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
        guard Self.isNewer(version, than: Self.currentVersion) else {
            available = nil
            if manual { alert(L("You're up to date"), L("Cam \(Self.currentVersion) is the latest version.")) }
            return
        }
        available = (version, page, String((obj["body"] as? String ?? "").prefix(700)))
        if manual { offerUpdate() } else { model?.showToast(L("Cam \(version) is available: Cam menu → Update to Cam \(version)…")) }
    }

    func offerUpdate() {
        guard let u = available else { return }
        let a = NSAlert()
        a.messageText = L("Cam \(u.version) is available")
        a.informativeText = L("You have \(Self.currentVersion).") + (u.notes.isEmpty ? "" : "\n\n" + u.notes)
            + "\n\n" + L("Fastest way: copy the install command, paste it into Terminal and press Return. It downloads the new version, checks it and replaces Cam (your tabs come back).")
        a.addButton(withTitle: L("Copy Install Command"))
        a.addButton(withTitle: L("Open Release Page"))
        a.addButton(withTitle: L("Later"))
        switch a.runModal() {
        case .alertFirstButtonReturn:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(AppIdentity.installCommand, forType: .string)
        case .alertSecondButtonReturn:
            NSWorkspace.shared.open(u.page)
        default: break
        }
    }

    private func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }
}
