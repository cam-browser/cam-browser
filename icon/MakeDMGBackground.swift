// Draws the picture behind the icons of Cam's disk image: the Sunrise sea, an arrow and two lines of help.
//   swift icon/MakeDMGBackground.swift      → icon/dmg-background.tiff (1x + 2x, 660 × 420 pt)
// Icon positions (Cam at 170,178 and Applications at 490,178) are set in make-dmg.sh.
import AppKit
import CoreText

let W: CGFloat = 660, H: CGFloat = 420, horizon: CGFloat = 306
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
for f in ["JetBrainsMono", "SpaceMono-BoldItalic"] {
    CTFontManagerRegisterFontsForURL(root.appendingPathComponent("Resources/Fonts/\(f).woff2") as CFURL, .process, nil)
}
func rgb(_ v: Int, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: a)
}
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func gradient(_ c: [CGColor], _ at: [CGFloat]) -> CGGradient { CGGradient(colorsSpace: space, colors: c as CFArray, locations: at)! }

func draw(scale: CGFloat) -> Data {
    let g = CGContext(data: nil, width: Int(W * scale), height: Int(H * scale), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    g.translateBy(x: 0, y: H * scale); g.scaleBy(x: scale, y: -scale)   // y goes down, like Finder's positions

    let sky = CGRect(x: 0, y: 0, width: W, height: horizon)
    g.saveGState(); g.clip(to: sky)
    g.drawLinearGradient(gradient([rgb(0xFFA27C), rgb(0xFFCBA0), rgb(0xFFE7C6)], [0, 0.5, 1]), start: .zero, end: CGPoint(x: 0, y: horizon), options: [])
    let c = CGPoint(x: W / 2, y: horizon)
    g.drawRadialGradient(gradient([rgb(0xFFF4DF, 0.95), rgb(0xFFEBCD, 0.45), rgb(0xFFEBCD, 0)], [0, 0.4, 1]), startCenter: c, startRadius: 0, endCenter: c, endRadius: 330, options: [])
    g.setFillColor(rgb(0xFF6A33)); g.fillEllipse(in: CGRect(x: c.x - 58, y: c.y - 58, width: 116, height: 116))
    g.restoreGState()

    g.saveGState(); g.clip(to: CGRect(x: 0, y: horizon, width: W, height: H - horizon))
    g.drawLinearGradient(gradient([rgb(0x2F74A8), rgb(0x163C61)], [0, 1]), start: CGPoint(x: 0, y: horizon), end: CGPoint(x: 0, y: H), options: [])
    g.drawRadialGradient(gradient([rgb(0xFFB070, 0.40), rgb(0xFF9A62, 0)], [0, 1]), startCenter: c, startRadius: 0, endCenter: c, endRadius: 190, options: [])
    g.restoreGState()
    for (i, w) in [116, 78, 42].enumerated() {
        g.setFillColor(rgb(0xFF9A62, 0.95 - CGFloat(i) * 0.2))
        g.addPath(CGPath(roundedRect: CGRect(x: c.x - CGFloat(w) / 2, y: horizon + 9 + CGFloat(i) * 12, width: CGFloat(w), height: 5), cornerWidth: 2.5, cornerHeight: 2.5, transform: nil)); g.fillPath()
    }

    // Arrow from Cam to Applications.
    g.setStrokeColor(rgb(0x163C61)); g.setLineWidth(5); g.setLineCap(.round); g.setLineJoin(.round)
    g.move(to: CGPoint(x: 284, y: 178)); g.addLine(to: CGPoint(x: 374, y: 178))
    g.move(to: CGPoint(x: 354, y: 158)); g.addLine(to: CGPoint(x: 375, y: 178)); g.addLine(to: CGPoint(x: 354, y: 198)); g.strokePath()

    func text(_ parts: [(String, String, Int)], size: CGFloat, baseline: CGFloat) {
        let s = NSMutableAttributedString()
        for (t, font, color) in parts {
            s.append(NSAttributedString(string: t, attributes: [.init(kCTFontAttributeName as String): CTFontCreateWithName(font as CFString, size, nil),
                                                                .init(kCTForegroundColorAttributeName as String): rgb(color)]))
        }
        let line = CTLineCreateWithAttributedString(s)
        g.saveGState(); g.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        g.textPosition = CGPoint(x: (W - CTLineGetTypographicBounds(line, nil, nil, nil)) / 2, y: baseline); CTLineDraw(line, g); g.restoreGState()
    }
    let mono = "JetBrainsMono-Regular", accent = "SpaceMono-BoldItalic"
    text([("Drag Cam into ", mono, 0x122F4D), ("Applications.", accent, 0xB8340F)], size: 23, baseline: 62)
    text([("First launch blocked? That's normal, Cam isn't notarized yet.", mono, 0xFFF1DE)], size: 12, baseline: 370)
    text([("System Settings → Privacy & Security → ", mono, 0xFFF1DE), ("Open Anyway", accent, 0xFFC08F)], size: 12, baseline: 391)

    let rep = NSBitmapImageRep(cgImage: g.makeImage()!); rep.size = NSSize(width: W, height: H)
    return rep.representation(using: .png, properties: [:])!
}
let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("cam-dmg-\(getpid())")
try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmp) }
let one = tmp.appendingPathComponent("bg.png"), two = tmp.appendingPathComponent("bg@2x.png")
try draw(scale: 1).write(to: one); try draw(scale: 2).write(to: two)
let p = try Process.run(URL(fileURLWithPath: "/usr/bin/tiffutil"), arguments: ["-cathidpicheck", one.path, two.path, "-out", root.appendingPathComponent("icon/dmg-background.tiff").path])
p.waitUntilExit()
