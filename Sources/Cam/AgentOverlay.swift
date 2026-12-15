import AppKit
import SwiftUI

// What the user sees while Claude drives Cam through the control port:
// an orange light sweeping around the window edges, and "Spark", a small
// spark buddy that flies to wherever Claude clicks or types.
//
// Performance: the glow is built from Core Animation layers that are drawn once and
// animated by the render server (GPU), so SwiftUI never re-renders anything per frame.
// The mascot is flattened with drawingGroup() and moved with cheap transforms.

enum AgentPalette {
    static let orange = Color(red: 0.85, green: 0.47, blue: 0.34)
    static let light = Color(red: 1.0, green: 0.72, blue: 0.45)
    static let deep = Color(red: 0.78, green: 0.33, blue: 0.20)
    static let nsOrange = NSColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1)
    static let nsLight = NSColor(srgbRed: 1.0, green: 0.72, blue: 0.45, alpha: 1)
}

/// Orange beam sweeping around the window edge, with a soft pulsing halo.
struct AgentGlow: NSViewRepresentable {
    let cornerRadius: CGFloat
    func makeNSView(context: Context) -> GlowView { GlowView() }
    func updateNSView(_ v: GlowView, context: Context) { v.cornerRadius = cornerRadius }
}

final class GlowView: NSView {
    var cornerRadius: CGFloat = 16 { didSet { needsLayout = true } }
    private let halo = CAShapeLayer()
    private let beamHolder = CALayer()
    private let beamMask = CAShapeLayer()
    private let beam = CAGradientLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        let root = layer!

        // Halo: a stroke with a static shadow path, rasterized once; only its opacity animates.
        halo.fillColor = nil
        halo.strokeColor = AgentPalette.nsOrange.withAlphaComponent(0.55).cgColor
        halo.lineWidth = 8
        halo.shadowColor = AgentPalette.nsOrange.cgColor
        halo.shadowOpacity = 1
        halo.shadowRadius = 18
        halo.shadowOffset = .zero
        halo.shouldRasterize = true
        halo.rasterizationScale = 2
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 0.55
        pulse.toValue = 1
        pulse.duration = 1.3
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        halo.add(pulse, forKey: "pulse")
        root.addSublayer(halo)

        // Beam: a conic gradient spinning under a thin edge mask (the mask itself doesn't move).
        beam.type = .conic
        beam.startPoint = CGPoint(x: 0.5, y: 0.5)
        beam.endPoint = CGPoint(x: 0.5, y: 0)
        let dim = AgentPalette.nsOrange.withAlphaComponent(0.35).cgColor
        let bright = AgentPalette.nsLight.cgColor
        beam.colors = [dim, bright, dim, dim, bright, dim, dim]
        beam.locations = [0, 0.12, 0.28, 0.5, 0.62, 0.78, 1]
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = 0
        spin.toValue = -2 * Double.pi
        spin.duration = 4.5
        spin.repeatCount = .infinity
        beam.add(spin, forKey: "spin")
        beamMask.fillColor = nil
        beamMask.strokeColor = NSColor.black.cgColor
        beamMask.lineWidth = 4
        beamHolder.mask = beamMask
        beamHolder.addSublayer(beam)
        root.addSublayer(beamHolder)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let b = bounds
        let path = CGPath(roundedRect: b.insetBy(dx: 2, dy: 2), cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
        halo.frame = b
        halo.path = path
        halo.shadowPath = path.copy(strokingWithWidth: 8, lineCap: .round, lineJoin: .round, miterLimit: 1)
        beamHolder.frame = b
        beamMask.frame = b
        beamMask.path = path
        let side = hypot(b.width, b.height)
        beam.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        beam.position = CGPoint(x: b.midX, y: b.midY)
        CATransaction.commit()
    }

    // Purely visual: clicks go through to the page.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// A rounded eight-ray spark (Spark's body).
struct SparkShape: Shape {
    var rays = 8
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let outer = min(rect.width, rect.height) / 2
        let inner = outer * 0.52
        var p = Path()
        let n = rays * 2
        for i in 0...n {
            let a = Double(i) / Double(n) * 2 * .pi - .pi / 2
            let r = i.isMultiple(of: 2) ? outer : inner
            let pt = CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
            if i == 0 { p.move(to: pt) } else {
                let prevA = Double(i - 1) / Double(n) * 2 * .pi - .pi / 2
                let midA = (a + prevA) / 2
                let ctrl = CGPoint(x: c.x + cos(midA) * outer * 0.86, y: c.y + sin(midA) * outer * 0.86)
                p.addQuadCurve(to: pt, control: ctrl)
            }
        }
        p.closeSubpath()
        return p
    }
}

/// Spark's smile.
struct Smile: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.midX, y: r.maxY * 1.6))
        return p
    }
}

/// Spark: blinks every few seconds, bobs gently, squishes when it clicks.
struct SparkMascot: View {
    var size: CGFloat = 46
    var lastClick: Date
    /// false = completely still (no bob, no blink): zero CPU while it sits on screen.
    var animated = true

    var body: some View {
        if animated { moving } else {
            face.frame(width: size, height: size).drawingGroup()
                .shadow(color: AgentPalette.orange.opacity(0.5), radius: 5)
        }
    }

    private var moving: some View {
        face
            .frame(width: size, height: size)
            .drawingGroup()      // flatten into one GPU layer; everything below only transforms it
            .shadow(color: AgentPalette.orange.opacity(0.6), radius: 6)
            // Squish on each click (runs once per click).
            .phaseAnimator([1.0, 0.8, 1.0], trigger: lastClick) { v, s in
                v.scaleEffect(x: 2 - s, y: s)
            } animation: { _ in .spring(response: 0.18, dampingFraction: 0.5) }
            // Gentle bob.
            .phaseAnimator([0.0, 1.0]) { v, p in
                v.offset(y: -3 * p)
            } animation: { _ in .easeInOut(duration: 1.2) }
    }

    private var face: some View {
        ZStack {
            SparkShape()
                .fill(LinearGradient(colors: [AgentPalette.light, AgentPalette.orange, AgentPalette.deep],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Eyes(size: size)
                .offset(y: -size * 0.02)
            Smile()
                .stroke(Color(white: 0.12), style: StrokeStyle(lineWidth: size * 0.045, lineCap: .round))
                .frame(width: size * 0.2, height: size * 0.08)
                .offset(y: size * 0.135)
            HStack(spacing: size * 0.36) {
                Circle().fill(Color.pink.opacity(0.45)).frame(width: size * 0.1)
                Circle().fill(Color.pink.opacity(0.45)).frame(width: size * 0.1)
            }
            .offset(y: size * 0.1)
        }
    }
}

/// Blinking eyes: closed for a split second every ~3.5 s; nothing animates in between.
private struct Eyes: View {
    let size: CGFloat
    var body: some View {
        HStack(spacing: size * 0.14) { eye; eye }
            .phaseAnimator([false, true]) { v, closed in
                v.scaleEffect(y: closed ? 0.12 : 1)
            } animation: { closed in
                closed ? .linear(duration: 0.07).delay(3.4) : .linear(duration: 0.08)
            }
    }
    private var eye: some View {
        ZStack {
            Ellipse().fill(.white).frame(width: size * 0.17, height: size * 0.21)
            Circle().fill(.black).frame(width: size * 0.09).offset(x: size * 0.015, y: size * 0.02)
        }
    }
}

/// Mascot + target ring + speech bubble, laid over the page.
struct AgentMascotLayer: View {
    let model: BrowserModel

    var body: some View {
        GeometryReader { geo in
            let scale = model.selected.map { $0.webView.pageZoom * $0.webView.magnification } ?? 1
            let target = model.agentPoint.map { CGPoint(x: $0.x * scale, y: $0.y * scale) }
            let rest = CGPoint(x: geo.size.width - 60, y: geo.size.height - 60)
            let at = target.map { CGPoint(x: $0.x + 24, y: $0.y + 26) } ?? rest

            ZStack(alignment: .topLeading) {
                if let target {
                    ZStack {
                        // Ripple: plays once per click.
                        Circle().stroke(AgentPalette.orange, lineWidth: 3)
                            .frame(width: 64, height: 64)
                            .phaseAnimator([0.0, 1.0], trigger: model.agentLastClick) { v, p in
                                v.scaleEffect(0.2 + 0.8 * p).opacity(p == 0 ? 0 : 1 - p)
                            } animation: { p in p == 0 ? nil : .easeOut(duration: 0.55) }
                        Circle().fill(AgentPalette.orange).frame(width: 9, height: 9)
                    }
                    .position(target)
                }

                VStack(alignment: .leading, spacing: 4) {
                    SparkMascot(lastClick: model.agentLastClick)
                    if !model.agentAction.isEmpty {
                        Text(model.agentAction)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Capsule().fill(AgentPalette.deep.opacity(0.92)))
                            .fixedSize()
                    }
                }
                .position(x: min(max(at.x, 30), geo.size.width - 40), y: min(max(at.y, 30), geo.size.height - 40))
                .animation(.spring(response: 0.45, dampingFraction: 0.7), value: at)
            }
        }
        .allowsHitTesting(false)
    }
}
