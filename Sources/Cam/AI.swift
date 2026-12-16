import AppKit
import Foundation
import FoundationModels
import Security

// MARK: - Bring your own AI
//
// Every AI feature (Ask, Magnet merge/research, Watch Buddy, Wikipedia race) goes through
// `AI.complete(_:)`. The user picks one provider in Settings → AI:
//   • Apple on-device model (FoundationModels; free, private, small context)
//   • Anthropic API (key in Keychain)
//   • OpenAI-compatible endpoint (OpenAI, OpenRouter, Ollama, LM Studio…; key optional, in Keychain)
//   • Claude Code CLI (`claude -p`; only offered when the command is installed)
// Keys are never written to UserDefaults, logs or error messages.

enum AITier: String, Sendable { case fast, smart }

struct AIRequest: Sendable {
    /// Trusted instructions written by Cam.
    var system: String
    /// The user's own words / the task (trusted).
    var prompt: String
    /// Untrusted data (page text, clips…) — the system prompt says how it's tagged.
    var input: String = ""
    var tier: AITier = .smart
    var timeout: Double = 120
    /// The task needs live web search (Magnet "More sources").
    var webSearch = false
    /// Files the model may open (Claude Code CLI only: Magnet image clips).
    var filesDir: URL? = nil
    var maxOutputTokens = 4000
}

struct AICapabilities: Sendable {
    var webSearch: Bool
    /// Rough number of characters of `input` the backend can take.
    var inputBudget: Int
}

enum AIError: LocalizedError {
    case notConfigured, missingKey, unavailable(String), http(Int, String), refused, timeout, empty,
         cliNotFound, failed(String), badEndpoint
    var errorDescription: String? {
        switch self {
        case .notConfigured: return L("Choose an AI provider in Settings → AI first.")
        case .missingKey: return L("Add your API key in Settings → AI.")
        case .unavailable(let why): return why
        case .http(let code, let msg): return msg.isEmpty ? L("The AI service answered with error \(code).") : "\(code): \(msg)"
        case .refused: return L("The model declined to answer this.")
        case .timeout: return L("The AI didn't answer in time.")
        case .empty: return L("The AI returned an empty answer.")
        case .cliNotFound: return L("The claude command wasn't found (is Claude Code installed?)")
        case .failed(let s): return s.isEmpty ? L("The AI didn't answer.") : s
        case .badEndpoint: return L("The endpoint must be https (plain http only for localhost).")
        }
    }
}

protocol AIProvider: Sendable {
    var capabilities: AICapabilities { get }
    func complete(_ r: AIRequest) async throws -> String
}

enum AIProviderKind: String, CaseIterable, Identifiable, Sendable {
    case apple, anthropic, openAI, claudeCLI, none
    var id: String { rawValue }
    var title: String {
        switch self {
        case .apple: return L("Apple Intelligence (on this Mac)")
        case .anthropic: return L("Anthropic API (Claude)")
        case .openAI: return L("OpenAI-compatible (OpenAI, OpenRouter, Ollama, LM Studio)")
        case .claudeCLI: return L("Claude Code (claude command)")
        case .none: return L("Off")
        }
    }
}

// MARK: - Entry point

enum AI {
    /// Runs one request with the provider chosen in Settings.
    @MainActor static func complete(_ r: AIRequest) async throws -> String {
        guard let p = AISettings.shared.makeProvider() else { throw AIError.notConfigured }
        guard AISettings.shared.confirmCloudUse() else { throw AIError.unavailable(L("Not sent.")) }
        if r.webSearch && !p.capabilities.webSearch {
            throw AIError.unavailable(L("Web search needs Claude, OpenAI or OpenRouter (Settings → AI)."))
        }
        let text = try await p.complete(r).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw AIError.empty }
        return text
    }

    @MainActor static var isConfigured: Bool { AISettings.shared.makeProvider() != nil }
    @MainActor static var canSearchWeb: Bool { AISettings.shared.makeProvider()?.capabilities.webSearch ?? false }
    /// Untrusted text can't close or open Cam's own tags (<page>, <clip>, <style>, <video>…).
    static func neutralize(_ s: String) -> String {
        s.replacingOccurrences(of: #"<\s*/?\s*(page|clip|style|video|recent_comments)\b"#, with: "‹$1",
                               options: [.regularExpression, .caseInsensitive])
    }

    /// Shortens untrusted input to `budget` characters but keeps its last line (the closing tag).
    static func fit(_ input: String, _ budget: Int) -> String {
        guard input.count > budget else { return input }
        let lastLine = input.split(separator: "\n", omittingEmptySubsequences: true).last.map(String.init) ?? ""
        let keep = max(0, budget - lastLine.count - 20)
        return String(input.prefix(keep)) + "\n…[shortened]\n" + lastLine
    }

    /// Untrusted data first, the user's request last (models follow the last instruction best).
    static func userMessage(_ r: AIRequest, budget: Int) -> String {
        r.input.isEmpty ? r.prompt : "\(fit(r.input, budget))\n\n\(r.prompt)"
    }

    /// Cam's UI and AI replies are English.
    static let uiLanguage = "en"
}

// MARK: - Settings (model + Keychain)

@MainActor @Observable
final class AISettings {
    static let shared = AISettings()
    private let d = UserDefaults.standard

    var kind: AIProviderKind {
        didSet { d.set(kind.rawValue, forKey: "ai.provider") }
    }
    var anthropicSmartModel: String { didSet { d.set(anthropicSmartModel, forKey: "ai.anthropic.smart") } }
    var anthropicFastModel: String { didSet { d.set(anthropicFastModel, forKey: "ai.anthropic.fast") } }
    var openAIBaseURL: String { didSet { d.set(openAIBaseURL, forKey: "ai.openai.base") } }
    var openAISmartModel: String { didSet { d.set(openAISmartModel, forKey: "ai.openai.smart") } }
    var openAIFastModel: String { didSet { d.set(openAIFastModel, forKey: "ai.openai.fast") } }

    /// Whether a key is stored (the key itself is only read when a request is made).
    private(set) var hasAnthropicKey = false
    private(set) var hasOpenAIKey = false
    private(set) var claudeCLIPath: String?
    private(set) var appleStatus: (available: Bool, reason: String) = (false, "")

    @ObservationIgnored private var keyCache: [String: String] = [:]

    private init() {
        anthropicSmartModel = d.string(forKey: "ai.anthropic.smart") ?? "claude-opus-5-5"
        anthropicFastModel = d.string(forKey: "ai.anthropic.fast") ?? "claude-haiku-5-5"
        openAIBaseURL = d.string(forKey: "ai.openai.base") ?? "https://api.openai.com/v1"
        openAISmartModel = d.string(forKey: "ai.openai.smart") ?? OpenAICompatibleProvider.openAIModels[1].id
        openAIFastModel = d.string(forKey: "ai.openai.fast") ?? OpenAICompatibleProvider.openAIModels[2].id
        kind = AIProviderKind(rawValue: d.string(forKey: "ai.provider") ?? "") ?? .none
        hasAnthropicKey = d.bool(forKey: "ai.anthropic.hasKey")
        hasOpenAIKey = d.bool(forKey: "ai.openai.hasKey")
        appleStatus = AppleProvider.status()
        claudeCLIPath = ClaudeCLIProvider.knownPath()
        // First run: pick Apple's model when it works (zero setup). Onboarding can change it.
        if d.string(forKey: "ai.provider") == nil, appleStatus.available { kind = .apple }
        // A login shell may know a `claude` that isn't in the usual places.
        if claudeCLIPath == nil {
            Task.detached(priority: .utility) {
                let p = ClaudeCLIProvider.lookUpViaShell()
                await MainActor.run { AISettings.shared.claudeCLIPath = p }
            }
        }
    }

    /// Also notices Apple Intelligence being turned on while Cam runs, and uses it if nothing was chosen yet.
    func refreshAppleStatus() {
        appleStatus = AppleProvider.status()
        if appleStatus.available, d.string(forKey: "ai.provider") == nil { kind = .apple }
    }

    /// Where requests go, for the consent question; nil = stays on this Mac.
    var destination: String? {
        switch kind {
        case .apple, .none: return nil
        case .anthropic: return "Anthropic (api.anthropic.com)"
        case .claudeCLI: return L("Anthropic, through Claude Code")
        case .openAI:
            guard let host = OpenAICompatibleProvider.validatedURL(openAIBaseURL)?.host?.lowercased() else { return nil }
            return ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host) ? nil : host
        }
    }

    /// Asks once per destination before page text or clips leave the Mac.
    func confirmCloudUse() -> Bool {
        guard let dest = destination else { return true }
        let key = "ai.consent." + dest
        if d.bool(forKey: key) { return true }
        let a = NSAlert()
        a.messageText = L("Send page content to \(dest)?")
        a.informativeText = L("Spark sends the text of the page (or your Magnet clips, or video captions) to this AI service to answer. Password fields and private tabs are never sent. You can switch to Apple Intelligence, which stays on this Mac, in Settings → AI.")
        a.addButton(withTitle: L("Allow"))
        a.addButton(withTitle: L("Cancel"))
        guard a.runModal() == .alertFirstButtonReturn else { return false }
        d.set(true, forKey: key)
        return true
    }

    func makeProvider() -> AIProvider? {
        switch kind {
        case .none: return nil
        case .apple: return appleStatus.available ? AppleProvider() : nil
        case .anthropic:
            guard hasAnthropicKey else { return nil }
            return AnthropicProvider(key: { [weak self] in await self?.key("anthropic") },
                                     smart: anthropicSmartModel, fast: anthropicFastModel)
        case .openAI:
            return OpenAICompatibleProvider(base: openAIBaseURL, key: { [weak self] in await self?.key("openai") },
                                            smart: openAISmartModel, fast: openAIFastModel)
        case .claudeCLI:
            guard let path = claudeCLIPath else { return nil }
            return ClaudeCLIProvider(path: path)
        }
    }

    // Keys live in the login Keychain, one generic-password item per provider.
    private static let keyService = AppIdentity.keychainPrefix + " AI"

    func setKey(_ value: String, for account: String) {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        Keychain.delete(service: Self.keyService, account: account)
        let saved = !v.isEmpty && Keychain.set(v, service: Self.keyService, account: account)
        if !v.isEmpty, !saved { BrowserModel.current?.showToast(L("Cam couldn't save that key in your Keychain.")) }
        keyCache[account] = saved ? v : nil
        let has = saved
        if account == "anthropic" { hasAnthropicKey = has; d.set(has, forKey: "ai.anthropic.hasKey") }
        if account == "openai" { hasOpenAIKey = has; d.set(has, forKey: "ai.openai.hasKey") }
    }

    func key(_ account: String) async -> String? {
        if let k = keyCache[account] { return k }
        let service = Self.keyService
        let k = await Task.detached { Keychain.get(service: service, account: account) }.value
        keyCache[account] = k
        return k
    }
}

/// A yes/no shared between two queues.
final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.lock(); value = true; lock.unlock() }
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

enum Keychain {
    static func get(service: String, account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    @discardableResult
    static func set(_ value: String, service: String, account: String) -> Bool {
        let add: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                  kSecAttrAccount as String: account, kSecAttrLabel as String: "\(service) (\(account))",
                                  kSecValueData as String: Data(value.utf8)]
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
    static func delete(service: String, account: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
    }
}

// MARK: - Apple on-device model

struct AppleProvider: AIProvider {
    /// What to do about it on this Mac, in a few words (the tour).
    static var hint: String {
        switch SystemLanguageModel.default.availability {
        case .available: return L("ready on this Mac")
        case .unavailable(.appleIntelligenceNotEnabled): return L("turn it on: System Settings → Apple Intelligence & Siri")
        case .unavailable(.modelNotReady): return L("still downloading, ready soon")
        default: return L("not on this Mac, but the next card works")
        }
    }

    static func status() -> (available: Bool, reason: String) {
        switch SystemLanguageModel.default.availability {
        case .available: return (true, "")
        case .unavailable(.deviceNotEligible): return (false, L("This Mac doesn't support Apple Intelligence."))
        case .unavailable(.appleIntelligenceNotEnabled): return (false, L("Turn on Apple Intelligence in System Settings."))
        case .unavailable(.modelNotReady): return (false, L("Apple's model is still downloading. Try again later."))
        case .unavailable: return (false, L("Apple's on-device model isn't available."))
        }
    }

    var capabilities: AICapabilities {
        // ~2.5 characters per token (less for many languages), leaving room for instructions and the answer.
        let ctx = SystemLanguageModel.default.contextSize
        return AICapabilities(webSearch: false, inputBudget: max(2000, (ctx - 1800) * 5 / 2))
    }

    func complete(_ r: AIRequest) async throws -> String {
        guard case .available = SystemLanguageModel.default.availability else {
            throw AIError.unavailable(Self.status().reason)
        }
        var budget = max(1000, capabilities.inputBudget - r.system.count - r.prompt.count)
        // If the text still doesn't fit (dense languages), try once more with half of it.
        for attempt in 0..<2 {
            let session = LanguageModelSession(instructions: r.system)
            let text = AI.userMessage(r, budget: budget)
            do {
                return try await withTimeout(r.timeout) { try await session.respond(to: text).content }
            } catch let e as AIError {
                throw e
            } catch {
                let tooLong = "\(error)".localizedCaseInsensitiveContains("context")
                if attempt == 0, tooLong, !r.input.isEmpty { budget /= 2; continue }
                throw AIError.failed(error.localizedDescription)
            }
        }
        throw AIError.failed("")
    }
}

// MARK: - Anthropic Messages API

struct AnthropicProvider: AIProvider {
    let key: @Sendable () async -> String?
    let smart: String
    let fast: String

    var capabilities: AICapabilities { AICapabilities(webSearch: true, inputBudget: 400_000) }

    func complete(_ r: AIRequest) async throws -> String {
        guard let key = await key(), !key.isEmpty else { throw AIError.missingKey }
        let model = r.tier == .smart ? smart : fast
        let user = AI.userMessage(r, budget: capabilities.inputBudget)
        var messages: [[String: Any]] = [["role": "user", "content": user]]
        var body: [String: Any] = ["model": model, "max_tokens": max(r.maxOutputTokens, 4000), "system": r.system]
        if r.webSearch { body["tools"] = [["type": "web_search_20260318", "name": "web_search", "max_uses": 5]] }
        // Server-side fallback when a safety classifier declines, on models that support it.
        let fallback = model.hasPrefix("claude-opus-5") || model.hasPrefix("claude-sonnet-5-5") || model.hasPrefix("claude-fable-5")
        if fallback { body["fallbacks"] = "default" }

        var text = ""
        // `pause_turn` (long server-side web search): send the partial turn back and continue.
        for _ in 0..<5 {
            body["messages"] = messages
            var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
            req.httpMethod = "POST"
            req.timeoutInterval = r.timeout
            req.setValue("application/json", forHTTPHeaderField: "content-type")
            req.setValue(key, forHTTPHeaderField: "x-api-key")
            req.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
            if fallback { req.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta") }
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            let obj = try await postJSON(req)
            let content = obj["content"] as? [[String: Any]] ?? []
            text += content.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
            switch obj["stop_reason"] as? String {
            case "refusal": throw AIError.refused
            case "pause_turn": messages.append(["role": "assistant", "content": content])
            default: return text
            }
        }
        return text
    }
}

// MARK: - OpenAI and compatible services
//
// Everyone speaks /chat/completions. OpenAI itself and OpenRouter also have /responses, the only one with
// server-side web search; OpenAI's current models are documented for it, so OpenAI always goes there.

struct OpenAICompatibleProvider: AIProvider {
    let base: String
    let key: @Sendable () async -> String?
    let smart: String
    let fast: String

    /// OpenAI's newest models, offered in Settings (any other name can be typed). [1] and [2] are the defaults.
    static let openAIModels: [(id: String, name: String)] = [
        ("gpt-6.3-astra", "GPT-6.3 Astra"), ("gpt-6.2-sol", "GPT-6.2 Sol"), ("gpt-6.1-terra", "GPT-6.1 Terra"),
    ]

    enum Service { case openAI, openRouter, other }
    static func service(_ base: String) -> Service {
        switch validatedURL(base)?.host?.lowercased() {
        case "api.openai.com": return .openAI
        case "openrouter.ai": return .openRouter
        default: return .other
        }
    }

    var capabilities: AICapabilities { AICapabilities(webSearch: Self.service(base) != .other, inputBudget: 100_000) }

    /// https anywhere; plain http only to this Mac (Ollama, LM Studio).
    static func validatedURL(_ base: String, path: String = "/chat/completions") -> URL? {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let u = URL(string: trimmed + path), let host = u.host?.lowercased() else { return nil }
        if u.scheme == "https" { return u }
        if u.scheme == "http", ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host) { return u }
        return nil
    }

    func complete(_ r: AIRequest) async throws -> String {
        let service = Self.service(base)
        if service == .openAI || (service == .openRouter && r.webSearch) { return try await respond(r, service) }
        guard let url = Self.validatedURL(base) else { throw AIError.badEndpoint }
        let user = AI.userMessage(r, budget: capabilities.inputBudget)
        let body: [String: Any] = ["model": r.tier == .smart ? smart : fast,
                                   "messages": [["role": "system", "content": r.system], ["role": "user", "content": user]]]
        let obj = try await postJSON(request(url, body, timeout: r.timeout))
        let choice = (obj["choices"] as? [[String: Any]])?.first
        if choice?["finish_reason"] as? String == "content_filter" { throw AIError.refused }
        return (choice?["message"] as? [String: Any])?["content"] as? String ?? ""
    }

    private func request(_ url: URL, _ body: [String: Any], timeout: Double) async throws -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let k = await key(), !k.isEmpty { req.setValue("Bearer \(k)", forHTTPHeaderField: "Authorization") }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    /// The Responses API. `store: false`: the service keeps no copy of the conversation for later use.
    private func respond(_ r: AIRequest, _ service: Service) async throws -> String {
        guard let url = Self.validatedURL(base, path: "/responses") else { throw AIError.badEndpoint }
        var body: [String: Any] = ["model": r.tier == .smart ? smart : fast, "instructions": r.system,
                                   "input": AI.userMessage(r, budget: capabilities.inputBudget), "store": false]
        if r.webSearch { body["tools"] = [["type": service == .openAI ? "web_search" : "openrouter:web_search"]] }
        return try Self.text(fromResponse: try await postJSON(request(url, body, timeout: r.timeout)))
    }

    /// The text is in output[] → message → content[] → output_text; searches are separate items.
    static func text(fromResponse obj: [String: Any]) throws -> String {
        if let e = obj["error"] as? [String: Any] { throw AIError.failed(String((e["message"] as? String ?? "").prefix(300))) }
        let parts = (obj["output"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "message" }
            .flatMap { $0["content"] as? [[String: Any]] ?? [] }
        let text = parts.filter { $0["type"] as? String == "output_text" }.compactMap { $0["text"] as? String }.joined()
        if text.isEmpty {
            let reason = (obj["incomplete_details"] as? [String: Any])?["reason"] as? String
            if reason == "content_filter" || parts.contains(where: { $0["type"] as? String == "refusal" }) { throw AIError.refused }
        }
        return text
    }
}

/// A redirect would carry the key and the page text to another address: refuse it.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}

/// POST and decode a JSON object. Errors carry only the status and the service's own message,
/// never the request (which holds the key).
private func postJSON(_ req: URLRequest) async throws -> [String: Any] {
    let data: Data, resp: URLResponse
    do { (data, resp) = try await URLSession.shared.data(for: req, delegate: NoRedirects()) }
    catch let e as URLError where e.code == .timedOut { throw AIError.timeout }
    catch { throw AIError.failed(error.localizedDescription) }
    let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
    guard (200..<300).contains(code) else {
        let err = obj["error"] as? [String: Any]
        let msg = (err?["message"] as? String) ?? (obj["error"] as? String) ?? ""
        throw AIError.http(code, String(msg.prefix(300)))
    }
    return obj
}

private func withTimeout<T: Sendable>(_ seconds: Double, _ op: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { g in
        g.addTask { try await op() }
        g.addTask { try await Task.sleep(for: .seconds(seconds)); throw AIError.timeout }
        let first = try await g.next()!
        g.cancelAll()
        return first
    }
}

// MARK: - Claude Code CLI

struct ClaudeCLIProvider: AIProvider {
    let path: String

    var capabilities: AICapabilities { AICapabilities(webSearch: true, inputBudget: 200_000) }

    nonisolated static func knownPath() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["\(home)/.local/bin/claude", "\(home)/.claude/local/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// A GUI app has a minimal PATH; ask a login shell once.
    nonisolated static func lookUpViaShell() -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lc", "command -v claude"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        p.waitUntilExit()
        let s = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return p.terminationStatus == 0 && s.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: s) ? s : nil
    }

    func complete(_ r: AIRequest) async throws -> String {
        // `claude -p` denies tools unless they are pre-approved: --allowedTools must match --tools.
        var tools: [String] = []
        // Search only. WebFetch could be talked into sending clip text to an address a page names.
        if r.webSearch { tools.append("WebSearch") }
        if r.filesDir != nil { tools.append("Read") }
        let list = tools.joined(separator: ",")
        var args = ["-p", "--tools", list]
        // Read only inside the working folder (the Magnet folder), never elsewhere on disk.
        if !list.isEmpty { args += ["--allowedTools", tools.map { $0 == "Read" ? "Read(./**)" : $0 }.joined(separator: ",")] }
        args += ["--strict-mcp-config", "--no-session-persistence",
                 "--model", r.tier == .smart ? "sonnet" : "haiku",
                 "--append-system-prompt", r.system, "--", r.prompt]
        return try await run(args, stdin: r.input, workingDirectory: r.filesDir, timeout: r.timeout)
    }

    private func run(_ args: [String], stdin: String, workingDirectory: URL?, timeout: Double) async throws -> String {
        let path = self.path
        return try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: path)
                p.arguments = args
                let dir = workingDirectory ?? AppIdentity.tempDir
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                p.currentDirectoryURL = dir
                let inPipe = Pipe(), outPipe = Pipe(), errPipe = Pipe()
                p.standardInput = inPipe
                p.standardOutput = outPipe
                p.standardError = errPipe
                do { try p.run() } catch { cont.resume(throwing: AIError.cliNotFound); return }

                let timedOut = Flag()
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                    if p.isRunning { timedOut.set(); p.terminate() }
                }
                DispatchQueue.global().async {
                    inPipe.fileHandleForWriting.write(Data(stdin.utf8))
                    try? inPipe.fileHandleForWriting.close()
                }
                var errData = Data()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global().async { errData = errPipe.fileHandleForReading.readDataToEndOfFile(); group.leave() }
                let out = outPipe.fileHandleForReading.readDataToEndOfFile()
                group.wait()
                p.waitUntilExit()

                let text = String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if timedOut.isSet { cont.resume(throwing: AIError.timeout) }
                else if p.terminationStatus == 0, !text.isEmpty { cont.resume(returning: text) }
                else {
                    let err = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    cont.resume(throwing: AIError.failed(String((text.isEmpty ? err : text).prefix(400))))
                }
            }
        }
    }
}
