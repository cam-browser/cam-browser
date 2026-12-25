import AppKit
import QuartzCore
import SwiftUI

// The feature tour after the welcome lines (also Help → Take the Tour): one feature at a time inside
// Cam's own glass window, in the intro's typefaces. Each card has a small looping drawing, the keys to
// press, and, when the feature has a button, an orange ring around the real one. Pressing the shown
// shortcut lights its keys and moves on. Core Animation only, like the intro.

// MARK: where the real controls are

enum TourAnchor: String { case page, address, tabs, ask, magnet, glass }

@MainActor enum TourAnchors {
    /// Window coordinates, y down.
    static var frames: [TourAnchor: CGRect] = [:]
    static var page: CGRect? { frames[.page] }
}

extension View {
    func tourAnchor(_ a: TourAnchor, when on: Bool = true) -> some View {
        background(GeometryReader { g in
            Color.clear
                .onAppear { if on { TourAnchors.frames[a] = g.frame(in: .global) } }
                .onChange(of: g.frame(in: .global)) { _, f in if on { TourAnchors.frames[a] = f } }
                .onChange(of: on) { if on { TourAnchors.frames[a] = g.frame(in: .global) } }
        })
    }
}

/// Light ink on dark glass, dark ink on light glass.
@MainActor private enum TourInk {
    static var dark = true
    static var base: NSColor { dark ? .white : NSColor(srgbRed: 0.07, green: 0.06, blue: 0.06, alpha: 1) }
    static var accent: NSColor {
        dark ? NSColor(srgbRed: 1, green: 0.60, blue: 0.36, alpha: 1) : NSColor(srgbRed: 0.78, green: 0.26, blue: 0.10, alpha: 1)
    }
    /// The desktop shows through the glass: a soft edge keeps letters readable over it.
    static func lift(_ l: CALayer) {
        l.shadowColor = (dark ? NSColor.black : NSColor.white).cgColor
        l.shadowOpacity = dark ? 0.55 : 0.7
        l.shadowRadius = 7
        l.shadowOffset = .zero
    }
}

// MARK: the cards

private struct TourCard {
    /// The words between asterisks are set in the accent face.
    let title: String
    let body: String
    var keys: [String] = []
    /// The same shortcut as an event: key and modifiers.
    var chord: (String, NSEvent.ModifierFlags)?
    var hint = ""
    var anchor: TourAnchor?
    /// Cards with more to read stay longer.
    var seconds = 7.0
    let art: (TourArt) -> Void

    @MainActor static var all: [TourCard] { [
        TourCard(title: "type *anything*.", body: "A search or an address, in the same field. Suggestions come as you type.",
                 keys: ["⌘", "L"], chord: ("l", .command), anchor: .address, art: { $0.search() }),
        TourCard(title: "ask the *page*.", body: "Spark, the AI helper, reads the page you're on and answers your question.",
                 keys: ["⌘", "J"], chord: ("j", .command), anchor: .ask, art: { $0.ask() }),
        TourCard(title: "it runs on *this Mac*.", body: "With Apple Intelligence on, Spark needs no other app, no account and no money, and the page never leaves your Mac. Long pages get shortened, and it can't search the web.",
                 hint: AppleProvider.hint, seconds: 12, art: { $0.onDevice() }),
        TourCard(title: "or connect *your own*.", body: "Choose a service, paste its API key, press Test. Keys stay in your Keychain. Ollama and LM Studio need their address and model name instead. Claude Code uses your login.",
                 keys: ["⌘", ","], chord: (",", .command), hint: "then AI → AI provider", seconds: 13, art: { $0.connect() }),
        TourCard(title: "collect with *Magnet*.", body: "Select text, an image or a link and press the keys, right-click it, or drag it onto the paperclip. Clips from every site wait in one place.",
                 keys: ["⇧", "⌘", "M"], chord: ("m", [.command, .shift]), anchor: .magnet, seconds: 11, art: { $0.magnet() }),
        TourCard(title: "let it dig *deeper*.", body: "Press More sources: Spark works out your topic, searches the web and adds 3 to 5 new sources, each with its key point. Apple Intelligence can't search the web.",
                 hint: AI.canSearchWeb ? L("ready with the AI you chose") : L("needs Claude, OpenAI or OpenRouter: Settings → AI"),
                 anchor: .magnet, seconds: 13, art: { $0.research() }),
        TourCard(title: "merge into *anything*.", body: "Merge makes one note from your clips, with sources: a summary, a comparison table, study notes. Or choose Custom and type what you want. Save it to Notes or as a file.",
                 hint: "your own templates: Settings → AI", anchor: .magnet, seconds: 16, art: { $0.merge() }),
        TourCard(title: "watch *together*.", body: "Watch Buddy comments on your video, about once a minute.",
                 keys: ["⇧", "⌘", "B"], chord: ("b", [.command, .shift]), art: { $0.watch() }),
        TourCard(title: "clear as you *like*.", body: "Choose how much of your desktop shows through the glass.",
                 hint: "the slider button", anchor: .glass, art: { $0.glass() }),
        TourCard(title: "pages of *glass*.", body: "Glass Mode turns a site's own background into glass, so your desktop shows through the page. Cam remembers it for each site.",
                 keys: ["⌥", "⌘", "G"], chord: ("g", [.command, .option]), anchor: .address, art: { $0.glassPage() }),
        TourCard(title: "tabs, *your* way.", body: "Down the side or across the top. Drag them into any order.",
                 keys: ["⌥", "⌘", "T"], chord: ("t", [.command, .option]), anchor: .tabs, art: { $0.tabs() }),
        TourCard(title: "a *space* for each.", body: "Work, home, a project: each space keeps its own tabs and pinned sites, its own glass colour and, if you like, its own logins.",
                 hint: "Spaces → New Space…", seconds: 10, art: { $0.spaces() }),
        TourCard(title: "one bar for *everything*.", body: "Type an address, a search, the name of an open tab, or a command like pin, split or dark. A site's name and Tab searches that site.",
                 keys: ["⌘", "T"], chord: ("t", .command), seconds: 10, art: { $0.command() }),
        TourCard(title: "two pages, *side by side*.", body: "Hold Option and click a link to open it beside the page. Hold Shift to peek at it, and let it go with Esc.",
                 keys: ["⌥", "click"], seconds: 9, art: { $0.split() }),
        TourCard(title: "leave no *trace*.", body: "A private tab keeps no history, and its cookies are gone when you quit.",
                 keys: ["⇧", "⌘", "N"], chord: ("n", [.command, .shift]), art: { $0.trace() }),
        TourCard(title: "trackers, *blocked*.", body: "Common ads and trackers don't load. Cookie banners get a no.",
                 hint: "already on", art: { $0.shield() }),
        TourCard(title: "touch to *sign in*.", body: "Passwords live in an encrypted vault on this Mac. Touch ID fills them in.",
                 hint: "Settings → Import brings your old ones", art: { $0.password() }),
        TourCard(title: "bring your *extensions*.", body: "Add them from Chrome, Brave, Edge or Safari. Many work, a few Chrome-only ones don't.",
                 keys: ["⌘", ","], chord: (",", .command), hint: "then Extensions", art: { $0.extensions() }),
        TourCard(title: "let an agent *drive*.", body: "Connect Claude or another AI agent and watch it use Cam. Off until you turn it on.",
                 keys: ["⌘", ","], chord: (",", .command), hint: "then Agents", art: { $0.agent() }),
    ] }
}

// MARK: playing it

@MainActor
final class Tour {
    static let shared = Tour()
    private var window: NSWindow?
    private weak var main: NSWindow?
    private var view: TourView?
    private var keyMonitor: Any?
    private var resizeObserver: NSObjectProtocol?
    private var next: Task<Void, Never>?
    private var index = 0
    private var paused = Motion.reduce          // Reduce Motion: no automatic page turns
    private var done: (() -> Void)?

    private var seconds: Double { TourCard.all[index].seconds }

    /// `page` = the page area in the window (y down).
    func play(over main: NSWindow, dark: Bool, page: @escaping () -> NSRect, done: @escaping () -> Void) {
        guard window == nil else { done(); return }
        self.main = main
        self.done = done
        TourInk.dark = dark
        AISettings.shared.refreshAppleStatus()
        index = 0
        paused = Motion.reduce
        let w = TourWindow(contentRect: main.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        let v = TourView(frame: NSRect(origin: .zero, size: main.frame.size), scale: main.backingScaleFactor)
        v.onClick = { [weak self] in self?.step(1) }
        w.contentView = v
        main.addChildWindow(w, ordered: .above)
        window = w
        view = v
        v.open(page: page())
        show()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            let mine = MainActor.assumeIsolated { self?.key(e) ?? false }
            return mine ? nil : e
        }
        resizeObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: main, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let main = self.main else { return }
                self.window?.setFrame(main.frame, display: true)
                self.view?.open(page: page())
                self.show()
            }
        }
    }

    private func key(_ e: NSEvent) -> Bool {
        guard e.window === main || e.window === window else { return false }
        let mods = e.modifierFlags.intersection([.command, .shift, .option, .control])
        if let c = TourCard.all[index].chord, mods == c.1, e.charactersIgnoringModifiers?.lowercased() == c.0 {
            view?.pressKeys()
            turn(after: 0.6)
            return true
        }
        // Quit, hide and minimise keep working; other shortcuts would act behind the tour.
        if mods.contains(.command) { return !["q", "h", "m"].contains(e.charactersIgnoringModifiers?.lowercased() ?? "") }
        switch e.keyCode {
        case 53: finish()
        case 123: step(-1)
        case 49:
            paused.toggle()
            view?.setPaused(paused, seconds: seconds)
            if paused { next?.cancel() } else { turn(after: seconds) }
        default: step(1)
        }
        return true
    }

    private func step(_ by: Int) {
        if index + by >= TourCard.all.count { finish(); return }
        index = max(0, index + by)
        show()
    }

    private func show() {
        view?.show(index, seconds: paused ? nil : seconds)
        if !paused { turn(after: seconds) } else { next?.cancel() }
    }

    private func turn(after s: Double) {
        next?.cancel()
        next = Task { [weak self] in
            try? await Task.sleep(for: .seconds(s))
            if !Task.isCancelled { self?.step(1) }
        }
    }

    private func finish() {
        guard let w = window, let finish = done else { return }
        done = nil
        next?.cancel()
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
        if let o = resizeObserver { NotificationCenter.default.removeObserver(o); resizeObserver = nil }
        w.ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = 0.5
            w.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                self.main?.removeChildWindow(w)
                w.orderOut(nil)
                self.window = nil
                self.view = nil
                finish()
            }
        })
    }
}

private final class TourWindow: NSWindow {
    override var canBecomeKey: Bool { false }
}

// MARK: drawing it

private final class TourView: NSView {
    var onClick: (() -> Void)?
    private let scale: CGFloat
    private let calm = Motion.reduce
    private let stage = CALayer()
    private let ring = CAShapeLayer()
    private var bars: [CALayer] = []
    private var card: CALayer?
    private var caps: [CALayer] = []
    private var fill: CALayer?
    private var page = CGRect.zero
    private var u: CGFloat = 1                   // one design point at this window size

    private static let arrive = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
    static var orange: NSColor { TourInk.accent }

    init(frame: NSRect, scale: CGFloat) {
        self.scale = scale
        super.init(frame: frame)
        layer = CALayer()
        wantsLayer = true
        stage.isGeometryFlipped = true
        layer?.addSublayer(stage)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onClick?() }

    /// The progress bars, the hint and the (still hidden) ring.
    func open(page: CGRect) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stage.sublayers?.forEach { $0.removeFromSuperlayer() }
        stage.frame = bounds
        self.page = page
        u = min(page.width / 900, page.height / 760)
        ring.fillColor = nil
        ring.strokeColor = Self.orange.cgColor
        ring.lineWidth = 2.5
        ring.shadowColor = Self.orange.cgColor
        ring.shadowOpacity = 0.9
        ring.shadowRadius = 9
        ring.shadowOffset = .zero
        ring.opacity = 0
        ring.path = nil
        stage.addSublayer(ring)

        // Progress: short bars, like the sun's reflections in the icon.
        let hint = text("→ next   ← back   space pause   esc skip", IntroFont.mono(11.5 * u), TourInk.base.withAlphaComponent(0.6))
        let w = hint.preferredFrameSize().width
        let y = page.maxY - 44 * u, x = left
        let pitch = min(26 * u, (width - w - 28 * u) / CGFloat(TourCard.all.count))     // the bars end before the hint
        bars = TourCard.all.indices.map { i in
            let b = CALayer()
            b.frame = CGRect(x: x + CGFloat(i) * pitch, y: y, width: pitch - 6 * u, height: 4 * u)
            b.cornerRadius = 2 * u
            b.masksToBounds = true
            b.backgroundColor = TourInk.base.withAlphaComponent(0.22).cgColor
            stage.addSublayer(b)
            return b
        }
        hint.frame = CGRect(x: left + width - w, y: y - 6 * u, width: w + 4, height: 18 * u)
        stage.addSublayer(hint)
        CATransaction.commit()
        card = nil
    }

    private var width: CGFloat { min(page.width * 0.8, 720 * u) }
    private var left: CGFloat { (page.midX - width / 2).rounded() }

    private func text(_ s: String, _ font: NSFont, _ color: NSColor) -> CATextLayer {
        let t = CATextLayer()
        t.string = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color])
        t.contentsScale = scale
        TourInk.lift(t)
        return t
    }

    private func fade(_ l: CALayer, from: Float, to: Float, for d: Double, delay: Double = 0) {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = from
        a.toValue = to
        a.duration = d
        a.beginTime = stage.convertTime(CACurrentMediaTime(), from: nil) + delay
        a.fillMode = .both
        a.isRemovedOnCompletion = false
        l.add(a, forKey: "fade")
    }

    private func rise(_ l: CALayer, delay: Double) {
        fade(l, from: 0, to: 1, for: 0.55, delay: delay)
        guard !calm else { return }
        let a = CABasicAnimation(keyPath: "transform.translation.y")
        a.fromValue = 22 * u
        a.toValue = 0
        a.duration = 0.8
        a.timingFunction = Self.arrive
        a.beginTime = stage.convertTime(CACurrentMediaTime(), from: nil) + delay
        a.fillMode = .backwards
        l.add(a, forKey: "rise")
    }

    func show(_ index: Int, seconds: Double?) {
        let c = TourCard.all[index]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let old = card {
            fade(old, from: 1, to: 0, for: 0.25)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { old.removeFromSuperlayer() }
        }
        let group = CALayer()
        group.frame = bounds
        stage.addSublayer(group)
        card = group

        let artSize = CGSize(width: 460 * u, height: 230 * u)
        var y = page.minY + (page.height - 60 * u - 462 * u) / 2
        let art = CALayer()
        art.frame = CGRect(origin: CGPoint(x: left, y: y), size: artSize)
        group.addSublayer(art)
        c.art(TourArt(root: art, u: u, scale: scale, calm: calm, start: stage.convertTime(CACurrentMediaTime(), from: nil) + 0.6))
        rise(art, delay: 0.28)
        y += artSize.height + 34 * u

        // Title, with one word in the accent face.
        let line = NSMutableAttributedString()
        for (i, part) in c.title.components(separatedBy: "*").enumerated() where !part.isEmpty {
            let accent = i % 2 == 1
            line.append(NSAttributedString(string: part, attributes: [
                .font: accent ? IntroFont.accent(50 * u) : IntroFont.mono(50 * u),
                .foregroundColor: accent ? Self.orange : TourInk.base, .kern: -2 * u]))
        }
        let title = CATextLayer()
        title.string = line
        title.contentsScale = scale
        TourInk.lift(title)
        title.frame = CGRect(x: left - 2 * u, y: y, width: page.maxX - left, height: 74 * u)
        group.addSublayer(title)
        rise(title, delay: 0.36)
        y += 76 * u

        let para = NSMutableParagraphStyle()
        para.lineHeightMultiple = 1.18
        let body = CATextLayer()
        body.string = NSAttributedString(string: c.body, attributes: [.font: IntroFont.mono(16 * u), .paragraphStyle: para,
                                                                      .foregroundColor: TourInk.base.withAlphaComponent(0.86)])
        body.isWrapped = true
        body.contentsScale = scale
        TourInk.lift(body)
        let room = (body.string as? NSAttributedString)?.boundingRect(with: CGSize(width: 620 * u, height: 200 * u),
                                                                     options: [.usesLineFragmentOrigin, .usesFontLeading]).height ?? 46 * u
        body.frame = CGRect(x: left, y: y, width: 620 * u, height: room + 6 * u)
        group.addSublayer(body)
        rise(body, delay: 0.46)
        y += room + 24 * u

        // Keys, then where to find it.
        let row = CALayer()
        row.frame = CGRect(x: left, y: y, width: width, height: 44 * u)
        group.addSublayer(row)
        var x: CGFloat = 0
        caps = c.keys.map { k in
            let cap = CALayer()
            cap.frame = CGRect(x: x, y: 0, width: 44 * u, height: 42 * u)
            cap.cornerRadius = 10 * u
            cap.backgroundColor = TourInk.base.withAlphaComponent(0.12).cgColor
            cap.borderWidth = 1
            cap.borderColor = TourInk.base.withAlphaComponent(0.34).cgColor
            let t = text(k, .systemFont(ofSize: 19 * u, weight: .medium), TourInk.base)
            t.alignmentMode = .center
            t.frame = CGRect(x: 0, y: 9 * u, width: 44 * u, height: 26 * u)
            cap.addSublayer(t)
            row.addSublayer(cap)
            x += 52 * u
            return cap
        }
        if !c.hint.isEmpty {
            let h = text(c.hint, IntroFont.mono(14 * u), Self.orange)
            h.frame = CGRect(x: x + (caps.isEmpty ? 0 : 8 * u), y: 12 * u, width: width, height: 22 * u)
            row.addSublayer(h)
        }
        rise(row, delay: 0.58)
        if !calm { for (i, cap) in caps.enumerated() { press(cap, at: 1.6 + Double(i) * 0.09, repeats: true) } }

        moveRing(to: c.anchor.flatMap { TourAnchors.frames[$0] })
        progress(index, seconds: seconds)
        CATransaction.commit()

        let spoken = c.title.replacingOccurrences(of: "*", with: "") + " " + c.body + " " + c.keys.joined(separator: " ") + " " + c.hint
        setAccessibilityLabel(spoken)
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: spoken, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    private func press(_ cap: CALayer, at: Double, repeats: Bool) {
        let s = CAKeyframeAnimation(keyPath: "transform.scale")
        s.values = [1, 0.88, 1, 1]
        s.keyTimes = [0, 0.05, 0.14, 1]
        let c = CAKeyframeAnimation(keyPath: "backgroundColor")
        let rest = TourInk.base.withAlphaComponent(0.12).cgColor
        c.values = [rest, Self.orange.cgColor, rest, rest]
        c.keyTimes = [0, 0.05, 0.26, 1]
        let g = CAAnimationGroup()
        g.animations = [s, c]
        g.duration = 3
        g.repeatCount = repeats ? .infinity : 1
        g.beginTime = stage.convertTime(CACurrentMediaTime(), from: nil) + at
        cap.add(g, forKey: "press")
    }

    /// The user pressed the real shortcut.
    func pressKeys() { caps.forEach { press($0, at: 0, repeats: false) } }

    private func moveRing(to target: CGRect?) {
        guard let t = target, t.width > 4, bounds.contains(CGPoint(x: t.midX, y: t.midY)) else {
            ring.removeAnimation(forKey: "pulse")
            fade(ring, from: ring.opacity, to: 0, for: 0.3)
            ring.opacity = 0
            ring.path = nil
            return
        }
        func shape(_ inset: CGFloat) -> CGPath {
            let r = t.insetBy(dx: -inset, dy: -inset)
            return CGPath(roundedRect: r, cornerWidth: min(r.width, r.height) / 2, cornerHeight: min(r.width, r.height) / 2, transform: nil)
        }
        let end = shape(5)
        if !calm {
            let a = CABasicAnimation(keyPath: "path")
            a.fromValue = ring.path ?? shape(40)       // glides from the last control, or closes in on the first
            a.toValue = end
            a.duration = 0.9
            a.timingFunction = Self.arrive
            ring.add(a, forKey: "path")
        }
        if ring.opacity == 0 { fade(ring, from: 0, to: 1, for: 0.4) }
        ring.opacity = 1
        ring.path = end
    }

    private func progress(_ index: Int, seconds: Double?) {
        fill?.removeFromSuperlayer()
        for (i, b) in bars.enumerated() {
            b.backgroundColor = (i < index ? Self.orange.withAlphaComponent(0.75) : TourInk.base.withAlphaComponent(0.22)).cgColor
        }
        guard bars.indices.contains(index) else { return }
        let f = CALayer()
        f.backgroundColor = Self.orange.cgColor
        f.anchorPoint = CGPoint(x: 0, y: 0.5)
        f.frame = bars[index].bounds
        bars[index].addSublayer(f)
        fill = f
        if let seconds {
            let a = CABasicAnimation(keyPath: "transform.scale.x")
            a.fromValue = 0.0001
            a.toValue = 1
            a.duration = seconds
            f.add(a, forKey: "fill")
        }
    }

    func setPaused(_ on: Bool, seconds: Double) {
        fill?.removeAllAnimations()
        if !on, let i = bars.firstIndex(where: { $0 === fill?.superlayer }) { progress(i, seconds: seconds) }
    }
}

// MARK: the small drawings

/// Draws one feature in a 460 × 230 box; everything loops every five seconds.
@MainActor
private struct TourArt {
    let root: CALayer
    let u: CGFloat
    let scale: CGFloat
    let calm: Bool
    let start: CFTimeInterval

    private var orange: NSColor { TourView.orange }
    private func white(_ a: CGFloat) -> NSColor { TourInk.base.withAlphaComponent(a) }

    private func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x * u, y: y * u, width: w * u, height: h * u) }

    @discardableResult
    private func box(_ f: CGRect, _ color: NSColor, radius: CGFloat, border: NSColor? = nil, in parent: CALayer? = nil) -> CALayer {
        let l = CALayer()
        l.frame = f
        l.backgroundColor = color.cgColor
        l.cornerRadius = min(radius * u, min(f.width, f.height) / 2)
        if let border { l.borderColor = border.cgColor; l.borderWidth = 1 }
        (parent ?? root).addSublayer(l)
        return l
    }

    @discardableResult
    private func word(_ s: String, _ size: CGFloat, _ color: NSColor, at f: CGRect, in parent: CALayer? = nil) -> CATextLayer {
        let t = CATextLayer()
        t.string = NSAttributedString(string: s, attributes: [.font: IntroFont.mono(size * u), .foregroundColor: color])
        t.contentsScale = scale
        t.frame = f
        (parent ?? root).addSublayer(t)
        return t
    }

    @discardableResult
    private func symbol(_ name: String, _ size: CGFloat, _ color: NSColor, center: CGPoint, in parent: CALayer? = nil) -> CALayer {
        let l = CALayer()
        let conf = NSImage.SymbolConfiguration(pointSize: size * u, weight: .medium)
        if let shape = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(conf) {
            // Tinted as one shape: a palette colour would also fill the symbol's inner layers.
            let img = NSImage(size: shape.size, flipped: false) { r in
                shape.draw(in: r)
                color.set()
                r.fill(using: .sourceIn)
                return true
            }
            l.bounds = CGRect(origin: .zero, size: img.size)
            l.contents = img.layerContents(forContentsScale: scale)
            l.contentsScale = scale
        }
        l.position = CGPoint(x: center.x * u, y: center.y * u)
        (parent ?? root).addSublayer(l)
        return l
    }

    /// One looping property. `times` are seconds within the loop (five seconds unless `cycle` says otherwise).
    private func loop(_ l: CALayer, _ key: String, _ values: [Any], _ times: [Double], discrete: Bool = false, cycle: Double = 5) {
        guard !calm else { return }
        let a = CAKeyframeAnimation(keyPath: key)
        a.values = values
        a.keyTimes = times.map { NSNumber(value: $0 / cycle) }
        if let last = times.last, last < cycle {        // key times must reach 1: hold the last value
            a.values = values + [values[values.count - 1]]
            a.keyTimes = (times + [cycle]).map { NSNumber(value: $0 / cycle) }
        }
        if discrete { a.calculationMode = .discrete }
        else { a.timingFunctions = Array(repeating: CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1), count: (a.values?.count ?? 1) - 1) }
        a.duration = cycle
        a.repeatCount = .infinity
        a.beginTime = start
        a.fillMode = .backwards
        l.add(a, forKey: key)
    }

    /// Appears at `t` and stays until the loop ends.
    private func appear(_ l: CALayer, at t: Double, from dy: CGFloat = 10) {
        loop(l, "opacity", [0, 0, 1, 1, 0], [0, t, t + 0.35, 4.7, 5])
        loop(l, "transform.translation.y", [dy * u, dy * u, 0, 0], [0, t, t + 0.45, 5])
    }

    /// A line of text being written: grows from its left end.
    private func write(_ l: CALayer, at t: Double, for d: Double = 0.5) {
        let x = l.frame.minX
        l.anchorPoint = CGPoint(x: 0, y: 0.5)
        l.position.x = x
        loop(l, "transform.scale.x", [0.0001, 0.0001, 1, 1], [0, t, t + d, 5])
    }

    /// The icon's scene, small.
    private func sunrise(_ f: CGRect, radius: CGFloat, in parent: CALayer? = nil) -> CALayer {
        let s = box(f, .black, radius: radius, in: parent)
        s.masksToBounds = true
        func c(_ h: UInt32) -> CGColor { NSColor(Color(hex: h)).cgColor }
        let sky = CAGradientLayer()
        sky.frame = CGRect(x: 0, y: 0, width: f.width, height: f.height * 0.57)
        sky.colors = [c(0xFF8F66), c(0xFFD3A0)]
        s.addSublayer(sky)
        let rad = f.height * 0.2
        let sun = CALayer()
        sun.frame = CGRect(x: f.width / 2 - rad, y: f.height * 0.57 - rad, width: rad * 2, height: rad * 2)
        sun.cornerRadius = rad
        sun.backgroundColor = c(0xFF6A33)
        s.addSublayer(sun)
        let sea = CAGradientLayer()
        sea.frame = CGRect(x: 0, y: f.height * 0.57, width: f.width, height: f.height * 0.43)
        sea.colors = [c(0x2F74A8), c(0x163C61)]
        s.addSublayer(sea)
        return s
    }

    func search() {
        box(r(0, 14, 460, 48), white(0.13), radius: 24, border: white(0.22))
        symbol("magnifyingglass", 16, white(0.7), center: CGPoint(x: 26, y: 38))
        let typed = "weather lon", size: CGFloat = 17
        let step = (typed as NSString).size(withAttributes: [.font: IntroFont.mono(size * u)]).width / CGFloat(typed.count)
        let t = word(typed, size, white(1), at: CGRect(x: 48 * u, y: 27 * u, width: step * CGFloat(typed.count) + 2, height: 24 * u))
        let mask = CALayer()
        mask.backgroundColor = .white
        mask.anchorPoint = CGPoint(x: 0, y: 0)
        mask.frame = t.bounds
        t.mask = mask
        let caret = box(CGRect(x: 48 * u + step * CGFloat(typed.count) + 1, y: 28 * u, width: 2 * u, height: 20 * u), orange, radius: 1)
        let n = typed.count
        let times = (0...n).map { 0.2 + Double($0) * 0.1 }
        loop(mask, "bounds.size.width", [0] + (0...n).map { CGFloat($0) * step + 0.5 }, [0] + times + [5], discrete: true)
        loop(caret, "transform.translation.x", [-CGFloat(n) * step] + (0...n).map { CGFloat($0 - n) * step }, [0] + times + [5], discrete: true)
        for (i, s) in ["weather london", "weather london 14 days", "weather long beach"].enumerated() {
            let row = box(r(0, 78 + CGFloat(i) * 44, 460, 38), white(i == 0 ? 0.16 : 0.06), radius: 12)
            symbol("magnifyingglass", 13, white(0.5), center: CGPoint(x: 26, y: 19), in: row)
            word(s, 15, white(0.92), at: r(48, 9, 390, 24), in: row)
            appear(row, at: 1.5 + Double(i) * 0.13)
        }
    }

    func ask() {
        let page = box(r(0, 0, 210, 230), white(0.10), radius: 14, border: white(0.2))
        page.masksToBounds = true
        for (i, w) in [120, 170, 160, 174, 130, 168, 150, 90].enumerated() {
            box(r(18, 24 + CGFloat(i) * 24, CGFloat(w), i == 0 ? 11 : 7), white(i == 0 ? 0.6 : 0.3), radius: 4, in: page)
        }
        let scan = box(r(0, 0, 210, 44), orange.withAlphaComponent(0.28), radius: 0, in: page)
        scan.opacity = 0
        loop(scan, "opacity", [0, 1, 1, 0, 0], [0, 0.3, 1.5, 1.8, 5])
        loop(scan, "transform.translation.y", [0, 186 * u, 186 * u], [0.0, 1.7, 5])
        let q = box(r(240, 14, 220, 44), white(0.16), radius: 18)
        word("is it worth it?", 14.5, white(1), at: r(18, 11, 190, 22), in: q)
        appear(q, at: 0.1)
        let a = box(r(240, 74, 220, 126), orange.withAlphaComponent(0.20), radius: 18, border: orange.withAlphaComponent(0.5))
        symbol("sparkles", 17, orange, center: CGPoint(x: 26, y: 26), in: a)
        appear(a, at: 1.8)
        for (i, w) in [130, 172, 160, 96].enumerated() {
            let l = box(r(i == 0 ? 46 : 20, 22 + CGFloat(i) * 24, CGFloat(w), 8), white(0.75), radius: 4, in: a)
            write(l, at: 2.1 + Double(i) * 0.28)
        }
    }

    func onDevice() {
        symbol("laptopcomputer", 150, white(0.75), center: CGPoint(x: 118, y: 112))
        let spark = symbol("sparkles", 44, orange, center: CGPoint(x: 118, y: 98))
        loop(spark, "transform.scale", [0.9, 1.08, 0.9, 1.08, 0.9], [0, 1.25, 2.5, 3.75, 5])
        for (i, s) in ["no other app", "no account", "nothing sent"].enumerated() {
            let pill = box(r(258, 24 + CGFloat(i) * 62, 202, 48), white(0.13), radius: 24, border: white(0.24))
            symbol("checkmark", 15, orange, center: CGPoint(x: 28, y: 24), in: pill)
            word(s, 15, white(1), at: r(50, 13, 145, 24), in: pill)
            appear(pill, at: 0.4 + Double(i) * 0.5)
        }
    }

    func connect() {
        let rows = [("Claude", "key"), ("OpenAI, OpenRouter", "key"), ("Ollama, LM Studio", "no key"), ("Claude Code", "login")]
        for (i, row) in rows.enumerated() {
            let b = box(r(0, CGFloat(i) * 56, 280, 46), white(0.10), radius: 13, border: white(0.2))
            word(row.0, 14, white(1), at: r(16, 13, 190, 22), in: b)
            word(row.1, 12.5, orange, at: r(218, 14, 60, 20), in: b)
        }
        let pick = box(r(0, 0, 280, 46), .clear, radius: 13)
        pick.borderColor = orange.cgColor
        pick.borderWidth = 2.5 * u
        loop(pick, "transform.translation.y", [168 * u, 112 * u, 56 * u, 0, 0], [0, 0.45, 0.9, 1.35, 5])
        // Then the key goes in, Test is pressed, and it's connected.
        let panel = box(r(306, 0, 154, 214), white(0.08), radius: 16, border: white(0.22))
        word("API key", 13, white(0.75), at: r(16, 18, 120, 20), in: panel)
        let field = box(r(14, 46, 126, 36), white(0.13), radius: 10, border: white(0.24), in: panel)
        for i in 0..<8 {
            let d = box(r(13 + CGFloat(i) * 13, 14, 8, 8), white(1), radius: 4, in: field)
            let t = 1.7 + Double(i) * 0.06
            loop(d, "opacity", [0, 0, 1, 1, 0], [0, t, t + 0.06, 4.7, 5])
        }
        let test = box(r(14, 96, 126, 36), orange, radius: 10, in: panel)
        word("Test", 14, TourInk.dark ? NSColor(srgbRed: 0.1, green: 0.08, blue: 0.1, alpha: 1) : .white, at: r(45, 8, 60, 22), in: test)
        loop(test, "opacity", [0.35, 0.35, 1, 1, 0.35], [0, 2.3, 2.5, 4.7, 5])
        loop(test, "transform.scale", [1, 1, 0.92, 1, 1], [0, 2.6, 2.75, 2.95, 5])
        let ok = symbol("checkmark.circle.fill", 30, orange, center: CGPoint(x: 77, y: 172), in: panel)
        loop(ok, "opacity", [0, 0, 1, 1, 0], [0, 3.0, 3.2, 4.7, 5])
        loop(ok, "transform.scale", [0.5, 0.5, 1.12, 1, 1], [0, 3.0, 3.25, 3.45, 5])
    }

    /// A clip card: 0 = text, 1 = picture, 2 = link.
    private func clip(_ kind: Int, _ f: CGRect, in parent: CALayer? = nil) -> CALayer {
        let c = box(f, white(0.16), radius: 12, border: white(0.28), in: parent)
        switch kind {
        case 0: for (j, w) in [84, 92, 60].enumerated() { box(r(14, 16 + CGFloat(j) * 16, CGFloat(w), 7), white(0.6), radius: 3, in: c) }
        case 1: _ = sunrise(r(8, 8, 104, 54), radius: 7, in: c)
        default:
            symbol("link", 17, orange, center: CGPoint(x: 26, y: 35), in: c)
            box(r(46, 31, 58, 8), white(0.6), radius: 4, in: c)
        }
        return c
    }

    /// Clips fly from the page into the Magnet panel and stay there.
    func magnet() {
        let panel = box(r(310, 0, 150, 224), white(0.09), radius: 16, border: orange.withAlphaComponent(0.6))
        symbol("paperclip", 14, orange, center: CGPoint(x: 22, y: 20), in: panel)
        word("Magnet", 13, white(0.9), at: r(36, 11, 90, 20), in: panel)
        let spots: [(CGFloat, CGFloat, CGFloat)] = [(0, 6, -0.05), (124, 72, 0.04), (20, 148, -0.02)]
        for (i, s) in spots.enumerated() {
            let c = clip(i, r(s.0, s.1, 120, 70))
            let t = 0.7 + Double(i) * 0.75
            let end = CGPoint(x: (385 - s.0 - 60) * u, y: (66 + CGFloat(i) * 60 - s.1 - 35) * u)
            if calm { c.setAffineTransform(CGAffineTransform(translationX: end.x, y: end.y).scaledBy(x: 0.76, y: 0.76)); continue }
            c.setAffineTransform(CGAffineTransform(rotationAngle: s.2))
            loop(c, "transform.translation.x", [0, 0, end.x, end.x], [0, t, t + 0.7, 5])
            loop(c, "transform.translation.y", [0, 0, end.y, end.y], [0, t, t + 0.7, 5])
            loop(c, "transform.scale", [1, 1, 0.76, 0.76], [0, t, t + 0.7, 5])
            loop(c, "transform.rotation.z", [s.2, s.2, 0, 0], [0, t, t + 0.7, 5])
            loop(c, "opacity", [0, 1, 1, 0], [0, 0.3, 4.7, 5])
        }
    }

    /// "More sources": two clips of yours, then what Spark found on the web.
    func research() {
        for i in 0..<2 { _ = clip(i == 0 ? 0 : 2, r(0, CGFloat(i) * 80, 120, 70)) }
        let b = box(r(0, 172, 162, 40), white(0.16), radius: 20, border: white(0.3))
        symbol("magnifyingglass", 13, orange, center: CGPoint(x: 22, y: 20), in: b)
        word("More sources", 13, white(1), at: r(38, 11, 120, 20), in: b)
        loop(b, "transform.scale", [1, 1, 0.92, 1, 1], [0, 0.4, 0.55, 0.75, 5])
        loop(b, "backgroundColor", [white(0.16).cgColor, white(0.16).cgColor, orange.withAlphaComponent(0.7).cgColor, white(0.16).cgColor, white(0.16).cgColor], [0, 0.4, 0.55, 1.0, 5])
        let globe = symbol("globe", 40, white(0.55), center: CGPoint(x: 178, y: 76))
        let lens = symbol("magnifyingglass", 34, orange, center: CGPoint(x: 188, y: 86))
        loop(globe, "opacity", [0.3, 0.3, 1, 1, 0.3], [0, 0.7, 1.0, 2.6, 5])
        loop(lens, "transform.translation.x", [0, 0, -16 * u, 10 * u, 0, 0], [0, 0.8, 1.2, 1.7, 2.2, 5])
        loop(lens, "transform.translation.y", [0, 0, -12 * u, -16 * u, 0, 0], [0, 0.8, 1.2, 1.7, 2.2, 5])
        for i in 0..<3 {
            let c = box(r(226, CGFloat(i) * 76, 234, 66), orange.withAlphaComponent(0.16), radius: 13, border: orange.withAlphaComponent(0.5))
            symbol("sparkles", 11, orange, center: CGPoint(x: 20, y: 16), in: c)
            word("Spark found", 11, orange, at: r(31, 8, 120, 17), in: c)
            box(r(14, 30, [150, 128, 164][i], 8), white(0.85), radius: 4, in: c)
            box(r(14, 46, [196, 180, 150][i], 6), white(0.45), radius: 3, in: c)
            appear(c, at: 2.0 + Double(i) * 0.4)
        }
    }

    /// The Merge menu on the left, the note it makes on the right; ends with a custom request.
    func merge() {
        let cycle = 8.0
        let menu = box(r(0, 0, 196, 226), white(0.10), radius: 14, border: white(0.24))
        let pick = box(r(6, 8, 184, 38), orange.withAlphaComponent(0.75), radius: 10, in: menu)
        let names = ["Summary", "Comparison table", "Study notes", "Short video script", "Custom…"]
        for (i, n) in names.enumerated() { word(n, 13, white(1), at: r(18, 18 + CGFloat(i) * 43, 174, 20), in: menu) }
        let y = { (i: Int) in CGFloat(i) * 43 * u }
        loop(pick, "transform.translation.y", [y(0), y(0), y(1), y(1), y(2), y(2), y(4), y(4), y(0)], [0, 1.4, 1.7, 3.0, 3.3, 4.6, 4.9, 7.6, 7.9], cycle: cycle)

        let note = r(214, 0, 246, 226)
        func page(_ from: Double, _ to: Double, _ draw: (CALayer) -> Void) {
            let p = box(note, white(0.12), radius: 14, border: white(0.26))
            draw(p)
            p.opacity = from == 0 ? 1 : 0          // what Reduce Motion shows
            if from == 0 { loop(p, "opacity", [1, 1, 0, 0, 1], [0, to, to + 0.25, 7.8, 8], cycle: cycle) }
            else { loop(p, "opacity", [0, 0, 1, 1, 0, 0], [0, from, from + 0.25, to, min(8, to + 0.25), 8], cycle: cycle) }
        }
        func source(_ p: CALayer) {
            symbol("link", 11, orange, center: CGPoint(x: 24, y: 204), in: p)
            box(r(36, 201, 78, 6), orange.withAlphaComponent(0.8), radius: 3, in: p)
        }
        page(0, 1.5, { p in
            box(r(18, 20, 120, 12), white(0.9), radius: 5, in: p)
            for (i, w) in [206, 196, 210, 170, 200, 110].enumerated() { box(r(18, 50 + CGFloat(i) * 22, CGFloat(w), 7), white(0.5), radius: 4, in: p) }
            source(p)
        })
        page(1.6, 3.1, { p in
            box(r(18, 20, 150, 12), white(0.9), radius: 5, in: p)
            for row in 0..<4 { for col in 0..<3 {
                let c = box(r(18 + CGFloat(col) * 71, 48 + CGFloat(row) * 34, 68, 31), white(row == 0 ? 0.22 : 0.08), radius: 4, in: p)
                box(r(10, 12, [44, 34, 40][(row + col) % 3], 7), row > 0 && col == 2 ? orange : white(0.6), radius: 3, in: c)
            } }
            source(p)
        })
        page(3.2, 4.7, { p in
            box(r(18, 20, 100, 12), white(0.9), radius: 5, in: p)
            for (i, w) in [170, 184, 150, 176].enumerated() {
                box(r(18, 52 + CGFloat(i) * 26, 8, 8), orange, radius: 4, in: p)
                box(r(36, 52 + CGFloat(i) * 26, CGFloat(w), 8), white(i == 1 ? 0.85 : 0.5), radius: 4, in: p)
            }
            word("3 review questions", 12.5, white(0.8), at: r(18, 162, 200, 20), in: p)
            source(p)
        })
        page(4.8, 7.6, { p in
            let field = box(r(14, 16, 218, 40), white(0.14), radius: 12, border: orange.withAlphaComponent(0.7), in: p)
            let ask = "a 3-day Rome plan"
            let t = word(ask, 13, white(1), at: r(14, 11, 200, 20), in: field)
            let step = (ask as NSString).size(withAttributes: [.font: IntroFont.mono(13 * u)]).width / CGFloat(ask.count)
            let mask = CALayer()
            mask.backgroundColor = .white
            mask.anchorPoint = .zero
            mask.frame = t.bounds
            t.mask = mask
            let times = (0...ask.count).map { 5.0 + Double($0) * 0.05 }
            loop(mask, "bounds.size.width", [0] + (0...ask.count).map { CGFloat($0) * step + 0.5 }, [0] + times + [8], discrete: true, cycle: cycle)
            for (i, w) in [60, 180, 150, 60, 190, 140].enumerated() {
                let head = i % 3 == 0
                let l = box(r(18, 76 + CGFloat(i) * 20, CGFloat(w), head ? 10 : 7), head ? orange : white(0.55), radius: 4, in: p)
                let at = 6.0 + Double(i) * 0.14
                loop(l, "opacity", [0, 0, 1, 1], [0, at, at + 0.25, 8], cycle: cycle)
            }
            source(p)
        })
    }

    func watch() {
        let v = sunrise(r(0, 0, 370, 208), radius: 14)
        box(r(16, 188, 338, 5), NSColor.white.withAlphaComponent(0.4), radius: 3, in: v)
        let bar = box(r(16, 188, 338, 5), orange, radius: 3, in: v)
        write(bar, at: 0, for: 4.9)
        let b = box(r(212, 128, 248, 84), NSColor(srgbRed: 0.08, green: 0.11, blue: 0.19, alpha: 0.94), radius: 20, border: orange.withAlphaComponent(0.6))
        symbol("sparkles", 18, orange, center: CGPoint(x: 28, y: 42), in: b)
        word("that sun has", 14.5, .white, at: r(52, 20, 190, 22), in: b)
        word("perfect timing.", 14.5, .white, at: r(52, 42, 190, 22), in: b)
        loop(b, "opacity", [0, 0, 1, 1, 0], [0, 1.3, 1.6, 4.6, 5])
        loop(b, "transform.scale", [0.7, 0.7, 1.04, 1, 1], [0, 1.3, 1.65, 1.9, 5])
    }

    func glass() {
        _ = sunrise(r(0, 0, 460, 180), radius: 16)
        let pane = box(r(92, 24, 276, 132), NSColor(srgbRed: 0.10, green: 0.12, blue: 0.17, alpha: 0.12), radius: 16, border: white(0.75))
        for (i, c) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() {
            box(r(14 + CGFloat(i) * 16, 14, 9, 9), NSColor(Color(hex: UInt32(c))), radius: 5, in: pane)
        }
        let solid = NSColor(srgbRed: 0.10, green: 0.12, blue: 0.17, alpha: 1).cgColor, clear = pane.backgroundColor!
        loop(pane, "backgroundColor", [solid, solid, clear, clear, solid], [0, 0.6, 2.4, 3.8, 5])
        box(r(92, 203, 276, 6), white(0.25), radius: 3)
        let knob = box(r(92, 196, 20, 20), orange, radius: 10)
        loop(knob, "transform.translation.x", [256 * u, 256 * u, 0, 0, 256 * u], [0, 0.6, 2.4, 3.8, 5])
    }

    /// A page whose own background and card go from solid to glass and back, over the sunrise.
    func glassPage() {
        _ = sunrise(r(0, 0, 460, 224), radius: 16)
        let paper = NSColor(srgbRed: 0.97, green: 0.97, blue: 0.96, alpha: 1)
        let page = box(r(70, 22, 320, 180), paper, radius: 14, border: white(0.75))
        let card = box(r(18, 92, 284, 70), NSColor(srgbRed: 0.90, green: 0.91, blue: 0.93, alpha: 1), radius: 10, in: page)
        let ink = NSColor(srgbRed: 0.10, green: 0.12, blue: 0.17, alpha: 0.85)
        for (i, w) in [150, 250, 210].enumerated() { box(r(18, 20 + CGFloat(i) * 22, CGFloat(w), i == 0 ? 12 : 8), ink, radius: 4, in: page) }
        for (i, w) in [120, 200].enumerated() { box(r(14, 16 + CGFloat(i) * 20, CGFloat(w), 8), ink, radius: 4, in: card) }
        let t: [Double] = [0, 0.8, 2.2, 3.8, 5]
        loop(page, "backgroundColor", [paper.cgColor, paper.cgColor, paper.withAlphaComponent(0.08).cgColor, paper.withAlphaComponent(0.08).cgColor, paper.cgColor], t)
        let c = card.backgroundColor!, glass = NSColor.white.withAlphaComponent(0.28).cgColor
        loop(card, "backgroundColor", [c, c, glass, glass, c], t)
    }

    func tabs() {
        let w = box(r(0, 0, 370, 224), white(0.08), radius: 16, border: white(0.3))
        let side = r(108, 14, 248, 196), top = r(14, 50, 342, 160)
        let page = box(side, white(0.16), radius: 10, in: w)
        func move(_ l: CALayer, _ a: CGRect, _ b: CGRect, _ d: Double) {
            func p(_ x: CGRect) -> NSValue { NSValue(point: NSPoint(x: x.midX, y: x.midY)) }
            func s(_ x: CGRect) -> NSValue { NSValue(rect: NSRect(origin: .zero, size: x.size)) }
            loop(l, "position", [p(a), p(a), p(b), p(b), p(a)], [0, 1.0 + d, 1.8 + d, 3.5 + d, 4.3 + d])
            loop(l, "bounds", [s(a), s(a), s(b), s(b), s(a)], [0, 1.0 + d, 1.8 + d, 3.5 + d, 4.3 + d])
        }
        move(page, side, top, 0)
        for i in 0..<4 {
            let a = r(14, 14 + CGFloat(i) * 30, 82, 22), b = r(14 + CGFloat(i) * 86, 16, 80, 22)
            let t = box(a, i == 1 ? orange : white(0.3), radius: 8, in: w)
            move(t, a, b, Double(i) * 0.06)
        }
    }

    /// Moves and resizes a layer from `a` to `b` and back, once per loop.
    private func slide(_ l: CALayer, _ a: CGRect, _ b: CGRect, out: Double = 1.0, back: Double = 3.6) {
        func p(_ x: CGRect) -> NSValue { NSValue(point: NSPoint(x: x.midX, y: x.midY)) }
        func s(_ x: CGRect) -> NSValue { NSValue(rect: NSRect(origin: .zero, size: x.size)) }
        loop(l, "position", [p(a), p(a), p(b), p(b), p(a)], [0, out, out + 0.7, back, back + 0.7])
        loop(l, "bounds", [s(a), s(a), s(b), s(b), s(a)], [0, out, out + 0.7, back, back + 0.7])
    }

    /// A window whose glass changes colour as the space changes.
    func spaces() {
        let w = box(r(0, 0, 370, 224), white(0.08), radius: 16, border: white(0.3))
        w.masksToBounds = true
        let colors: [NSColor] = [orange, NSColor(srgbRed: 0.35, green: 0.66, blue: 0.90, alpha: 1),
                                 NSColor(srgbRed: 0.48, green: 0.78, blue: 0.64, alpha: 1)]
        let wash = box(r(0, 0, 370, 224), colors[0].withAlphaComponent(0.3), radius: 16, in: w)
        func c(_ i: Int) -> CGColor { colors[i].withAlphaComponent(0.3).cgColor }
        loop(wash, "backgroundColor", [c(0), c(0), c(1), c(1), c(2), c(2), c(0)], [0, 1.1, 1.6, 2.7, 3.2, 4.3, 4.8])
        box(r(108, 14, 248, 196), white(0.16), radius: 10, in: w)
        // Each space has its own rows: they swap as the space does.
        for space in 0..<3 {
            let rows = CALayer()
            rows.frame = r(14, 14, 82, 150)
            w.addSublayer(rows)
            for i in 0..<(4 - space) {
                box(r(0, CGFloat(i) * 30, 82 - CGFloat((i + space) % 2) * 18, 22), white(i == 0 ? 0.5 : 0.28), radius: 8, in: rows)
            }
            let on = 1.6 * Double(space)
            rows.opacity = space == 0 ? 1 : 0
            loop(rows, "opacity", space == 0 ? [1, 1, 0, 0, 1] : [0, 0, 1, 1, 0, 0],
                 space == 0 ? [0, 1.1, 1.6, 4.3, 4.8] : [0, on - 0.5, on, on + 1.1, on + 1.6, 5])
            let dot = box(r(16 + CGFloat(space) * 24, 190, 16, 16), colors[space], radius: 8, in: w)
            dot.opacity = space == 0 ? 1 : 0.35
            loop(dot, "opacity", space == 0 ? [1, 1, 0.35, 0.35, 1] : [0.35, 0.35, 1, 1, 0.35, 0.35],
                 space == 0 ? [0, 1.1, 1.6, 4.3, 4.8] : [0, on - 0.5, on, on + 1.1, on + 1.6, 5])
        }
    }

    /// The command bar: a few letters, and tabs, commands and searches answer.
    func command() {
        box(r(0, 14, 460, 48), white(0.13), radius: 16, border: white(0.22))
        symbol("magnifyingglass", 16, white(0.7), center: CGPoint(x: 26, y: 38))
        let typed = "spl", size: CGFloat = 17
        let step = (typed as NSString).size(withAttributes: [.font: IntroFont.mono(size * u)]).width / CGFloat(typed.count)
        let t = word(typed, size, white(1), at: CGRect(x: 48 * u, y: 27 * u, width: step * CGFloat(typed.count) + 2, height: 24 * u))
        let mask = CALayer()
        mask.backgroundColor = .white
        mask.anchorPoint = CGPoint(x: 0, y: 0)
        mask.frame = t.bounds
        t.mask = mask
        let caret = box(CGRect(x: 48 * u + step * CGFloat(typed.count) + 1, y: 28 * u, width: 2 * u, height: 20 * u), orange, radius: 1)
        let n = typed.count
        let times = (0...n).map { 0.3 + Double($0) * 0.18 }
        loop(mask, "bounds.size.width", [0] + (0...n).map { CGFloat($0) * step + 0.5 }, [0] + times + [5], discrete: true)
        loop(caret, "transform.translation.x", [-CGFloat(n) * step] + (0...n).map { CGFloat($0 - n) * step }, [0] + times + [5], discrete: true)
        let rows: [(String, String, String)] = [("rectangle.split.2x1", "Split View…", "⌃⇧="),
                                                ("square.on.square", "Splitting the bill", "Switch to Tab"),
                                                ("magnifyingglass", "spl", "Search")]
        for (i, row) in rows.enumerated() {
            let b = box(r(0, 78 + CGFloat(i) * 44, 460, 38), white(i == 0 ? 0.16 : 0.06), radius: 12)
            symbol(row.0, 13, i == 0 ? orange : white(0.5), center: CGPoint(x: 26, y: 19), in: b)
            word(row.1, 15, white(0.92), at: r(48, 9, 260, 24), in: b)
            let hint = word(row.2, 12, white(0.5), at: r(320, 11, 128, 20), in: b)
            hint.alignmentMode = .right
            appear(b, at: 1.2 + Double(i) * 0.13)
        }
    }

    /// One page makes room for a second.
    func split() {
        let w = box(r(0, 0, 370, 224), white(0.08), radius: 16, border: white(0.3))
        w.masksToBounds = true
        let full = r(14, 14, 342, 196), left = r(14, 14, 167, 196), right = r(189, 14, 167, 196), away = r(384, 14, 167, 196)
        let a = box(full, white(0.16), radius: 10, in: w)
        slide(a, full, left)
        let b = box(away, orange.withAlphaComponent(0.5), radius: 10, in: w)
        slide(b, away, right)
        for (page, tone) in [(a, white(0.3)), (b, white(0.45))] {
            for i in 0..<4 {
                box(r(14, 18 + CGFloat(i) * 22, 110 - CGFloat(i % 2) * 30, 9), tone, radius: 4, in: page)
            }
        }
    }

    func trace() {
        let w = box(r(0, 0, 460, 214), white(0.07), radius: 16, border: white(0.24))
        w.masksToBounds = true
        // Lines of history: each one lifts off and is gone as the glasses pass over it.
        for row in 0..<5 {
            var x: CGFloat = 24
            for (i, len) in [[70, 120, 60, 90], [110, 60, 130, 50], [60, 90, 80, 110], [130, 70, 60, 80], [80, 110, 100, 50]][row].enumerated() {
                let d = box(r(x, 30 + CGFloat(row) * 36, CGFloat(len), 9), white(i == 0 ? 0.6 : 0.34), radius: 5, in: w)
                d.opacity = 0.25
                let t = 0.5 + Double((x + CGFloat(len) / 2) / 460) * 2.6
                loop(d, "opacity", [0, 1, 1, 0, 0], [0, 0.3, t, t + 0.45, 5])
                loop(d, "transform.translation.y", [0, 0, -12 * u, -12 * u], [0, t, t + 0.45, 5])
                x += CGFloat(len) + 16
            }
        }
        let g = symbol("eyeglasses", 92, orange, center: CGPoint(x: 230, y: 107))
        loop(g, "transform.translation.x", [-250 * u, -250 * u, 190 * u, 0, 0], [0, 0.3, 3.2, 4.0, 5])
        loop(g, "opacity", [0, 0, 1, 1, 0], [0, 0.3, 0.6, 4.7, 5])
    }

    func shield() {
        let wall: CGFloat = 250
        symbol("shield.fill", 92, orange.withAlphaComponent(0.22), center: CGPoint(x: wall, y: 115))
        symbol("shield", 92, orange, center: CGPoint(x: wall, y: 115))
        for i in 0..<6 {
            let bad = i != 2 && i != 5
            let d = box(r(0, 30 + CGFloat(i) * 32, bad ? 30 : 54, 10), bad ? white(0.42) : white(1), radius: 5)
            let t = Double(i) * 0.42
            let stop = (bad ? wall - 74 : 400) * u
            if bad {
                loop(d, "transform.translation.x", [0, 0, stop, stop - 22 * u, stop - 22 * u], [0, t, t + 1.1, t + 1.4, 5])
                loop(d, "opacity", [0, 0, 1, 1, 0, 0], [0, t, t + 0.2, t + 1.1, t + 1.5, 5])
            } else {
                loop(d, "transform.translation.x", [0, 0, stop, stop], [0, t, t + 1.8, 5])
                loop(d, "opacity", [0, 0, 1, 1, 0], [0, t, t + 0.2, 4.7, 5])
                d.setAffineTransform(CGAffineTransform(translationX: calm ? stop : 0, y: 0))
            }
        }
    }

    func password() {
        let f1 = box(r(0, 14, 290, 48), white(0.12), radius: 13, border: white(0.24))
        write(box(r(20, 19, 150, 10), white(0.7), radius: 5, in: f1), at: 1.5, for: 0.3)
        let f2 = box(r(0, 76, 290, 48), white(0.12), radius: 13, border: white(0.24))
        for i in 0..<10 {
            let d = box(r(20 + CGFloat(i) * 19, 19, 10, 10), white(1), radius: 5, in: f2)
            let t = 1.75 + Double(i) * 0.05
            loop(d, "opacity", [0, 0, 1, 1, 0], [0, t, t + 0.08, 4.7, 5])
        }
        let b = box(r(0, 146, 290, 48), orange, radius: 13)
        word("sign in", 16, NSColor(srgbRed: 0.1, green: 0.08, blue: 0.1, alpha: 1), at: r(110, 12, 90, 24), in: b)
        loop(b, "opacity", [0.3, 0.3, 1, 1, 0.3], [0, 2.3, 2.6, 4.7, 5])
        let t = symbol("touchid", 84, orange, center: CGPoint(x: 388, y: 104))
        loop(t, "transform.scale", [1, 1, 0.9, 1.05, 1, 1], [0, 0.6, 0.9, 1.2, 1.4, 5])
        loop(t, "opacity", [0.45, 0.45, 1, 1, 0.45], [0, 0.6, 0.9, 4.7, 5])
    }

    func extensions() {
        box(r(0, 128, 460, 60), white(0.12), radius: 30, border: white(0.26))
        box(r(24, 153, 140, 10), white(0.4), radius: 5)
        for (i, name) in ["puzzlepiece.extension.fill", "moon.fill", "key.fill", "textformat"].enumerated() {
            let t = box(r(222 + CGFloat(i) * 54, 137, 42, 42), i == 0 ? orange : white(0.24), radius: 12)
            symbol(name, 18, .white, center: CGPoint(x: 21, y: 21), in: t)
            let at = 0.4 + Double(i) * 0.4
            loop(t, "transform.translation.y", [-130 * u, -130 * u, 5 * u, 0, 0], [0, at, at + 0.5, at + 0.7, 5])
            loop(t, "opacity", [0, 0, 1, 1, 0], [0, at, at + 0.2, 4.7, 5])
        }
    }

    func agent() {
        let w = box(r(0, 0, 370, 224), white(0.08), radius: 16)
        // Cam's edge glow: only the outline shines, not what's inside.
        let edge = CAShapeLayer()
        edge.path = CGPath(roundedRect: w.bounds, cornerWidth: 16 * u, cornerHeight: 16 * u, transform: nil)
        edge.fillColor = nil
        edge.strokeColor = orange.cgColor
        edge.lineWidth = 2.5 * u
        edge.shadowColor = orange.cgColor
        edge.shadowOffset = .zero
        edge.shadowRadius = 12 * u
        edge.shadowOpacity = 0.9
        w.addSublayer(edge)
        loop(edge, "opacity", [0.45, 1, 0.5, 1, 0.45], [0, 1.2, 2.5, 3.8, 5])
        for (i, l) in [150, 220, 200].enumerated() { box(r(26, 30 + CGFloat(i) * 24, CGFloat(l), i == 0 ? 12 : 8), white(i == 0 ? 0.6 : 0.3), radius: 4, in: w) }
        let b = box(r(26, 134, 130, 44), white(0.2), radius: 13, in: w)
        box(r(34, 18, 62, 8), white(0.85), radius: 4, in: b)
        loop(b, "backgroundColor", [white(0.2).cgColor, white(0.2).cgColor, orange.cgColor, orange.cgColor, white(0.2).cgColor], [0, 1.9, 2.05, 4.4, 5])
        loop(b, "transform.scale", [1, 1, 0.93, 1, 1], [0, 1.8, 1.95, 2.2, 5])
        let c = symbol("cursorarrow", 30, white(1), center: CGPoint(x: 112, y: 172))
        loop(c, "transform.translation.x", [250 * u, 250 * u, 0, 0, 250 * u], [0, 0.4, 1.7, 4.2, 5])
        loop(c, "transform.translation.y", [-110 * u, -110 * u, 0, 0, -110 * u], [0, 0.4, 1.7, 4.2, 5])
        symbol("sparkles", 34, orange, center: CGPoint(x: 424, y: 112))
    }
}
