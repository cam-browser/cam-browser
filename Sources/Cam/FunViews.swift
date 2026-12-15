import SwiftUI

/// Watch-buddy bubble: a still Spark (no idle animation) + its comment. Hides after a while.
struct WatchBuddyBubble: View {
    let model: BrowserModel

    var body: some View {
        let buddy = model.buddy
        HStack(alignment: .bottom, spacing: 6) {
            if let text = buddy.bubble {
                VStack(alignment: .trailing, spacing: 4) {
                    Text(text)
                        .font(.system(size: 12.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button { buddy.saveMoment() } label: {
                            Label(buddy.bubbleSaved ? "Saved" : "Save moment", systemImage: buddy.bubbleSaved ? "checkmark" : "paperclip")
                        }
                        .disabled(buddy.bubbleSaved)
                        Button { buddy.bubble = nil } label: { Image(systemName: "xmark") }
                    }
                    .buttonStyle(.pressable)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                }
                .padding(.horizontal, 11).padding(.vertical, 8)
                .frame(maxWidth: 260, alignment: .trailing)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(AgentPalette.deep.opacity(0.93)))
                .transition(.scale(scale: 0.85, anchor: .bottomTrailing).combined(with: .opacity))
            } else {
                Text(buddy.thinking ? "…" : "🍿")
                    .font(.system(size: 11, weight: .bold))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .glassEffect(.regular, in: Capsule())
                    .help("Watch buddy is on (⌘⇧B)")
            }
            SparkMascot(size: 34, lastClick: .distantPast, animated: false)
        }
        .padding(14)
        .animation(Motion.smooth, value: buddy.bubble)
    }
}

/// Wikipedia race scoreboard over the page.
struct WikiRacePanel: View {
    let model: BrowserModel

    var body: some View {
        let race = model.race
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("🏁").font(.system(size: 15))
                Text(race.start).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Image(systemName: "arrow.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                Text(race.target).font(.system(size: 13, weight: .bold)).foregroundStyle(AgentPalette.orange).lineLimit(1)
                Spacer(minLength: 8)
                if race.isRunning {
                    // System-driven timer text: updates once a second without re-rendering the view.
                    Text(timerInterval: race.startedAt...Date.distantFuture, countsDown: false)
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                } else if let end = race.finishedAt {
                    Text(Duration.seconds(end.timeIntervalSince(race.startedAt)).formatted(.time(pattern: .minuteSecond)))
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                }
            }
            HStack(alignment: .top, spacing: 14) {
                row(label: "You", clicks: race.myClicks, path: race.myPath, thinking: false)
                row(label: "Spark", clicks: race.botClicks, path: race.botPath, thinking: race.botThinking)
            }
            if !race.message.isEmpty {
                Text(race.message).font(.system(size: 13, weight: .bold, design: .rounded))
            }
            HStack(spacing: 8) {
                if race.isRunning {
                    Button("Give Up") { race.giveUp() }
                } else if race.phase != .starting {
                    Button("Rematch") { Task { await race.begin() } }
                        .buttonStyle(.glassProminent).tint(AgentPalette.orange)
                    Button("Close") { race.close() }
                }
                if race.phase == .starting { ProgressView().controlSize(.small); Text("Picking articles…").font(.system(size: 11)) }
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: 520)
        .glassEffect(.regular.tint(AgentPalette.orange.opacity(0.10)), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.top, 12)
        .animation(Motion.smooth, value: race.phase)
    }

    private func row(label: LocalizedStringKey, clicks: Int, path: [String], thinking: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(label).font(.system(size: 11, weight: .semibold))
                Text("\(clicks) clicks").font(.system(size: 10)).foregroundStyle(.secondary)
                if thinking { Text("…").font(.system(size: 11, weight: .bold)).foregroundStyle(AgentPalette.orange) }
            }
            Text(path.suffix(4).joined(separator: " → "))
                .font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
