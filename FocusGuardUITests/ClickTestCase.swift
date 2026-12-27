import XCTest

/// The click tests' shared ground. When one fails it writes to the log what
/// was on the screen at that moment: where the last click went, and which
/// windows lay there. "It wasn't deleted" alone can't tell a button that does
/// nothing from a question of macOS's own lying over it.
class ClickTestCase: XCTestCase {
    /// The last click, in words.
    private var lastClick: (what: String, at: CGPoint, time: Date)?

    /// A real mouse click on a point of the element, its middle unless told otherwise.
    func press(_ element: XCUIElement, dx: CGFloat = 0.5) {
        let frame = element.frame
        lastClick = (element.label, CGPoint(x: frame.minX + frame.width * dx, y: frame.midY), .now)
        element.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: 0.5)).click()
    }

    override func record(_ issue: XCTIssue) {
        // The app's warnings come through here too, and fail nothing.
        if issue.severity == .error { print(Self.report(name, lastClick)) }
        super.record(issue)
    }

    private static func report(_ test: String, _ last: (what: String, at: CGPoint, time: Date)?) -> String {
        var lines = ["[on screen] \(test) failed"]
        // The window list counts from the top of the first screen, the mouse from its bottom.
        let height = CGDisplayBounds(CGMainDisplayID()).height, mouse = NSEvent.mouseLocation
        let pointer = CGPoint(x: mouse.x, y: height - mouse.y)
        if let last {
            lines.append("  last click: \"\(last.what)\" at \(words(last.at)), \(String(format: "%.1f", Date.now.timeIntervalSince(last.time))) s before")
        }
        lines.append("  the mouse is at \(words(pointer))")
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        for window in list {
            guard let bounds = window[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds) else { continue }
            let owner = window[kCGWindowOwnerName as String] as? String ?? "?", layer = window[kCGWindowLayer as String] as? Int ?? 0
            let under = last.map { frame.contains($0.at) } ?? false
            lines.append("  \(under ? "*" : " ") \(owner), level \(layer): \(words(frame.origin)), \(Int(frame.width)) × \(Int(frame.height))")
        }
        lines.append("  (front first; * lies where the last click went)")
        return lines.joined(separator: "\n")
    }

    private static func words(_ point: CGPoint) -> String { "(\(Int(point.x)), \(Int(point.y)))" }
}
