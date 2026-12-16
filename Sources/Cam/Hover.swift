import AppKit
import SwiftUI

/// Lights up under the pointer, so you can tell what a click will hit: a soft fill and a thin rim, like glass
/// catching the light. `on` is for views that already know (tabs); the rest keep track themselves.
struct HoverLight: ViewModifier {
    let radius: CGFloat
    var on: Bool?
    private var inside = State(initialValue: false)

    init(radius: CGFloat, on: Bool?) { self.radius = radius; self.on = on }

    func body(content: Content) -> some View {
        let lit = on ?? inside.wrappedValue
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                shape.fill(.primary.opacity(lit ? 0.11 : 0))
                    .overlay { shape.strokeBorder(.primary.opacity(lit ? 0.16 : 0), lineWidth: 0.5) }
            }
            .onHover { inside.wrappedValue = $0 }
            .animation(Motion.reduce ? nil : .easeOut(duration: lit ? 0.12 : 0.22), value: lit)
    }
}

extension View {
    func hoverLight(_ radius: CGFloat = 10, on: Bool? = nil) -> some View { modifier(HoverLight(radius: radius, on: on)) }

    /// A whole text field, not just its line of text, takes the click and shows the I-beam. The first click
    /// selects what's in it, so you can type right away. `trailing`: room for a button at its end.
    func fieldClick(focused: Bool, trailing: CGFloat = 0, focus: @escaping () -> Void) -> some View {
        overlay {
            if !focused {
                FieldCatcher(focus: focus).pointerStyle(.horizontalText).padding(.trailing, trailing)
            }
        }
    }
}

private struct FieldCatcher: NSViewRepresentable {
    let focus: () -> Void

    final class Catcher: NSView {
        var focus: () -> Void = {}
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { focus() }
        /// A right click belongs to the field: focus it, then let it open its own menu (Paste).
        override func rightMouseDown(with event: NSEvent) {
            let window = window
            focus()
            DispatchQueue.main.async { (window?.firstResponder as? NSTextView)?.rightMouseDown(with: event) }
        }
        override func isAccessibilityElement() -> Bool { false }
    }

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ v: Catcher, context: Context) { v.focus = focus }
}
