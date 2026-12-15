// waitwin <owner name> <timeout s>: prints seconds until that app shows a real window.
import CoreGraphics
import Foundation
let owner = CommandLine.arguments[1]; let limit = Double(CommandLine.arguments[2]) ?? 30
let t0 = Date()
while Date().timeIntervalSince(t0) < limit {
    let l = CGWindowListCopyWindowInfo([.optionOnScreenOnly], 0) as? [[String: Any]] ?? []
    if l.contains(where: { ($0["kCGWindowOwnerName"] as? String) == owner && ($0["kCGWindowLayer"] as? Int) == 0
        && ((($0["kCGWindowBounds"] as? [String: Any])?["Height"] as? Double) ?? 0) > 300 }) {
        print(String(format: "%.3f", Date().timeIntervalSince(t0))); exit(0)
    }
    usleep(15_000)
}
print("timeout"); exit(1)
