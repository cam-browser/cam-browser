import Foundation

/// Turns what was typed in the address bar into a URL: either the address itself
/// or a search.
enum AddressResolver {
    static func url(for input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        // Already a full URL with a known scheme.
        if let u = URL(string: text), let scheme = u.scheme?.lowercased(),
           ["http", "https", "file", "about", "data"].contains(scheme) {
            return u
        }
        if looksLikeAddress(text) {
            // Local machines and IP addresses usually speak plain http.
            let scheme = isLocal(hostPart(text)) ? "http://" : "https://"
            if let u = URL(string: scheme + text) { return u }
        }
        return searchURL(text)
    }

    /// Does this open as a page rather than a search? A full URL ("https://…", pasted) or an address without its scheme.
    static func opensDirectly(_ input: String) -> Bool {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = url(for: text) else { return false }
        return looksLikeAddress(text) || u.absoluteString == URL(string: text)?.absoluteString
    }

    /// Like `url(for:)` but only http/https (for the control port and cam:// links).
    static func webURL(for input: String) -> URL? {
        guard let u = url(for: input), ["http", "https"].contains(u.scheme?.lowercased() ?? "") else { return nil }
        return u
    }

    static func searchURL(_ query: String) -> URL? {
        URL(string: SearchEngine.current.searchBase + queryEncoded(query))
    }

    static func queryEncoded(_ query: String) -> String {
        // Escape & + = # too, so "c++" or "a&b" stay part of the search.
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=#?")
        return query.addingPercentEncoding(withAllowedCharacters: allowed) ?? query
    }

    /// localhost, *.local or an IP address.
    static func isLocalAddress(_ text: String) -> Bool { isLocal(hostPart(text)) }

    /// File extensions that look like domain endings but almost never are ("node.js", "main.py").
    private static let fileExtensions: Set = [
        "js", "ts", "jsx", "tsx", "py", "rb", "java", "kt", "swift", "c", "h", "cpp", "hpp", "cs", "go", "rs",
        "php", "sh", "md", "txt", "json", "yml", "yaml", "xml", "html", "htm", "css", "scss", "csv", "pdf",
        "doc", "docx", "xls", "xlsx", "ppt", "pptx", "png", "jpg", "jpeg", "gif", "webp", "heic", "svg",
        "mp3", "mp4", "mov", "wav", "zip", "rar", "dmg", "exe", "apk", "ipa", "app",
    ]

    /// "github.com/foo?x" → "github.com", "localhost:3000/a" → "localhost".
    private static func hostPart(_ text: String) -> String {
        let beforePath = text.split(whereSeparator: { "/?#".contains($0) }).first.map(String.init) ?? text
        let noUser = beforePath.split(separator: "@").last.map(String.init) ?? beforePath
        return (noUser.split(separator: ":").first.map(String.init) ?? noUser).lowercased()
    }

    private static func isIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { p in
            guard let n = Int(p), !p.isEmpty, p.count <= 3 else { return false }
            return (0...255).contains(n)
        }
    }

    private static func isLocal(_ host: String) -> Bool {
        host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") || isIPv4(host)
    }

    /// Does the text (without a scheme) look like an address rather than a search?
    static func looksLikeAddress(_ text: String) -> Bool {
        guard !text.contains(where: \.isWhitespace) else { return false }
        let host = hostPart(text)
        if isLocal(host) { return true }                       // localhost:3000, 192.168.1.5:8080

        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }),
              let tld = labels.last.map(String.init),
              tld.count >= 2, tld.allSatisfy(\.isLetter) else { return false }
        // "node.js" is a search; "node.js/docs" or "www.x.js" were clearly meant as addresses.
        if fileExtensions.contains(tld) {
            return host.hasPrefix("www.") || text.contains("/")
        }
        return labels.allSatisfy { $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" } }
    }
}
