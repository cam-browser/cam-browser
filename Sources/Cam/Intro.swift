import AppKit
import QuartzCore

// The first-launch intro: the app icon's "Sunrise sea", full screen. Horizon, sea, sky, sun and
// reflections arrive one by one, light fills the scene, then it turns fully clear and what's left is
// Cam's own empty glass window. The welcome lines appear in it, then the feature tour (Tour.swift) and setup.
//
// All motion is Core Animation, scheduled once on a transparent window above everything (no per-frame
// code, no SwiftUI). A click or any key goes on to the tour, Esc straight to setup. Plays once; Settings → Show Welcome Again replays it.

/// The launch video's typefaces (Resources/Fonts), used by the intro and the tour.
enum IntroFont {
    static func mono(_ s: CGFloat) -> NSFont {
        load("JetBrainsMono", "JetBrainsMonoRoman-Medium", s) ?? .monospacedSystemFont(ofSize: s, weight: .medium)
    }
    static func accent(_ s: CGFloat) -> NSFont {
        load("SpaceMono-BoldItalic", "SpaceMono-BoldItalic", s) ?? .monospacedSystemFont(ofSize: s, weight: .bold)
    }
    private static func load(_ file: String, _ name: String, _ size: CGFloat) -> NSFont? {
        guard let url = Bundle.main.url(forResource: file, withExtension: "woff2", subdirectory: "Fonts"),
              let all = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              let d = all.first(where: { CTFontDescriptorCopyAttribute($0, kCTFontNameAttribute) as? String == name }) ?? all.first
        else { return nil }
        return CTFontCreateWithFontDescriptor(d, size, nil) as NSFont
    }
}

@MainActor
final class Intro {
    static let shared = Intro()
    private var window: IntroWindow?
    private var covered: (() -> Void)?
    private var done: ((_ skipAll: Bool) -> Void)?
    private var steps: Task<Void, Never>?
    private var resignObserver: NSObjectProtocol?
    private var keyMonitor: Any?

    static var seen: Bool {
        get { UserDefaults.standard.bool(forKey: "introSeen") }
        set { UserDefaults.standard.set(newValue, forKey: "introSeen") }
    }

    /// Plays over `main`'s screen. `covered` runs once the scene hides the screen (time to show the main
    /// window under it), `done` at the end; both run once, also when skipped. `words` = where in the main
    /// window (bottom-left origin) the lines go.
    func play(over main: NSWindow, words: NSRect, covered: @escaping () -> Void, done: @escaping (_ skipAll: Bool) -> Void) {
        guard window == nil, let screen = main.screen ?? NSScreen.main else { covered(); done(false); return }
        self.done = done
        Self.seen = true
        let w = IntroWindow(screen: screen)
        let area = words.offsetBy(dx: main.frame.minX - screen.frame.minX, dy: main.frame.minY - screen.frame.minY)
        let view = IntroView(frame: NSRect(origin: .zero, size: screen.frame.size), scale: screen.backingScaleFactor, words: area,
                             darkInk: Self.lightWindowBehind(words.offsetBy(dx: main.frame.minX, dy: main.frame.minY), main: main))
        view.onSkip = { [weak self] in self?.end(fade: 0.4) }
        w.contentView = view
        window = w
        NSApp.activate()
        w.orderFrontRegardless()
        // The main window stays the key window (its glass looks active), so keys are caught here.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            if e.modifierFlags.contains(.command) { return e }
            MainActor.assumeIsolated { self?.end(fade: 0.4, skipAll: e.keyCode == 53) }
            return nil
        }
        NSCursor.setHiddenUntilMouseMoves(true)
        view.start()
        // Switching to another app ends it: it must never cover what someone else is doing.
        resignObserver = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
                                                                object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.end(fade: 0.2) }
        }
        self.covered = covered
        let length = view.length
        steps = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            if Task.isCancelled { return }
            self?.uncover()
            try? await Task.sleep(for: .seconds(length - 1.2))
            if !Task.isCancelled { self?.end(fade: 0) }
        }
    }

    /// Is another app's window behind the lines, in light mode? Then it's most likely white (System Settings, right
    /// after allowing Cam to open), and white letters would disappear. Only window positions are read, not what they show.
    private static func lightWindowBehind(_ area: NSRect, main: NSWindow) -> Bool {
        guard BrowserModel.current?.systemDark != true, let top = NSScreen.screens.first?.frame.height,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return false }
        let flipped = CGRect(x: area.minX, y: top - area.maxY, width: area.width, height: area.height)
        return list.contains { w in
            guard w[kCGWindowLayer as String] as? Int == 0, w[kCGWindowOwnerPID as String] as? Int32 != getpid(),
                  let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b) else { return false }
            let part = r.intersection(flipped)
            return !part.isNull && part.width * part.height > flipped.width * flipped.height * 0.35
        }
    }

    private func uncover() { covered?(); covered = nil }

    private func end(fade: Double, skipAll: Bool = false) {
        guard let w = window, let finish = done else { return }
        done = nil
        steps?.cancel()
        uncover()
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
        if let o = resignObserver { NotificationCenter.default.removeObserver(o); resignObserver = nil }
        w.ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = fade
            w.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                w.orderOut(nil)
                self.window = nil
                finish(skipAll)
            }
        })
    }
}

private final class IntroWindow: NSWindow {
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(NSWindow.Level.mainMenu.rawValue + 1)     // above the menu bar and the Dock
        collectionBehavior = [.fullScreenAuxiliary, .transient, .ignoresCycle]
        animationBehavior = .none
    }
    override var canBecomeKey: Bool { false }
}

private final class IntroView: NSView {
    var onSkip: (() -> Void)?
    private let stage = CALayer()
    private let scale: CGFloat
    /// Where the lines go (y down).
    private let words: NSRect
    /// Dark letters with a light edge instead of white ones.
    private let darkInk: Bool
    private let calm = Motion.reduce
    private var base: CFTimeInterval = 0

    /// When each part begins, in seconds.
    private enum At {
        static let horizon = 0.5, sea = 1.1, sky = 1.7, sun = 2.1, stripes = 4.4, light = 4.6, sheen = 5.7
        static let clear = 7.4, words = 9.4, leave = 14.0
    }
    private var shift: Double { calm ? At.clear - 2.4 : 0 }        // Reduce Motion: no build-up, only fades
    var length: Double { At.leave + 1.0 - shift }

    init(frame: NSRect, scale: CGFloat, words: NSRect, darkInk: Bool) {
        self.scale = scale
        self.darkInk = darkInk
        self.words = NSRect(x: words.minX, y: frame.height - words.maxY, width: words.width, height: words.height)
        super.init(frame: frame)
        layer = CALayer()
        wantsLayer = true
        // y grows downward, like the icon's drawing code. On its own layer: AppKit resets the flag on a view's layer.
        stage.isGeometryFlipped = true
        stage.frame = bounds
        layer?.addSublayer(stage)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(L("Welcome to Cam Browser. Cam means “glass” in Turkish."))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onSkip?() }

    // MARK: timeline

    private static let arrive = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
    private static let rise = CAMediaTimingFunction(controlPoints: 0.3, 0.1, 0.25, 1)
    private static let drift = CAMediaTimingFunction(controlPoints: 0.45, 0, 0.2, 1)
    private static let soft = CAMediaTimingFunction(name: .easeInEaseOut)

    private func move(_ l: CALayer, _ key: String, _ values: [Any], at: Double, for d: Double,
                      times: [NSNumber]? = nil, curve: CAMediaTimingFunction = drift) {
        let a = CAKeyframeAnimation(keyPath: key)
        a.values = values
        a.keyTimes = times
        a.timingFunctions = Array(repeating: curve, count: values.count - 1)
        a.beginTime = base + max(0, at - shift)
        a.duration = d
        a.fillMode = .both
        a.isRemovedOnCompletion = false
        l.add(a, forKey: key)
    }

    /// Motion that only makes sense as movement; with Reduce Motion the layer just sits in its final place.
    private func build(_ l: CALayer, _ key: String, _ values: [Any], at: Double, for d: Double,
                       times: [NSNumber]? = nil, curve: CAMediaTimingFunction = drift) {
        if !calm { move(l, key, values, at: at, for: d, times: times, curve: curve) }
    }

    func start() {
        let root = stage
        base = root.convertTime(CACurrentMediaTime(), from: nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let scene = makeScene()
        root.addSublayer(scene)
        move(scene, "opacity", [0, 1, 1, 0], at: shift, for: At.clear + 2.4 - shift,
             times: [0, NSNumber(value: 0.7 / (At.clear + 2.4 - shift)), NSNumber(value: (At.clear - shift) / (At.clear + 2.4 - shift)), 1],
             curve: Self.soft)
        addWords(to: root)
        CATransaction.commit()
    }

    // MARK: the icon's scene, full screen

    private static func rgb(_ h: UInt32, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((h >> 16) & 255) / 255, green: CGFloat((h >> 8) & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
    }

    private func gradient(_ frame: CGRect, _ colors: [CGColor], _ stops: [NSNumber]) -> CAGradientLayer {
        let g = CAGradientLayer()
        g.frame = frame
        g.colors = colors
        g.locations = stops
        return g
    }

    private func glow(center: CGPoint, radius: CGFloat, _ colors: [CGColor], _ stops: [NSNumber]) -> CAGradientLayer {
        let g = gradient(CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2), colors, stops)
        g.type = .radial
        g.startPoint = CGPoint(x: 0.5, y: 0.5)
        g.endPoint = CGPoint(x: 1, y: 1)
        return g
    }

    private func makeScene() -> CALayer {
        let rgb = Self.rgb
        let w = bounds.width, h = bounds.height, horizon = (h * 0.57).rounded(), mid = w / 2
        let r = h * 0.19, unit = r / 0.17                   // `unit` = the icon's pane width at this size
        let scene = CALayer()
        scene.frame = bounds
        scene.masksToBounds = true
        scene.backgroundColor = rgb(0x070D1C, 1)

        // Sky: night → first light → the icon's sunrise.
        let day = [rgb(0xFF8F66, 1), rgb(0xFFD3A0, 1), rgb(0xFFE4BD, 1)]
        let sky = gradient(CGRect(x: 0, y: 0, width: w, height: horizon), day, [0, 0.9, 1])
        scene.addSublayer(sky)
        build(sky, "colors", [[rgb(0x070D1C, 1), rgb(0x0B1428, 1), rgb(0x101B34, 1)],
                              [rgb(0x232A55, 1), rgb(0x8A5573, 1), rgb(0xE07F62, 1)], day],
              at: At.sky, for: 3.6, times: [0, 0.5, 1], curve: Self.soft)

        // Everything in the air is cut off at the horizon, so the sun really comes up from under it.
        let air = CALayer()
        air.frame = sky.frame
        air.masksToBounds = true
        scene.addSublayer(air)
        let center = CGPoint(x: mid, y: horizon)
        let halo = glow(center: center, radius: r * 4.2, [rgb(0xFFC48A, 0.95), rgb(0xFFB070, 0.42), rgb(0xFFB070, 0)], [0.1, 0.36, 1])
        air.addSublayer(halo)
        build(halo, "opacity", [0, 0.55, 1], at: At.sun - 0.5, for: 3.6, times: [0, 0.5, 1], curve: Self.soft)
        build(halo, "transform.scale", [0.45, 1], at: At.sun - 0.5, for: 3.8)

        // Light: the sky brightens from the sun outwards and settles. Behind the sun, so its orange stays pure.
        let bloom = glow(center: center, radius: max(w, h) * 0.8, [rgb(0xFFF1D8, 0.95), rgb(0xFFE2B8, 0.4), rgb(0xFFD9A8, 0)], [0, 0.35, 1])
        bloom.opacity = 0.1
        air.addSublayer(bloom)
        build(bloom, "opacity", [0, 0.85, 0.1], at: At.light, for: 3.0, times: [0, 0.4, 1], curve: Self.soft)

        let sun = CALayer()
        sun.frame = CGRect(x: mid - r, y: horizon - r, width: r * 2, height: r * 2)
        sun.cornerRadius = r
        sun.backgroundColor = rgb(0xFF6A33, 1)
        air.addSublayer(sun)
        build(sun, "transform.translation.y", [r * 1.12, 0], at: At.sun, for: 3.6, curve: Self.rise)
        build(sun, "backgroundColor", [rgb(0xC9301E, 1), rgb(0xFF6A33, 1), rgb(0xFF8148, 1), rgb(0xFF6A33, 1)],
              at: At.sun, for: 5.0, times: [0, 0.5, 0.7, 1], curve: Self.soft)

        // Sea.
        let sea = CALayer()
        sea.frame = CGRect(x: 0, y: horizon, width: w, height: h - horizon)
        sea.masksToBounds = true
        let seaDay = [rgb(0x2F74A8, 1), rgb(0x163C61, 1)]
        let water = gradient(sea.bounds, seaDay, [0, 1])
        sea.addSublayer(water)
        build(water, "colors", [[rgb(0x13243F, 1), rgb(0x070D1C, 1)], seaDay], at: At.sky + 0.4, for: 3.2, curve: Self.soft)
        let warm = glow(center: CGPoint(x: mid, y: 0), radius: r * 2.6, [rgb(0xFFB070, 0.42), rgb(0xFF9A62, 0.14), rgb(0xFF9A62, 0)], [0, 0.4, 1])
        sea.addSublayer(warm)
        warm.opacity = 0.6
        build(warm, "opacity", [0, 0.6, 1, 0.6], at: At.sun + 0.5, for: 4.8, times: [0, 0.45, 0.65, 1], curve: Self.soft)
        scene.addSublayer(sea)
        build(sea, "transform.translation.y", [h - horizon, 0], at: At.sea, for: 1.9, curve: Self.arrive)

        // Horizon line, drawn from the middle outwards.
        let line = CALayer()
        line.frame = CGRect(x: 0, y: horizon - 1, width: w, height: 2)
        line.backgroundColor = rgb(0xFFE2BF, 0.8)
        scene.addSublayer(line)
        build(line, "transform.scale.x", [0.0001, 1], at: At.horizon, for: 1.7, curve: Self.arrive)
        build(line, "opacity", [0, 1], at: At.horizon, for: 0.5, curve: Self.soft)

        // Reflections, one after another, like the icon's five bars.
        for (i, f) in [0.34, 0.25, 0.17, 0.10, 0.05].enumerated() {
            let bar = CALayer()
            let bw = unit * f, bh = unit * 0.018
            bar.frame = CGRect(x: mid - bw / 2, y: horizon + unit * (0.04 + CGFloat(i) * 0.055), width: bw, height: bh)
            bar.cornerRadius = bh / 2
            bar.backgroundColor = rgb(0xFF9A62, 0.95 - CGFloat(i) * 0.13)
            scene.addSublayer(bar)
            let at = At.stripes + Double(i) * 0.16
            build(bar, "transform.scale.x", [0.0001, 1], at: at, for: 1.2, curve: Self.arrive)
            build(bar, "opacity", [0, 1], at: at, for: 0.4, curve: Self.soft)
        }

        // Glass: the icon's reflection crosses the scene once; it's a pane, and it's about to turn clear.
        let sheen = gradient(CGRect(x: -w * 0.5, y: -h * 0.5, width: w * 0.42, height: h * 2),
                             [rgb(0xFFFFFF, 0), rgb(0xFFFFFF, 0.26), rgb(0xFFFFFF, 0.10), rgb(0xFFFFFF, 0)], [0, 0.45, 0.7, 1])
        sheen.startPoint = CGPoint(x: 0, y: 0.5)
        sheen.endPoint = CGPoint(x: 1, y: 0.5)
        sheen.setAffineTransform(CGAffineTransform(rotationAngle: 0.32))
        sheen.opacity = 0
        scene.addSublayer(sheen)
        build(sheen, "opacity", [0, 1, 1, 0], at: At.sheen, for: 2.4, times: [0, 0.2, 0.8, 1], curve: Self.soft)
        build(sheen, "position.x", [-w * 0.3, w * 1.3], at: At.sheen, for: 2.4, curve: Self.soft)
        return scene
    }

    // MARK: the welcome lines (the launch video's typefaces)

    private func addWords(to root: CALayer) {
        let big = min(words.width * 0.1, words.height * 0.16), small = big * 0.34
        let mono = IntroFont.mono
        func line(_ parts: [(String, NSFont, NSColor)], tracking: CGFloat) -> NSAttributedString {
            let out = NSMutableAttributedString()
            for (t, f, c) in parts {
                out.append(NSAttributedString(string: t, attributes: [.font: f, .foregroundColor: c, .kern: tracking * f.pointSize]))
            }
            return out
        }
        let accent = IntroFont.accent(small * 1.02)
        let ink = darkInk ? NSColor(srgbRed: 0.07, green: 0.06, blue: 0.06, alpha: 1) : .white
        let orange = darkInk ? NSColor(srgbRed: 0.78, green: 0.26, blue: 0.10, alpha: 1) : NSColor(srgbRed: 1, green: 0.60, blue: 0.36, alpha: 1)
        let lines: [(NSAttributedString, CGFloat, Double)] = [
            (line([("welcome to", mono(big), ink)], tracking: -0.04), big * 1.12, 0),
            (line([("cam browser.", mono(big), ink)], tracking: -0.04), big * 1.12, 0.55),
            (line([("cam means ", mono(small), ink), ("“glass”", accent, orange), (" in Turkish.", mono(small), ink)], tracking: -0.02),
             small * 1.5, 1.5),
        ]
        let gap = big * 0.34
        let total = lines.reduce(0) { $0 + $1.1 } + gap
        let width = lines.map { $0.0.size().width }.max() ?? 0
        var y = words.minY + (words.height - total) / 2
        let x = (words.minX + (words.width - width) / 2).rounded()
        for (i, (text, height, delay)) in lines.enumerated() {
            if i == 2 { y += gap }
            let t = CATextLayer()
            t.string = text
            t.contentsScale = scale
            t.frame = CGRect(x: x, y: y.rounded(), width: width + big, height: height + big * 0.2)
            // Readable on any wallpaper: white letters with a wide, soft shadow (or the other way round).
            t.shadowColor = darkInk ? .white : .black
            t.shadowOpacity = i == 2 ? 0.75 : 0.5
            t.shadowRadius = i == 2 ? 7 : 22
            t.shadowOffset = CGSize(width: 0, height: i == 2 ? 1 : 2)
            t.opacity = 0
            root.addSublayer(t)
            let begin = At.words + delay, stay = At.leave - begin, whole = stay + 0.9
            move(t, "opacity", [0, 1, 1, 0], at: begin, for: whole,
                 times: [0, NSNumber(value: 1.0 / whole), NSNumber(value: stay / whole), 1], curve: Self.soft)
            build(t, "transform.translation.y", [big * 0.16, 0], at: begin, for: 1.5, curve: Self.arrive)
            y += height
        }
    }
}
