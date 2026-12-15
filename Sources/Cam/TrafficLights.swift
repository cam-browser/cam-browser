import AppKit

/// Puts the window's red/yellow/green buttons on the same line as Cam's own buttons.
/// macOS lays them out in a ~28 pt title bar (centre ≈ 14 pt from the top); Cam's first row is
/// centred lower, so we make the (transparent) title bar taller and centre the buttons in it.
/// macOS re-lays them out on resize, focus and full-screen changes, so it's re-applied then.
@MainActor
final class TrafficLights {
    static let centerY: CGFloat = 25          // = Cam's first row: 11 pt padding + 28 pt row / 2 (vertical), 8 + 34/2 (horizontal)
    private var observers: [NSObjectProtocol] = []
    /// Cam's main window (also used to tell it apart from WebKit's own video full-screen window).
    private(set) weak var window: NSWindow?

    func attach(_ w: NSWindow) {
        window = w
        let names: [Notification.Name] = [NSWindow.didResizeNotification, NSWindow.didBecomeKeyNotification,
                                          NSWindow.didResignKeyNotification, NSWindow.didExitFullScreenNotification,
                                          NSWindow.didEndLiveResizeNotification, NSWindow.didBecomeMainNotification]
        for n in names {
            observers.append(NotificationCenter.default.addObserver(forName: n, object: w, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.apply() }
            })
        }
        apply()
    }

    func apply() {
        guard let w = window, !w.styleMask.contains(.fullScreen),
              let close = w.standardWindowButton(.closeButton),
              let titlebar = close.superview, let container = titlebar.superview else { return }
        let height = Self.centerY * 2
        // The container sits at the top of the (non-flipped) frame view.
        var cf = container.frame
        if abs(cf.height - height) > 0.5 {
            cf.size.height = height
            cf.origin.y = w.frame.height - height
            container.frame = cf
        }
        var tf = titlebar.frame
        if abs(tf.height - height) > 0.5 { tf.size.height = height; tf.origin.y = 0; titlebar.frame = tf }
        for type: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
            guard let b = w.standardWindowButton(type) else { continue }
            let y = (height - b.frame.height) / 2
            if abs(b.frame.origin.y - y) > 0.5 { b.setFrameOrigin(NSPoint(x: b.frame.origin.x, y: y)) }
        }
    }
}
