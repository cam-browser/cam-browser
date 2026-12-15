import AppKit
import SwiftUI

/// Short, Safari-like motion. Springs run only while something changes (no idle timers),
/// and everything turns off when macOS "Reduce motion" is on.
enum Motion {
    static var reduce: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// Tabs opening, closing and switching.
    static var snappy: Animation? { reduce ? nil : .snappy(duration: 0.28, extraBounce: 0.04) }
    /// Panels sliding in and out.
    static var smooth: Animation? { reduce ? nil : .smooth(duration: 0.3) }
    /// Page cross-fade when switching tabs.
    static var fade: Animation? { reduce ? nil : .easeOut(duration: 0.16) }

    static func run(_ animation: Animation?, _ body: () -> Void) {
        withAnimation(animation, body)
    }
}

/// Buttons dip slightly when pressed and spring back, like Safari's toolbar.
struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !Motion.reduce ? 0.92 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(Motion.reduce ? nil : .spring(response: 0.22, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableButtonStyle {
    static var pressable: PressableButtonStyle { PressableButtonStyle() }
}

/// A light trackpad tap (Force Touch trackpads). One-shot system call: no timers, no
/// per-frame work, so it costs effectively no CPU. Felt only while a finger is on the trackpad.
enum Haptic {
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "haptics") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "haptics") }
    }

    /// Switching tabs, a sidebar sliding in.
    static func tick() { perform(.alignment) }
    /// Pinning/hiding the sidebar: a slightly firmer step.
    static func step() { perform(.levelChange) }

    private static func perform(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        guard enabled else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }
}
