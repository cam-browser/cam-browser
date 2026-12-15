import AVFoundation
import AppKit
import SwiftUI
import UserNotifications

// The last setup step: the macOS permissions Cam can use, asked one after another instead of popping up
// later in the middle of something. All are optional, every dialog is macOS's own, and sites still have
// to ask for the camera, microphone and notifications themselves.

enum SystemPermission: String, CaseIterable, Identifiable {
    case notifications, camera, microphone, downloads, notes
    var id: String { rawValue }

    var title: String {
        switch self {
        case .notifications: return L("Notifications")
        case .camera: return L("Camera")
        case .microphone: return L("Microphone")
        case .downloads: return L("Downloads folder")
        case .notes: return L("Notes")
        }
    }

    var why: String {
        switch self {
        case .notifications: return L("Messages from sites you allow, like mail or chat.")
        case .camera: return L("Video calls. Every site still asks you first.")
        case .microphone: return L("Calls and voice. Every site still asks you first.")
        case .downloads: return L("To save the files you download.")
        case .notes: return L("To save a merged Magnet note to the Notes app.")
        }
    }

    var symbol: String {
        switch self {
        case .notifications: return "bell"
        case .camera: return "video"
        case .microphone: return "mic"
        case .downloads: return "arrow.down.circle"
        case .notes: return "note.text"
        }
    }

    /// Its page in System Settings, for changing a "no" later.
    var settingsURL: URL? {
        let page: String
        switch self {
        case .notifications: return URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")
        case .camera: page = "Privacy_Camera"
        case .microphone: page = "Privacy_Microphone"
        case .downloads: page = "Privacy_FilesAndFolders"
        case .notes: page = "Privacy_Automation"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)")
    }
}

@MainActor @Observable
final class Permissions {
    static let shared = Permissions()
    enum State { case unknown, granted, denied }

    private(set) var states: [SystemPermission: State] = [:]
    /// The one macOS is asking about right now.
    private(set) var asking: SystemPermission?

    func state(_ p: SystemPermission) -> State { states[p] ?? .unknown }
    var open: [SystemPermission] { SystemPermission.allCases.filter { state($0) == .unknown } }

    /// Reads what macOS already knows, without asking anything. The Downloads folder and Notes can't be
    /// checked silently, so their last answer is remembered.
    func refresh() async {
        let n = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        states[.notifications] = n == .notDetermined ? .unknown : n == .denied ? .denied : .granted
        for (p, type) in [(SystemPermission.camera, AVMediaType.video), (.microphone, .audio)] {
            switch AVCaptureDevice.authorizationStatus(for: type) {
            case .authorized: states[p] = .granted
            case .notDetermined: states[p] = .unknown
            default: states[p] = .denied
            }
        }
        for p in [SystemPermission.downloads, .notes] {
            states[p] = (UserDefaults.standard.object(forKey: Self.key(p)) as? Bool).map { $0 ? .granted : .denied } ?? .unknown
        }
    }

    private static func key(_ p: SystemPermission) -> String { "permission." + p.rawValue }

    /// Shows macOS's dialog and waits for the answer.
    func ask(_ p: SystemPermission) async {
        guard asking == nil else { return }
        asking = p
        defer { asking = nil }
        let ok: Bool
        switch p {
        case .notifications:
            ok = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        case .camera: ok = await AVCaptureDevice.requestAccess(for: .video)
        case .microphone: ok = await AVCaptureDevice.requestAccess(for: .audio)
        case .downloads:
            // Looking into the folder is what makes macOS ask. The names are not used.
            ok = await Task.detached {
                let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
                return (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) != nil
            }.value
            UserDefaults.standard.set(ok, forKey: Self.key(p))
        case .notes:
            guard let answer = await Self.askNotes() else { return }      // Notes didn't open: ask another time
            ok = answer
            UserDefaults.standard.set(ok, forKey: Self.key(p))
        }
        states[p] = ok ? .granted : .denied
    }

    func askAll() async {
        for p in open { await ask(p) }
    }

    /// macOS only asks about controlling an app that is running, so Notes opens in the background first.
    private static func askNotes() async -> Bool? {
        let id = "com.apple.Notes"
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let conf = NSWorkspace.OpenConfiguration()
        conf.activates = false
        conf.hides = true
        guard (try? await NSWorkspace.shared.openApplication(at: url, configuration: conf)) != nil else { return nil }
        return await Task.detached { () -> Bool? in
            let target = NSAppleEventDescriptor(bundleIdentifier: id)
            for _ in 0..<10 {
                let status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, true)
                if status == noErr { return true }
                if status != OSStatus(procNotFound) { return false }
                try? await Task.sleep(for: .milliseconds(300))
            }
            return nil
        }.value
    }
}

struct PermissionsStep: View {
    @Bindable var p = Permissions.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("macOS asks for each of these once.").font(.headline)
                Spacer()
                if !p.open.isEmpty {
                    Button("Ask Me One by One") { Task { await p.askAll() } }.disabled(p.asking != nil)
                }
            }
            VStack(spacing: 0) {
                ForEach(SystemPermission.allCases) { item in
                    row(item)
                    if item != SystemPermission.allCases.last { Divider().padding(.leading, 40) }
                }
            }
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(0.08)))
            Text("All optional: Cam works without them, and you can change them in System Settings. Cam never asks for screen recording, accessibility or your location.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .task { await p.refresh() }
    }

    private func row(_ item: SystemPermission) -> some View {
        HStack(spacing: 12) {
            Image(systemName: item.symbol).font(.system(size: 15)).frame(width: 20).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                Text(item.why).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if p.asking == item {
                ProgressView().controlSize(.small)
            } else {
                switch p.state(item) {
                case .granted: Label("Allowed", systemImage: "checkmark.circle.fill").labelStyle(.iconOnly).foregroundStyle(.green)
                case .denied: Button("Change…") { if let u = item.settingsURL { NSWorkspace.shared.open(u) } }.controlSize(.small)
                case .unknown: Button("Allow…") { Task { await p.ask(item) } }.controlSize(.small).disabled(p.asking != nil)
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
    }
}
