import AppKit
import SwiftUI
import XCTest
@testable import FocusGuard

/// The card a session's bar opens, typed into for real, in a window that's never shown.
@MainActor
final class DaySessionCardTests: XCTestCase {
    private var names: [String] = []
    private var closed = 0

    private func open() async throws -> (window: NSWindow, field: NSTextField) {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let session = Session(startedAt: start, status: .completed, plannedDurationMinutes: 45)
        session.endedAt = start.addingTimeInterval(2700)
        session.label = "Quiet Deep Dive"
        let card = DaySessionCard(summary: MenuInsightsBuilder.summary(for: session, now: start.addingTimeInterval(9000)),
                                  onRename: { [unowned self] in names.append($0) }, onDelete: {}, close: { [unowned self] in closed += 1 })
        let host = NSHostingView(rootView: card)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        try await Task.sleep(for: .milliseconds(300))
        func find(_ view: NSView) -> NSTextField? { view as? NSTextField ?? view.subviews.lazy.compactMap(find).first }
        return (window, try XCTUnwrap(find(host), "No text field"))
    }

    private func type(_ text: String, in window: NSWindow, _ field: NSTextField) async throws {
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
        try await Task.sleep(for: .milliseconds(150))
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await Task.sleep(for: .milliseconds(150))
    }

    func testANewNameAndReturnRenamesIt() async throws {
        let (window, field) = try await open()
        XCTAssertEqual(field.stringValue, "Quiet Deep Dive", "It starts from the name it has")
        try await type("Quarterly numbers", in: window, field)
        XCTAssertEqual(names, ["Quarterly numbers"])
        XCTAssertEqual(closed, 1)
        window.contentView = nil
    }

    /// Return without a change closes it and leaves the name alone.
    func testTheSameNameIsNoRename() async throws {
        let (window, field) = try await open()
        try await type("Quiet Deep Dive", in: window, field)
        XCTAssertEqual(names, [])
        XCTAssertEqual(closed, 1)
        window.contentView = nil
    }
}
