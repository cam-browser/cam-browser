import AppKit
import CryptoKit
import LocalAuthentication
import Security
import UniformTypeIdentifiers

/// One saved login.
struct LoginEntry: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var url: String
    var host: String
    var username: String
    var password: String
    var notes: String = ""
}

/// Cam's password vault.
/// - Logins live in an AES-GCM encrypted file (~/Library/Application Support/Cam Browser/vault.bin).
/// - Its key lives in the macOS Keychain.
/// - Filling a password needs Touch ID (or the Mac password) each time; one unlock lasts 60 s.
/// - Never reachable from the control port / MCP.
@MainActor @Observable
final class Vault {
    static let shared = Vault()

    private(set) var count = 0
    private(set) var loaded = false
    var lastError: String?

    @ObservationIgnored private var entries: [LoginEntry] = []
    @ObservationIgnored private var unlockedUntil = Date.distantPast
    /// The Keychain refused once: pages don't ask again until Cam restarts, only the user's own actions do.
    @ObservationIgnored private var refused = false

    private static let dir = AppIdentity.supportDir
    private static let file = dir.appendingPathComponent("vault.bin")
    private static let keyService = AppIdentity.keychainPrefix + " Vault"
    private static let keyAccount = "vault-key"

    // MARK: key (Keychain)

    enum VaultError: LocalizedError {
        case keychain(OSStatus), keyMissingButVaultExists
        var errorDescription: String? {
            switch self {
            case .keychain(let s): return L("Keychain error (\(Int(s)))")
            case .keyMissingButVaultExists: return L("Vault key not found; the vault file was left untouched.")
            }
        }
    }

    private static func key() throws -> SymmetricKey {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keyService,
            kSecAttrAccount as String: keyAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        if status == errSecSuccess, let data = out as? Data { return SymmetricKey(data: data) }
        // Only create a new key when there is truly none AND no vault to lose.
        guard status == errSecItemNotFound else { throw VaultError.keychain(status) }
        guard !FileManager.default.fileExists(atPath: file.path) else { throw VaultError.keyMissingButVaultExists }

        let key = SymmetricKey(size: .bits256)
        let add: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keyService,
            kSecAttrAccount as String: keyAccount,
            kSecAttrLabel as String: "Cam Browser password vault key",
            kSecValueData as String: key.withUnsafeBytes { Data($0) },
        ]
        let added = SecItemAdd(add as CFDictionary, nil)
        guard added == errSecSuccess else { throw VaultError.keychain(added) }
        return key
    }

    // MARK: load / save

    /// Loads lazily (first login form, import or settings), so the Keychain is touched only when needed.
    /// macOS can answer with a "confidential information" alert, after an update for example, so nothing is
    /// asked while no password is saved. `byUser`: the user chose something that needs the vault.
    func loadIfNeeded(byUser: Bool = false) {
        guard !loaded, byUser || !refused else { return }
        do {
            if FileManager.default.fileExists(atPath: Self.file.path) {
                let k = try Self.key()
                let box = try AES.GCM.SealedBox(combined: Data(contentsOf: Self.file))
                entries = try JSONDecoder().decode([LoginEntry].self, from: AES.GCM.open(box, using: k))
            }
            count = entries.count
            loaded = true
            lastError = nil
        } catch {
            refused = true
            lastError = error.localizedDescription
        }
    }

    private func save() {
        do {
            let sealed = try AES.GCM.seal(JSONEncoder().encode(entries), using: Self.key())
            try FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true)
            try sealed.combined!.write(to: Self.file, options: [.atomic])
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path)
            count = entries.count
        } catch {
            lastError = error.localizedDescription
            BrowserModel.current?.showToast(L("Cam couldn't save the password vault: \(error.localizedDescription)"))
        }
    }

    // MARK: extensions

    /// Extensions with access to a page can read a password once it is in the page. Ask before the first
    /// fill on a site, and again when another extension gains access; the answer is remembered.
    static func confirmExtensions(_ names: [String], site: String) -> Bool {
        guard !names.isEmpty, !site.isEmpty else { return true }
        let key = "vault.extensionsOK", stamp = names.joined(separator: "\n")
        var ok = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        guard ok[site] != stamp else { return true }
        let a = NSAlert()
        a.messageText = L("Fill the password on \(site)?")
        a.informativeText = (names.count == 1
            ? L("The extension “\(names[0])” can read this page, so it could read the password once Cam fills it in.")
            : L("These extensions can read this page, so they could read the password once Cam fills it in: \(names.joined(separator: ", "))."))
            + " " + L("Cam asks once for each site.")
        a.addButton(withTitle: L("Fill"))
        a.addButton(withTitle: L("Cancel"))
        guard a.runModal() == .alertFirstButtonReturn else { return false }
        ok[site] = stamp
        UserDefaults.standard.set(ok, forKey: key)
        return true
    }

    // MARK: Touch ID

    func authenticate(reason: String) async -> Bool {
        if Date() < unlockedUntil { return true }
        let ctx = LAContext()
        ctx.localizedFallbackTitle = L("Use Mac Password")
        do {
            // Touch ID, falling back to the Mac password.
            let ok = try await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            if ok { unlockedUntil = Date().addingTimeInterval(60) }
            return ok
        } catch {
            return false
        }
    }

    // MARK: matching

    /// Country registries with a second level the list in `site` doesn't cover: "shop.foo.me.uk" → "foo.me.uk".
    nonisolated static let registrySuffixes: Set<String> = ["me.uk", "ltd.uk", "plc.uk", "sch.uk", "gob.mx", "gouv.fr", "asso.fr", "nom.br"]

    /// Suffixes where unrelated people own the subdomains (a short slice of the Public Suffix List).
    nonisolated static let sharedHostingSuffixes: Set<String> = [
        "github.io", "gitlab.io", "vercel.app", "netlify.app", "herokuapp.com", "pages.dev", "workers.dev",
        "web.app", "firebaseapp.com", "appspot.com", "blogspot.com", "wordpress.com", "glitch.me",
        "onrender.com", "fly.dev", "railway.app", "azurewebsites.net", "cloudfront.net", "amazonaws.com", "azure.com",
        "repl.co", "replit.app", "surge.sh", "neocities.org", "tumblr.com", "substack.com", "notion.site",
        "webflow.io", "wixsite.com", "squarespace.com", "myshopify.com", "carrd.co", "deno.dev", "ngrok.io",
        "ngrok-free.app", "codeberg.page", "translate.goog", "lovable.app", "lovable.dev", "framer.app", "framer.website",
        "framer.ai", "webflow.app", "base44.app", "bolt.host", "v0.app", "v0.dev", "streamlit.app", "hf.space", "gradio.live",
        "supabase.co", "r2.dev", "run.app", "cloudfunctions.net", "azurestaticapps.net", "azureedge.net",
        "cloudapp.net", "elasticbeanstalk.com", "amplifyapp.com", "awsapprunner.com", "on.aws", "trycloudflare.com",
        "ngrok.app", "ngrok.dev", "loca.lt", "weebly.com", "wixstudio.com", "wixstudio.io", "godaddysites.com", "bubbleapps.io",
        "softr.app", "typedream.app", "super.site", "ghost.io", "medium.com", "livejournal.com", "blogger.com", "jimdosite.com",
        "strikingly.com", "mystrikingly.com", "webnode.page", "000webhostapp.com", "infinityfreeapp.com", "byethost.com",
        "altervista.org", "duckdns.org", "ddns.net", "no-ip.org", "hopto.org", "zapto.org", "dynv6.net", "nip.io", "sslip.io",
        "bitbucket.io", "readthedocs.io", "githubpreview.dev", "gitpod.io", "stackblitz.io", "webcontainer.io", "csb.app",
        "codesandbox.io", "kinsta.page", "cyclic.app", "adobeaemcloud.com", "sharepoint.com", "force.com", "zendesk.com",
        "freshdesk.com", "atlassian.net", "okta.com", "auth0.com", "onmicrosoft.com", "slack.com", "itch.io",
    ]

    /// "accounts.google.com" → "google.com", "www.example.co.uk" → "example.co.uk", "a.github.io" → itself.
    nonisolated static func site(_ host: String) -> String {
        var h = host.lowercased()
        if h.hasPrefix("www.") { h.removeFirst(4) }
        if h == "localhost" || h.allSatisfy({ $0.isNumber || $0 == "." || $0 == ":" }) { return h }
        let parts = h.split(separator: ".").map(String.init)
        guard parts.count > 2 else { return h }
        let lastTwo = parts.suffix(2).joined(separator: ".")
        // Shared hosting: only the exact host counts, because some hosts put a region or a service
        // name before the customer part ("x.us-east-1.elasticbeanstalk.com", "x.a.run.app").
        if sharedHostingSuffixes.contains(lastTwo) { return h }
        if registrySuffixes.contains(lastTwo) { return parts.suffix(3).joined(separator: ".") }
        let sld = parts[parts.count - 2], tld = parts[parts.count - 1]
        let secondLevel: Set = ["com", "co", "org", "net", "gov", "edu", "ac", "gen", "web", "biz", "info",
                                "bel", "k12", "av", "dr", "pol", "tsk", "name", "tv", "ne", "or", "go"]
        if tld.count == 2, secondLevel.contains(sld) { return parts.suffix(3).joined(separator: ".") }
        return parts.suffix(2).joined(separator: ".")
    }

    /// Only for https pages (or local development hosts), and only the same site.
    nonisolated static func eligible(_ url: URL?) -> String? {
        guard let url, let host = url.host else { return nil }
        let local = host == "localhost" || host == "127.0.0.1"
        guard url.scheme == "https" || (local && url.scheme == "http") else { return nil }
        return site(host)
    }

    func matches(for url: URL?) -> [LoginEntry] {
        guard let s = Self.eligible(url) else { return [] }
        loadIfNeeded()
        return entries.filter { Self.site($0.host) == s }
            .sorted { $0.username < $1.username }
    }

    func isKnown(url: URL?, username: String, password: String) -> Bool {
        matches(for: url).contains { $0.username == username && $0.password == password }
    }

    func upsert(url: URL, username: String, password: String) {
        loadIfNeeded(byUser: true)
        guard loaded, let host = url.host, let s = Self.eligible(url) else { return }
        if let i = entries.firstIndex(where: { Self.site($0.host) == s && $0.username == username }) {
            entries[i].password = password
        } else {
            let origin = "\(url.scheme ?? "https")://\(host)/"
            entries.append(LoginEntry(title: host, url: origin, host: host, username: username, password: password))
        }
        save()
    }

    /// Removes the file itself: that needs no key, and an empty vault never asks the Keychain for anything.
    func deleteAll() {
        do {
            if FileManager.default.fileExists(atPath: Self.file.path) { try FileManager.default.removeItem(at: Self.file) }
            entries = []
            count = 0
            loaded = true
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: import (Apple Passwords → File → Export All Passwords → CSV)

    /// Opens a file picker, imports, then offers to move the plain-text CSV to the Trash.
    func importFromPasswordsApp() {
        loadIfNeeded(byUser: true)
        guard loaded else { showAlert(L("Couldn't open the vault"), lastError ?? ""); return }
        let panel = NSOpenPanel()
        panel.title = L("Choose a passwords CSV (Passwords, Safari, Chrome, Firefox…)")
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url,
              let text = try? String(contentsOf: url, encoding: .utf8) else { return }

        let (added, updated) = importCSV(text)
        let alert = NSAlert()
        alert.messageText = L("Imported \(added) new and \(updated) updated passwords")
        alert.informativeText = L("This CSV file contains your passwords in plain text. Move it to the Trash? (Recoverable until you empty the Trash.)")
        alert.addButton(withTitle: L("Move to Trash"))
        alert.addButton(withTitle: L("Keep File"))
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.recycle([url])
        }
    }

    @discardableResult
    func importCSV(_ text: String) -> (added: Int, updated: Int) {
        let rows = Self.parseCSV(text)
        guard let header = rows.first?.map({ $0.lowercased().trimmingCharacters(in: .whitespaces) }) else { return (0, 0) }
        func col(_ names: String...) -> Int? { names.lazy.compactMap { header.firstIndex(of: $0) }.first }
        guard let iURL = col("url", "website"), let iUser = col("username", "login"),
              let iPass = col("password") else { return (0, 0) }
        let iTitle = col("title", "name"), iNotes = col("notes", "note")

        var added = 0, updated = 0
        for row in rows.dropFirst() where row.count > max(iURL, iUser, iPass) {
            let raw = row[iURL].trimmingCharacters(in: .whitespaces)
            guard !raw.isEmpty, !row[iPass].isEmpty else { continue }
            let urlString = raw.contains("://") ? raw : "https://" + raw
            guard let host = URL(string: urlString)?.host else { continue }
            let user = row[iUser]
            if let i = entries.firstIndex(where: { Self.site($0.host) == Self.site(host) && $0.username == user }) {
                if entries[i].password != row[iPass] { entries[i].password = row[iPass]; updated += 1 }
            } else {
                entries.append(LoginEntry(title: iTitle.map { row[$0] } ?? host, url: urlString, host: host,
                                          username: user, password: row[iPass],
                                          notes: iNotes.map { row[$0] } ?? ""))
                added += 1
            }
        }
        save()
        return (added, updated)
    }

    /// RFC 4180-ish: quotes, escaped "", commas and newlines inside quotes.
    nonisolated static func parseCSV(_ text: String) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = ""
        var inQuotes = false
        var it = Array(text.replacingOccurrences(of: "\r\n", with: "\n")).makeIterator()
        var pending: Character? = nil
        while let c = pending ?? it.next() {
            pending = nil
            if inQuotes {
                if c == "\"" {
                    if let n = it.next() { if n == "\"" { field.append("\"") } else { inQuotes = false; pending = n } }
                    else { inQuotes = false }
                } else { field.append(c) }
            } else {
                switch c {
                case "\"": inQuotes = true
                case ",": row.append(field); field = ""
                case "\n": row.append(field); rows.append(row); row = []; field = ""
                default: field.append(c)
                }
            }
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows
    }

    private func showAlert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }
}
