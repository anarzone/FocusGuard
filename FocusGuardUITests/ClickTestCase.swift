import XCTest

/// The click tests' shared ground. When one fails it writes to the log what
/// was on the screen at that moment: where the last click went, and which
/// windows lay there. "It wasn't deleted" alone can't tell a button that does
/// nothing from a question of macOS's own lying over it.
class ClickTestCase: XCTestCase {
    /// The last click, in words.
    private var lastClick: (what: String, at: CGPoint, time: Date)?

    /// Windows of others seen during this test, each told once.
    private var strangers: Set<String> = []

    /// A real mouse click on a point of the element, its middle unless told otherwise.
    func press(_ element: XCUIElement, dx: CGFloat = 0.5) {
        tellStrangers()
        let frame = element.frame
        lastClick = (element.label, CGPoint(x: frame.minX + frame.width * dx, y: frame.midY), .now)
        element.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: 0.5)).click()
    }

    override func record(_ issue: XCTIssue) {
        // The app's warnings come through here too, and fail nothing.
        if issue.severity == .error { print(Self.report(name, lastClick)) }
        super.record(issue)
    }

    /// A question of macOS's own over the app takes the clicks meant for it.
    private func tellStrangers() {
        let usual: Set = ["FocusGuard", "Window Server", "Dock", "AutomationModeUI", "Finder", "WindowManager", "Control Center", "SystemUIServer"]
        for window in Self.windows() where !usual.contains(window.owner) && strangers.insert(window.owner).inserted {
            print("[on screen] \(name): also \(window.owner), level \(window.level), at \(Self.words(window.frame.origin)), \(Int(window.frame.width)) × \(Int(window.frame.height))")
        }
    }

    /// What's on the screen, front first.
    private static func windows() -> [(owner: String, level: Int, frame: CGRect)] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { window in
            guard let bounds = window[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return (window[kCGWindowOwnerName as String] as? String ?? "?", window[kCGWindowLayer as String] as? Int ?? 0, frame)
        }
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
        for window in windows() {
            let under = last.map { window.frame.contains($0.at) } ?? false
            lines.append("  \(under ? "*" : " ") \(window.owner), level \(window.level): \(words(window.frame.origin)), \(Int(window.frame.width)) × \(Int(window.frame.height))")
        }
        lines.append("  (front first; * lies where the last click went)")
        return lines.joined(separator: "\n")
    }

    private static func words(_ point: CGPoint) -> String { "(\(Int(point.x)), \(Int(point.y)))" }
}
