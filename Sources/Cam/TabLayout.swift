import SwiftUI

/// Vertical (sidebar) or horizontal (Safari-like top strip) tabs.
enum TabLayout: String { case vertical, horizontal }

extension BrowserModel {
    func saveSidebarWidth() { UserDefaults.standard.set(sidebarWidth, forKey: "sidebarWidth") }

    func toggleTabLayout() {
        Motion.run(Motion.smooth) { tabLayout = tabLayout == .vertical ? .horizontal : .vertical }
    }
}

/// One tab in the horizontal strip; the selected tab's glass slides between pills.
struct HTabPill: View {
    let tab: Tab
    let selected: Bool
    let glassNS: Namespace.ID
    let onSelect: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            if tab.isLoading { ProgressView().controlSize(.mini) }
            else if tab.isPrivate { Image(systemName: "eyeglasses").font(.system(size: 10)).foregroundStyle(.purple) }
            else if tab.pinned { Image(systemName: tab.isAsleep ? "pin" : "pin.fill").font(.system(size: 9)).foregroundStyle(.secondary) }
            else if tab.isAsleep { Image(systemName: "moon.zzz").font(.system(size: 10)).foregroundStyle(.secondary) }
            Text(tab.title)
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                .lineLimit(1)
                .frame(maxWidth: tab.pinned ? 110 : 190, alignment: .leading)
            if BrowserModel.current?.split(containing: tab) != nil {
                Image(systemName: "rectangle.split.2x1").font(.system(size: 9)).foregroundStyle(.secondary)
            }
            SpeakerButton(tab: tab)
            if let n = tab.unreadCount {
                Text(n > 99 ? "99+" : "\(n)")
                    .font(.system(size: 9, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill(Color.red.opacity(0.85)))
            }
            Button(action: onClose) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                    .frame(width: 16, height: 16).contentShape(Circle())
            }
            .buttonStyle(.pressable)
            .opacity(tab.hovering || selected ? 0.8 : 0)
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(height: 28)
        .contentShape(Capsule())
        .onTapGesture(perform: onSelect)
        .onHover { tab.hovering = $0 }
        .modifier(PillGlass(selected: selected, hovering: tab.hovering, ns: glassNS))
        .modifier(TabActions(tab: tab))
    }
}

private struct PillGlass: ViewModifier {
    let selected: Bool
    let hovering: Bool
    let ns: Namespace.ID
    func body(content: Content) -> some View {
        if selected {
            content.glassEffect(.regular.tint(.white.opacity(0.35)).interactive(), in: Capsule())
                .glassEffectID("selected-htab", in: ns)
        } else {
            content.hoverLight(14, on: hovering).background(Capsule().fill(.white.opacity(0.06)))
        }
    }
}
