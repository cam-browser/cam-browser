import AppKit
import SwiftUI

// Settings window (⌘,). View state lives in `SettingsDraft` (no @State: SwiftUI macros need Xcode).

@MainActor @Observable
final class SettingsDraft {
    static let shared = SettingsDraft()
    var anthropicKey = ""
    var openAIKey = ""
    var testStatus = ""
    var testing = false
    var agentStatus = ""
    var inClaudeDesktop = false
    var importBrowser: SourceBrowser = SourceBrowser.available.first { $0 != .safari } ?? .safari
    var importBookmarks = true
    var importHistory = true
    var importStatus = ""
    /// Safari's files are closed to Cam until the user turns on Full Disk Access.
    var importBlocked = false
    var importing = false
}

struct SettingsView: View {
    @Bindable var model: BrowserModel

    var body: some View {
        TabView {
            GeneralSettings(model: model).tabItem { Label("General", systemImage: "gearshape") }
            AISettingsView().tabItem { Label("AI", systemImage: "sparkles") }
            AgentSettings(model: model).tabItem { Label("Agents", systemImage: "point.3.connected.trianglepath.dotted") }
            ExtensionSettings().tabItem { Label("Extensions", systemImage: "puzzlepiece.extension") }
            ImportSettings(model: model).tabItem { Label("Import", systemImage: "square.and.arrow.down") }
        }
        .frame(width: 560, height: 520)
    }
}

// MARK: General

struct GeneralSettings: View {
    @Bindable var model: BrowserModel

    var body: some View {
        Form {
            Picker("Tabs", selection: Binding(get: { model.tabLayout }, set: { v in Motion.run(Motion.smooth) { model.tabLayout = v } })) {
                Text("Vertical").tag(TabLayout.vertical)
                Text("Horizontal").tag(TabLayout.horizontal)
            }
            .pickerStyle(.segmented)
            Picker("New tabs open with", selection: Binding(get: { StartPageSettings.shared.newTabMode },
                                                              set: { StartPageSettings.shared.newTabMode = $0 })) {
                ForEach(NewTabMode.allCases) { Text($0.title).tag($0) }
            }
            if StartPageSettings.shared.newTabMode == .website {
                TextField("Website", text: Binding(get: { StartPageSettings.shared.newTabURL },
                                                   set: { StartPageSettings.shared.newTabURL = $0 }), prompt: Text("example.com"))
            }
            LabeledContent("Default browser") {
                if model.isDefaultBrowser {
                    Label("Cam is your default browser", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                } else {
                    Button("Make Cam the Default Browser") { model.makeDefaultBrowser() }
                }
            }
            Section("Tabs and the command bar") {
                Toggle("⌘T opens the command bar", isOn: Binding(get: { TabSettings.shared.commandBar },
                                                                  set: { TabSettings.shared.commandBar = $0 }))
                Text("One field for addresses, searches, open tabs and commands. Off: ⌘T opens a new tab page.")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("Archive tabs not looked at for", selection: Binding(get: { model.archive.afterHours },
                                                                             set: { model.archive.afterHours = $0 })) {
                    ForEach(ArchiveStore.choices, id: \.1) { Text($0.0).tag($0.1) }
                }
                Text("Archived tabs close but aren't lost: find them under Spaces → Archived Tabs. Pinned tabs, private tabs and tabs playing something are never archived.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Pop a playing video out when I leave its tab", isOn: Binding(get: { TabSettings.shared.autoPiP },
                                                                                      set: { TabSettings.shared.autoPiP = $0 }))
                Toggle("Show the full address in the address bar", isOn: Binding(get: { TabSettings.shared.fullAddress },
                                                                                  set: { TabSettings.shared.fullAddress = $0 }))
            }
            Section("Search") {
                Picker("Search engine", selection: Binding(get: { SearchSettings.shared.engine },
                                                           set: { SearchSettings.shared.engine = $0 })) {
                    ForEach(SearchEngine.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Show search suggestions", isOn: Binding(get: { SearchSettings.shared.suggestionsOn },
                                                                set: { SearchSettings.shared.suggestionsOn = $0 }))
                Text("While you type, the text goes to your search engine to get suggestions. Never in private tabs, and never for full addresses.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Updates") {
                Toggle("Check for updates automatically", isOn: Binding(get: { UpdateChecker.shared.autoCheck },
                                                                         set: { UpdateChecker.shared.autoCheck = $0 }))
                HStack {
                    Text("Cam \(UpdateChecker.currentVersion)").foregroundStyle(.secondary)
                    Spacer()
                    Button("Check Now") { Task { await UpdateChecker.shared.check(manual: true, model: model) } }
                }
                Text("Once a day Cam asks GitHub whether a newer version exists. Nothing about you is sent, and nothing is installed without you.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Passwords") {
                Toggle("Offer to save passwords", isOn: Binding(get: { TabSettings.shared.offerToSavePasswords },
                                                                set: { TabSettings.shared.offerToSavePasswords = $0 }))
                Toggle("Offer to fill saved passwords", isOn: Binding(get: { TabSettings.shared.offerToFillPasswords },
                                                                      set: { TabSettings.shared.offerToFillPasswords = $0 }))
                Text("Turn both off if you use another password manager. Passwords already saved stay in Cam's vault; import or delete them from the slider button's panel or Settings → Import.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Privacy") {
                Toggle("Block ads and trackers", isOn: $model.adBlockEnabled)
                Toggle("Reject cookie banners", isOn: $model.cookieBannersEnabled)
                Toggle("Remove tracking from links", isOn: $model.cleanLinksEnabled)
                Button("Clear Browsing Data…") { model.askToClearData() }
                Button("Reset Camera, Microphone & Notification Permissions") {
                    SitePermissions.media = [:]
                    SitePermissions.notifications = [:]
                    model.installUserScripts()
                }
                Text("Cam has no telemetry: it sends nothing about you anywhere. Pages you ask Spark about go only to the AI provider you choose.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Appearance") {
                Picker("Light or dark", selection: Binding(get: { TabSettings.shared.appearance },
                                                            set: { TabSettings.shared.appearance = $0 })) {
                    Text("Match macOS").tag("")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                Toggle("Tint the glass with the page's background", isOn: $model.pageTintEnabled)
                Toggle("Darken pages in Dark Mode", isOn: $model.forceDarkPages)
                Toggle("Light trackpad haptics", isOn: $model.hapticsEnabled)
            }
            Section("Developer") {
                Toggle("Web Inspector", isOn: $model.webInspectorOn)
                Text("Adds Inspect Element to the right-click menu.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Button("Show Welcome Again") {
                    NSApp.keyWindow?.close()          // Settings would sit over the intro's last part
                    model.welcome(WindowConfigurator.lights.window)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: AI

struct AISettingsView: View {
    @Bindable var ai = AISettings.shared
    @Bindable var draft = SettingsDraft.shared
    private let templates = MagnetTemplates.shared

    var body: some View {
        Form {
            Section {
                AIProviderPicker()
            } footer: {
                Text("Used by Ask (⌘J), Magnet, Watch Buddy and the Wikipedia race.").font(.caption).foregroundStyle(.secondary)
            }

            switch ai.kind {
            case .apple:
                Section("Apple Intelligence") {
                    if ai.appleStatus.available {
                        Label("Ready. Runs on this Mac, free and private.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Label(ai.appleStatus.reason, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        Button("Check Again") { ai.refreshAppleStatus() }
                    }
                    Text("Small model: long pages are shortened, and web search (Magnet → More sources) isn't available.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            case .anthropic:
                Section("Anthropic API") {
                    keyRow(has: ai.hasAnthropicKey, text: $draft.anthropicKey, account: "anthropic",
                           placeholder: "sk-ant-…", help: "console.anthropic.com → API Keys")
                    TextField("Model", text: $ai.anthropicSmartModel)
                    TextField("Fast model", text: $ai.anthropicFastModel)
                }
            case .openAI:
                Section("OpenAI-compatible endpoint") {
                    TextField("Base URL", text: $ai.openAIBaseURL)
                    if OpenAICompatibleProvider.validatedURL(ai.openAIBaseURL) == nil {
                        Text("Use https, or http only for localhost.").font(.caption).foregroundStyle(.red)
                    }
                    keyRow(has: ai.hasOpenAIKey, text: $draft.openAIKey, account: "openai",
                           placeholder: L("API key (optional for local servers)"), help: nil)
                    openAIModel("Model", $ai.openAISmartModel)
                    openAIModel("Fast model", $ai.openAIFastModel)
                    if OpenAICompatibleProvider.service(ai.openAIBaseURL) != .other {
                        Text("Magnet → More sources can search the web with this service. Searches may cost extra on your account.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text("Examples: OpenAI https://api.openai.com/v1 · OpenRouter https://openrouter.ai/api/v1 · Ollama http://localhost:11434/v1 · LM Studio http://localhost:1234/v1")
                        .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
            case .claudeCLI:
                Section("Claude Code") {
                    if let p = ai.claudeCLIPath {
                        LabeledContent("Command", value: p)
                        Text("Runs `claude -p` with your Claude Code login. Pages are sent without tools; Magnet can use web search.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Label("The claude command wasn't found (is Claude Code installed?)", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                }
            case .none:
                EmptyView()
            }

            if ai.kind != .none {
                Section {
                    HStack {
                        Button("Test") { Task { await test() } }.disabled(draft.testing)
                        if draft.testing { ProgressView().controlSize(.small) }
                        Text(draft.testStatus).font(.caption).foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled)
                    }
                }
            }

            Section {
                ForEach(templates.items) { t in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            TextField("Name", text: templates.text(t, \.name)).font(.body.weight(.semibold)).labelsHidden()
                            Button(role: .destructive) { templates.remove(t.id) } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless)
                        }
                        TextField("Instruction", text: templates.text(t, \.instruction), axis: .vertical).lineLimit(2...5).font(.caption).labelsHidden()
                    }
                }
                HStack {
                    Button("Add Template") { templates.items.append(MagnetTemplate(name: L("New template"), instruction: "")) }
                    Spacer()
                    Button("Reset to Defaults") { templates.resetToDefaults() }
                }
            } header: {
                Text("Magnet merge templates")
            } footer: {
                Text("Each template appears in Magnet → Merge. The instruction tells Spark what to make from your clips.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    /// A model name, with OpenAI's newest ones to pick from when the endpoint is OpenAI.
    private func openAIModel(_ title: LocalizedStringKey, _ text: Binding<String>) -> some View {
        HStack {
            TextField(title, text: text)
            if OpenAICompatibleProvider.service(ai.openAIBaseURL) == .openAI {
                Menu("Choose") {
                    ForEach(OpenAICompatibleProvider.openAIModels, id: \.id) { m in Button(m.name) { text.wrappedValue = m.id } }
                }
                .fixedSize()
            }
        }
    }

    @ViewBuilder
    private func keyRow(has: Bool, text: Binding<String>, account: String, placeholder: String, help: String?) -> some View {
        HStack {
            SecureField(has ? L("Saved in Keychain — type to replace") : placeholder, text: text)
                .onSubmit { saveKey(text, account) }
            Button("Save") { saveKey(text, account) }.disabled(text.wrappedValue.isEmpty)
            if has { Button("Remove", role: .destructive) { ai.setKey("", for: account) } }
        }
        if let help { Text(help).font(.caption).foregroundStyle(.secondary) }
    }

    private func saveKey(_ text: Binding<String>, _ account: String) {
        ai.setKey(text.wrappedValue, for: account)
        text.wrappedValue = ""
    }

    private func test() async {
        draft.testing = true
        draft.testStatus = ""
        defer { draft.testing = false }
        do {
            let out = try await AI.complete(AIRequest(system: "Reply with one short friendly sentence.",
                                                      prompt: "Say hello to the user.",
                                                      tier: .fast, timeout: 60, maxOutputTokens: 300))
            draft.testStatus = "✅ " + out
        } catch {
            draft.testStatus = "⚠️ " + error.localizedDescription
        }
    }
}

/// Provider choice (shared by Settings and onboarding). Unavailable providers are hidden.
struct AIProviderPicker: View {
    @Bindable var ai = AISettings.shared

    var kinds: [AIProviderKind] {
        AIProviderKind.allCases.filter { k in
            switch k {
            case .apple: return ai.appleStatus.available || ai.kind == .apple
            case .claudeCLI: return ai.claudeCLIPath != nil || ai.kind == .claudeCLI
            default: return true
            }
        }
    }

    var body: some View {
        Picker("AI provider", selection: $ai.kind) {
            ForEach(kinds) { Text($0.title).tag($0) }
        }
        .onAppear { ai.refreshAppleStatus() }
        // Back from System Settings, where Apple Intelligence may have been turned on.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in ai.refreshAppleStatus() }
    }
}

// MARK: Agents (MCP)

struct AgentSettings: View {
    @Bindable var model: BrowserModel
    @Bindable var draft = SettingsDraft.shared
    let link = AgentLink.shared

    var body: some View {
        Form {
            Section {
                Toggle("Let AI agents use Cam", isOn: $model.agentControlEnabled)
                Text("Claude, Cursor or another AI agent on this Mac can then open pages here, read them, click and type for you. Cam's edges glow while it works. It never sees saved passwords or private tabs.")
                    .font(.caption).foregroundStyle(.secondary)
                if model.agentControlEnabled { status }
            }
            if model.agentControlEnabled {
                Section("1. Connect your agent (once)") {
                    LabeledContent("Claude Desktop") {
                        if draft.inClaudeDesktop {
                            Label("Added", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else {
                            Button("Add to Claude Desktop…") { addToClaudeDesktop() }
                        }
                    }
                    LabeledContent("Claude Code") {
                        Button("Copy Terminal Command") { copy(AgentConnect.claudeCodeCommand, L("Copied. Paste it into Terminal and press Return.")) }
                    }
                    LabeledContent("Cursor and others") {
                        Button("Copy JSON") { copy(AgentConnect.jsonSnippet, L("Copied. Paste it into the app's MCP settings (Cursor: ~/.cursor/mcp.json).")) }
                    }
                    if !draft.agentStatus.isEmpty { Text(draft.agentStatus).font(.caption).foregroundStyle(.secondary) }
                }
                Section("2. Restart that app") {
                    Text("Quit it completely and open it again, so it notices Cam.").font(.callout)
                }
                Section("3. Try it") {
                    HStack {
                        Text(AgentConnect.tryPrompt).font(.callout).textSelection(.enabled)
                        Spacer()
                        Button("Copy") { copy(AgentConnect.tryPrompt, "") }
                    }
                }
            }
            Section("Advanced") {
                Toggle("Allow running JavaScript in pages", isOn: $model.agentEvalEnabled)
                    .disabled(!model.agentControlEnabled)
                Text("Leave this off unless you know you need it: an agent could then read or change anything on the open page, including what you type. Pages filled from the password vault stay blocked.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Only programs on this Mac with Cam's access token get in, and websites never do. The token changes each time you turn this on. If you move Cam.app, connect your agent again.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { draft.inClaudeDesktop = AgentConnect.isInClaudeDesktop; draft.agentStatus = "" }
    }

    @ViewBuilder private var status: some View {
        switch link.state {
        case .connected(let who):
            Label("Connected: \(who)", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed:
            Label("Couldn't start: another program uses port \(String(AppIdentity.controlPort)). Quit it, then turn this off and on.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        case .waiting, .off:
            Label("Waiting for an agent. Follow the steps below.", systemImage: "hourglass").foregroundStyle(.secondary)
        }
    }

    private func copy(_ s: String, _ status: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        draft.agentStatus = status
    }

    private func addToClaudeDesktop() {
        let a = NSAlert()
        a.messageText = L("Add Cam to Claude Desktop?")
        a.informativeText = L("Cam will add a \"\(AppIdentity.mcpServerName)\" entry to Claude Desktop's config file and keep a backup of the old file next to it. Restart Claude Desktop afterwards.")
        a.addButton(withTitle: L("Add"))
        a.addButton(withTitle: L("Cancel"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        do {
            try AgentConnect.addServer(toConfigAt: AgentConnect.claudeDesktopConfig)
            draft.inClaudeDesktop = true
            draft.agentStatus = L("Added. Now quit Claude Desktop and open it again.")
        } catch {
            draft.agentStatus = "⚠️ " + error.localizedDescription
        }
    }
}

// MARK: Import

struct ImportSettings: View {
    @Bindable var model: BrowserModel
    @Bindable var draft = SettingsDraft.shared

    var body: some View {
        Form {
            Section("From another browser") {
                ImportControls(model: model)
            }
            Section("Bookmarks file") {
                Button("Import Bookmarks HTML File…") {
                    if let n = Importer.importBookmarksHTMLFile(into: model) { draft.importStatus = L("Imported \(n) bookmarks.") }
                }
                Text("Safari: File → Export → Bookmarks. Firefox: Bookmarks → Manage → Export. Arc and Chrome can export too.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Passwords") {
                Button("Import Passwords CSV…") { Vault.shared.importFromPasswordsApp() }
                Text("Export a CSV from Passwords/Safari, Chrome or Firefox. Cam encrypts the passwords into its vault and offers to move the CSV to the Trash.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// Browser picker + checkboxes + Import button (shared by Settings and onboarding).
struct ImportControls: View {
    @Bindable var model: BrowserModel
    @Bindable var draft = SettingsDraft.shared

    var body: some View {
        Picker("Browser", selection: $draft.importBrowser) {
            ForEach(SourceBrowser.available) { Text($0.name).tag($0) }
        }
        .onChange(of: draft.importBrowser) { draft.importBlocked = false; draft.importStatus = "" }
        Toggle("Bookmarks", isOn: $draft.importBookmarks)
        Toggle("History", isOn: $draft.importHistory)
        HStack {
            Button("Import") { Task { await run() } }
                .disabled(draft.importing || !(draft.importBookmarks || draft.importHistory))
            if draft.importing { ProgressView().controlSize(.small) }
            if !draft.importBlocked {
                Text(draft.importStatus).font(.caption).foregroundStyle(.secondary).lineLimit(4)
            }
        }
        if draft.importBlocked {
            VStack(alignment: .leading, spacing: 8) {
                Text("macOS keeps \(draft.importBrowser.name)'s files closed to other apps. Turn on Cam under Full Disk Access, then press Import again. Or export the bookmarks in \(draft.importBrowser.name) (File → Export) and choose that file.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Open Privacy Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")!)
                    }
                    Button("Import a File…") {
                        guard let n = Importer.importBookmarksHTMLFile(into: model) else { return }
                        draft.importBlocked = false
                        draft.importStatus = L("Imported \(n) bookmarks.")
                    }
                }
                .controlSize(.small)
            }
        }
    }

    private func run() async {
        draft.importing = true
        defer { draft.importing = false }
        let r = await Importer.run(draft.importBrowser, bookmarks: draft.importBookmarks, history: draft.importHistory, into: model)
        var parts: [String] = []
        if draft.importBookmarks { parts.append(L("\(r.bookmarks) new bookmarks")) }
        if draft.importHistory { parts.append(L("\(r.history) new history items")) }
        if r.pinned > 0 { parts.append(L("\(r.pinned) pinned tabs in \(r.spaces) spaces")) }
        draft.importStatus = parts.joined(separator: ", ") + (r.problems.isEmpty ? "" : "\n⚠️ " + r.problems.joined(separator: "\n"))
        draft.importBlocked = r.problems.contains { $0.contains("Full Disk Access") }
    }
}
