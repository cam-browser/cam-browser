import Darwin
import SwiftUI
import WebKit

/// Per-tab memory & CPU, like Activity Monitor but for Cam's tabs.
/// Each tab's page runs in its own WebKit process; we read that process's footprint and CPU time
/// with `proc_pid_rusage` (a cheap syscall). Sampled every 2 s only while the panel is open;
/// otherwise every 15 s for the sidebar total and the runaway-tab warning.
struct TabUsage {
    var memory: UInt64 = 0      // bytes (phys footprint, what Activity Monitor shows)
    var cpu: Double = 0         // percent of one core since the previous sample
    var pid: pid_t = 0
}

enum ProcUsage {
    private static let timebase: (numer: UInt64, denom: UInt64) = {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        return (UInt64(tb.numer), UInt64(max(tb.denom, 1)))
    }()

    /// Footprint (bytes) and total CPU time (ns) of a process, or nil if it's gone.
    static func sample(_ pid: pid_t) -> (footprint: UInt64, cpuNs: UInt64)? {
        guard pid > 0 else { return nil }
        var info = rusage_info_v4()
        let r = withUnsafeMutablePointer(to: &info) { ptr -> Int32 in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        guard r == 0 else { return nil }
        let ticks = info.ri_user_time + info.ri_system_time
        return (info.ri_phys_footprint, ticks * timebase.numer / timebase.denom)
    }

    /// The WebKit content process behind a web view (0 if it has none yet, e.g. a sleeping tab).
    @MainActor static func pid(of webView: WKWebView) -> pid_t {
        let sel = NSSelectorFromString("_webProcessIdentifier")
        guard webView.responds(to: sel), let n = webView.value(forKey: "_webProcessIdentifier") as? NSNumber else { return 0 }
        return n.int32Value
    }

    static func format(_ bytes: UInt64) -> String {
        let mb = Double(bytes) / 1_048_576
        return mb >= 1024 ? String(format: "%.1f GB", mb / 1024) : String(format: "%.0f MB", mb)
    }
}

extension BrowserModel {
    /// Samples every tab (and Cam itself). `interval` = seconds since the last sample, for CPU %.
    func sampleUsage() {
        let now = Date()
        let dt = max(0.5, now.timeIntervalSince(usageSampledAt))
        usageSampledAt = now
        var next: [UUID: TabUsage] = [:]
        var seenPIDs = Set<pid_t>()
        var total: UInt64 = 0
        for tab in tabs {
            let pid = tab.isAsleep ? 0 : ProcUsage.pid(of: tab.webView)
            var u = TabUsage(pid: pid)
            if let s = ProcUsage.sample(pid) {
                u.memory = s.footprint
                if let prev = usageCPU[pid] { u.cpu = Double(s.cpuNs &- prev) / (dt * 1e9) * 100 }
                usageCPU[pid] = s.cpuNs
                if seenPIDs.insert(pid).inserted { total += s.footprint }   // tabs can share a process
            }
            next[tab.id] = u
        }
        if let me = ProcUsage.sample(getpid()) {
            camUsage.memory = me.footprint
            if let prev = usageCPU[getpid()] { camUsage.cpu = Double(me.cpuNs &- prev) / (dt * 1e9) * 100 }
            usageCPU[getpid()] = me.cpuNs
            total += me.footprint
        }
        usage = next
        usageTotal = total
        detectRunawayTab()
    }

    /// A background tab using lots of CPU for two samples in a row → offer to put it to sleep.
    private func detectRunawayTab() {
        guard cpuHogID == nil || usage[cpuHogID!] == nil else { return }
        for tab in tabs where tab.id != selectedID && !tab.isAsleep {
            let c = usage[tab.id]?.cpu ?? 0
            if c > 60 {
                hotStreak[tab.id, default: 0] += 1
                if hotStreak[tab.id]! >= 2 && !dismissedHogs.contains(tab.id) {
                    cpuHogID = tab.id
                    Haptic.tick()
                    return
                }
            } else {
                hotStreak[tab.id] = 0
            }
        }
    }

    func openUsagePanel(_ open: Bool) {
        usageOpen = open
        usageTask?.cancel()
        guard open else { return }
        usageTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled, self.usageOpen {
                self.sampleUsage()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func sleepTab(_ tab: Tab) {
        guard !shownIDs.contains(tab.id) else { return }
        tab.sleep()
        if cpuHogID == tab.id { cpuHogID = nil }
        sampleUsage()
    }
}

/// The panel in the sidebar: heaviest first, with Sleep / Close.
struct TabMemoryPanel: View {
    @Bindable var model: BrowserModel

    var body: some View {
        let rows = model.tabs.sorted { (model.usage[$0.id]?.memory ?? 0) > (model.usage[$1.id]?.memory ?? 0) }
        let heaviest = rows.first.map { model.usage[$0.id]?.memory ?? 0 } ?? 0
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "memorychip").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Text("Tab Memory").font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(ProcUsage.format(model.usageTotal)).font(.system(size: 11, weight: .semibold).monospacedDigit())
            }
            ForEach(rows) { tab in
                let u = model.usage[tab.id] ?? TabUsage()
                HStack(spacing: 6) {
                    Text(tab.isAsleep ? "💤" : (u.cpu > 60 ? "🔥" : "•")).font(.system(size: 10)).frame(width: 14)
                    Text(tab.title).font(.system(size: 11.5)).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(tab.isAsleep ? "—" : ProcUsage.format(u.memory))
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(!tab.isAsleep && u.memory == heaviest && heaviest > 300 * 1_048_576 ? Color.red : Color.secondary)
                    Text(tab.isAsleep ? "" : String(format: "%.0f%%", u.cpu))
                        .font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.secondary)
                        .frame(width: 30, alignment: .trailing)
                    Button { model.sleepTab(tab) } label: { Image(systemName: "moon.zzz") }
                        .buttonStyle(.pressable).help("Sleep (frees its memory)")
                        .disabled(tab.isAsleep || tab.id == model.selectedID)
                        .opacity(tab.isAsleep || tab.id == model.selectedID ? 0.3 : 1)
                    Button { model.close(tab) } label: { Image(systemName: "xmark") }
                        .buttonStyle(.pressable).help("Close")
                }
                .font(.system(size: 10))
            }
            HStack(spacing: 6) {
                Text("•").font(.system(size: 10)).frame(width: 14)
                Text("Cam itself").font(.system(size: 11.5)).foregroundStyle(.secondary)
                Spacer()
                Text(ProcUsage.format(model.camUsage.memory)).font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.secondary)
                Text(String(format: "%.0f%%", model.camUsage.cpu)).font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(.secondary).frame(width: 30, alignment: .trailing)
                Color.clear.frame(width: 34, height: 1)
            }
        }
        .padding(10)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// "This tab is eating your CPU" strip.
struct CPUHogStrip: View {
    @Bindable var model: BrowserModel
    let tab: Tab

    var body: some View {
        HStack(spacing: 6) {
            Text("🔥").font(.system(size: 12))
            VStack(alignment: .leading, spacing: 1) {
                Text(tab.title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                Text("is using a lot of CPU in the background").font(.system(size: 10)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("Sleep") { model.sleepTab(tab) }.buttonStyle(.glassProminent).tint(.orange)
            Button { model.dismissedHogs.insert(tab.id); model.cpuHogID = nil } label: { Image(systemName: "xmark") }
                .buttonStyle(.pressable)
        }
        .controlSize(.small)
        .padding(9)
        .glassEffect(.regular.tint(.orange.opacity(0.12)), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
