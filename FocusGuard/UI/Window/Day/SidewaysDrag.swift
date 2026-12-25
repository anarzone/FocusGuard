import AppKit
import SwiftUI

/// Drags sideways, laid over something in a window that moves by its
/// background. There a SwiftUI gesture isn't enough: the window's own surface
/// gets the mouse first and moves the window with it. A view of its own,
/// which says it doesn't move the window, gets it instead.
struct SidewaysDrag: NSViewRepresentable {
    /// Points from where the mouse went down.
    let onDrag: (CGFloat) -> Void
    let onEnd: () -> Void

    final class Surface: NSView {
        var onDrag: (CGFloat) -> Void = { _ in }
        var onEnd: () -> Void = {}
        private var from: CGFloat?

        override var mouseDownCanMoveWindow: Bool { false }
        // Also when the window isn't in front yet.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { from = event.locationInWindow.x }
        override func mouseDragged(with event: NSEvent) {
            guard let from else { return }
            onDrag(event.locationInWindow.x - from)
        }
        override func mouseUp(with event: NSEvent) {
            from = nil
            onEnd()
        }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    }

    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) {
        view.onDrag = onDrag
        view.onEnd = onEnd
    }
}
