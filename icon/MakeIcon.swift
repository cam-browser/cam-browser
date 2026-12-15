// Renders Cam's app icon: "Sunrise sea", a sunrise over the sea seen through a glass pane
// set in a soft frame (1024×1024 PNG).
//   swiftc -O icon/MakeIcon.swift -o /tmp/makeicon && /tmp/makeicon icon/AppIcon-1024.png
//   then ./icon/make-icns.sh to rebuild icon/AppIcon.icns
import AppKit

let S: CGFloat = 1024
func rgb(_ h: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((h >> 16) & 255) / 255, green: CGFloat((h >> 8) & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
}
func lin(_ c: CGContext, _ r: CGRect, _ stops: [(CGFloat, CGColor)], from: CGPoint, to: CGPoint) {
    let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
    c.saveGState(); c.clip(to: r); c.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]); c.restoreGState()
}
func vgrad(_ c: CGContext, _ r: CGRect, _ stops: [(CGFloat, CGColor)]) {
    lin(c, r, stops, from: CGPoint(x: r.midX, y: r.minY), to: CGPoint(x: r.midX, y: r.maxY))
}
func poly(_ c: CGContext, _ pts: [CGPoint], _ color: CGColor) {
    c.beginPath(); c.move(to: pts[0]); pts.dropFirst().forEach { c.addLine(to: $0) }; c.closePath()
    c.setFillColor(color); c.fillPath()
}
func circle(_ c: CGContext, _ center: CGPoint, _ r: CGFloat, _ color: CGColor, glow: CGColor? = nil, blur: CGFloat = 0) {
    c.saveGState()
    if let glow { c.setShadow(offset: .zero, blur: blur, color: glow) }
    c.setFillColor(color); c.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
    c.restoreGState()
}
func rrect(_ c: CGContext, _ r: CGRect, _ rad: CGFloat, _ color: CGColor) {
    c.addPath(CGPath(roundedRect: r, cornerWidth: rad, cornerHeight: rad, transform: nil)); c.setFillColor(color); c.fillPath()
}

struct Style { let name: String; let frameTop: UInt32; let frameBottom: UInt32; let dark: Bool; let scene: (CGContext, CGRect) -> Void }

// Scene helpers use pane-relative coordinates: P(x, y) with 0…1 across the pane (y down).
func at(_ r: CGRect) -> (CGFloat, CGFloat) -> CGPoint { { x, y in CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) } }

let sunrise = Style(name: "sunrise-sea", frameTop: 0xF6F3EE, frameBottom: 0xD9D3CA, dark: false) { c, r in
    let P = at(r), w = r.width, hz: CGFloat = 0.56
    vgrad(c, r, [(0, rgb(0xFF8F66)), (0.55, rgb(0xFFD3A0)), (1, rgb(0xFFE4BD))])
    circle(c, P(0.5, hz), w * 0.17, rgb(0xFF6A33), glow: rgb(0xFFB070, 0.9), blur: 70)
    let sea = CGRect(x: r.minX, y: P(0, hz).y, width: w, height: r.maxY - P(0, hz).y)
    vgrad(c, sea, [(0, rgb(0x2F74A8)), (1, rgb(0x163C61))])
    rrect(c, CGRect(x: r.minX, y: sea.minY - 1.5, width: w, height: 3), 1.5, rgb(0xFFE2BF, 0.7))
    let widths: [CGFloat] = [0.34, 0.25, 0.17, 0.10, 0.05]
    for (i, f) in widths.enumerated() {
        let y = sea.minY + w * (0.04 + CGFloat(i) * 0.055)
        rrect(c, CGRect(x: r.midX - w * f / 2, y: y, width: w * f, height: w * 0.018), w * 0.009, rgb(0xFF9A62, 0.95 - CGFloat(i) * 0.13))
    }
}

func render(_ st: Style) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(S), pixelsHigh: Int(S), bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let ns = NSGraphicsContext(bitmapImageRep: rep)!; NSGraphicsContext.current = ns
    let c = ns.cgContext
    c.translateBy(x: 0, y: S); c.scaleBy(x: 1, y: -1)              // top-left origin
    let body = CGRect(x: 100, y: 92, width: 824, height: 824)
    let bodyPath = CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil)
    // Drop shadow (y grows downward, so a positive offset is a shadow below).
    c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -14), blur: 34, color: rgb(0x000000, 0.32))
    c.addPath(bodyPath); c.setFillColor(rgb(st.frameBottom)); c.fillPath(); c.restoreGState()
    // Frame.
    c.saveGState(); c.addPath(bodyPath); c.clip()
    vgrad(c, body, [(0, rgb(st.frameTop)), (1, rgb(st.frameBottom))])
    c.restoreGState()
    c.addPath(CGPath(roundedRect: body.insetBy(dx: 2, dy: 2), cornerWidth: 184, cornerHeight: 184, transform: nil))
    c.setStrokeColor(rgb(0xFFFFFF, st.dark ? 0.12 : 0.6)); c.setLineWidth(4); c.strokePath()
    // Pane.
    let pane = body.insetBy(dx: 104, dy: 104)
    let paneRadius: CGFloat = 92
    let panePath = CGPath(roundedRect: pane, cornerWidth: paneRadius, cornerHeight: paneRadius, transform: nil)
    // Recess: a darker ring just outside the glass so the frame reads as having depth.
    c.addPath(CGPath(roundedRect: pane.insetBy(dx: -10, dy: -10), cornerWidth: paneRadius + 10, cornerHeight: paneRadius + 10, transform: nil))
    c.setFillColor(rgb(0x000000, st.dark ? 0.35 : 0.10)); c.fillPath()
    c.saveGState(); c.addPath(panePath); c.clip()
    st.scene(c, pane)
    // Depth: the frame shades the top of the scene a little.
    vgrad(c, CGRect(x: pane.minX, y: pane.minY, width: pane.width, height: 70), [(0, rgb(0x000000, 0.22)), (1, rgb(0x000000, 0))])
    // Glass: a soft reflection band across the top third, and a faint sheen at the bottom.
    vgrad(c, CGRect(x: pane.minX, y: pane.minY, width: pane.width, height: pane.height * 0.36),
          [(0, rgb(0xFFFFFF, 0.30)), (0.55, rgb(0xFFFFFF, 0.10)), (1, rgb(0xFFFFFF, 0))])
    vgrad(c, CGRect(x: pane.minX, y: pane.maxY - 60, width: pane.width, height: 60), [(0, rgb(0xFFFFFF, 0)), (1, rgb(0xFFFFFF, 0.10))])
    c.restoreGState()
    c.addPath(panePath); c.setStrokeColor(rgb(0xFFFFFF, 0.65)); c.setLineWidth(5); c.strokePath()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let path = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon-1024.png"
try! render(sunrise).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
print("wrote \(path)")
