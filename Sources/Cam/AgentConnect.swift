import Foundation

/// What Settings → Agents shows: is someone there?
@MainActor @Observable
final class AgentLink {
    static let shared = AgentLink()
    enum State: Equatable { case off, waiting, connected(String), failed }
    private(set) var state = State.off

    func started() { state = .waiting }
    func stopped() { state = .off }
    func failed() { state = .failed }

    /// A request with the right token arrived. `client` is what the agent calls itself.
    func seen(_ client: String?) {
        let name = Self.displayName(client)
        if case .connected(let old) = state, old == name || client == nil { return }
        state = .connected(name)
    }

    nonisolated static func displayName(_ client: String?) -> String {
        let c = String((client ?? "").unicodeScalars.filter { $0.value >= 32 && $0.value < 127 }.prefix(40).map(Character.init))
        let low = c.lowercased()
        if low.contains("claude-code") { return "Claude Code" }
        if low.contains("claude") { return "Claude" }
        if low.contains("cursor") { return "Cursor" }
        return c.isEmpty ? L("a program on this Mac") : c
    }
}

/// The MCP config snippet for agents, and the opt-in writer for Claude Desktop's config.
enum AgentConnect {
    /// The MCP server shipped inside Cam.app (Swift, no other runtime needed).
    static var serverPath: String {
        Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/cam-mcp").path
    }

    static var serverEntry: [String: Any] { ["command": serverPath] }

    static var jsonSnippet: String {
        let obj: [String: Any] = ["mcpServers": [AppIdentity.mcpServerName: serverEntry]]
        let data = (try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    static var claudeCodeCommand: String {
        "claude mcp add --scope user \(AppIdentity.mcpServerName) -- \"\(serverPath)\""
    }

    static var claudeDesktopConfig: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")
    }

    /// Is this very Cam already in Claude Desktop's config?
    static var isInClaudeDesktop: Bool {
        guard let data = try? Data(contentsOf: claudeDesktopConfig),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let servers = root["mcpServers"] as? [String: Any],
              let mine = servers[AppIdentity.mcpServerName] as? [String: Any] else { return false }
        return mine["command"] as? String == serverPath
    }

    static var tryPrompt: String { "Use \(AppIdentity.mcpServerName) to open wikipedia.org and tell me what's on the page." }

    /// Adds (or replaces) only Cam's entry in an MCP config file, keeping everything else.
    /// Writes a backup next to it first. Pure enough to test against a temp copy.
    static func addServer(toConfigAt url: URL) throws {
        let fm = FileManager.default
        var root: [String: Any] = [:]
        if fm.fileExists(atPath: url.path) {
            let data = try Data(contentsOf: url)
            if !data.isEmpty {
                guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                root = obj
            }
            let backup = url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent + ".before-cam")
            try? fm.removeItem(at: backup)
            try fm.copyItem(at: url, to: backup)
        } else {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        var servers = root["mcpServers"] as? [String: Any] ?? [:]
        servers[AppIdentity.mcpServerName] = serverEntry
        root["mcpServers"] = servers
        let out = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try out.write(to: url, options: .atomic)
    }
}
