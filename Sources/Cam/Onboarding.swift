import AppKit
import SwiftUI

/// First-run welcome: tab layout → AI provider → import & default browser → macOS permissions. Shown once
/// (Settings → General → Show Welcome Again brings it back).
struct OnboardingView: View {
    @Bindable var model: BrowserModel
    @Bindable var ai = AISettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Welcome to Cam").font(.title2.weight(.semibold))
                    Text(stepTitle).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(model.onboardingStep + 1)/4").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Divider()
            Group {
                switch model.onboardingStep {
                case 0: layoutStep
                case 1: aiStep
                case 2: importStep
                default: PermissionsStep()
                }
            }
            .frame(maxWidth: .infinity, minHeight: 240, alignment: .topLeading)
            Divider()
            HStack {
                if model.onboardingStep > 0 {
                    Button("Back") { model.onboardingStep -= 1 }
                }
                Spacer()
                Button("Skip") { finish() }.buttonStyle(.borderless)
                Button(model.onboardingStep == 3 ? L("Start Browsing") : L("Continue")) {
                    if model.onboardingStep == 3 { finish() } else { model.onboardingStep += 1 }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.glassProminent)
            }
        }
        .padding(22)
        .frame(width: 520)
    }

    private var stepTitle: String {
        switch model.onboardingStep {
        case 0: return L("A clear, quiet browser for your Mac.")
        case 1: return L("Spark, your AI helper, works with the AI you choose.")
        case 2: return L("Bring your bookmarks and history, and your spaces from Arc.")
        default: return L("Permissions, all in one place.")
        }
    }

    private var layoutStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Where should your tabs go?").font(.headline)
            HStack(spacing: 12) {
                layoutCard(.vertical, title: L("Sidebar"), symbol: "sidebar.left")
                layoutCard(.horizontal, title: L("Top bar"), symbol: "rectangle.topthird.inset.filled")
            }
            Text("You can switch any time with ⌥⌘T.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func layoutCard(_ layout: TabLayout, title: String, symbol: String) -> some View {
        Button { Motion.run(Motion.smooth) { model.tabLayout = layout } } label: {
            VStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 30))
                Text(title)
            }
            .frame(maxWidth: .infinity, minHeight: 100)
            .background(RoundedRectangle(cornerRadius: 12).fill(model.tabLayout == layout ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(model.tabLayout == layout ? Color.accentColor : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
    }

    private var aiStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ask about any page (⌘J), merge clips with Magnet, watch videos with a buddy. Pick where the AI runs:")
                .fixedSize(horizontal: false, vertical: true)
            Form { AIProviderPicker() }.formStyle(.grouped).frame(height: 70).scrollDisabled(true)
            Group {
                switch ai.kind {
                case .apple: Text("Runs on this Mac: free, private, no account. Best for short pages.")
                case .anthropic, .openAI: Text("Add your API key in Settings → AI after this (it's stored in your Keychain).")
                case .claudeCLI: Text("Uses your Claude Code login through the claude command.")
                case .none: Text("AI features stay hidden until you choose a provider in Settings → AI.")
                }
            }
            .font(.callout).foregroundStyle(.secondary)
            if !ai.appleStatus.available {
                Text(ai.appleStatus.reason).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var importStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Form { ImportControls(model: model) }.formStyle(.grouped).frame(height: SettingsDraft.shared.importBlocked ? 300 : 200)
            Text("Passwords come later: Settings → Import.").font(.caption).foregroundStyle(.secondary)
            HStack {
                if model.isDefaultBrowser {
                    Label("Cam is your default browser", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                } else {
                    Button("Make Cam the Default Browser") { model.makeDefaultBrowser() }
                }
            }
        }
    }

    private func finish() {
        UserDefaults.standard.set(true, forKey: "onboarded")
        model.onboardingOpen = false
        model.onboardingStep = 0
    }
}
