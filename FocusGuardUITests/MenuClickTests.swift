import AppKit
import XCTest

/// Clicks the menu's panel from setting a length to the break, with real
/// mouse events, in a window of its own (`UITestMode.opensMenu`).
final class MenuClickTests: XCTestCase {
    private var app: XCUIApplication!
    private var window: XCUIElement { app.windows["Menu"] }

    private func launch(classic: Bool = false) {
        app = XCUIApplication()
        app.launchArguments = ["-FocusGuardUITesting", "-FocusGuardUITestMenu", "YES", "-menu.classic", classic ? "<true/>" : "<false/>",
                               "-calendarAutostart.enabled", "NO", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(window.waitForExistence(timeout: 15), "The panel didn't open")
    }

    override func setUp() { continueAfterFailure = false }
    override func tearDown() { app?.terminate() }

    private func button(_ label: String) -> XCUIElement { window.buttons[label].firstMatch }

    private func click(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 6), "\(element) is missing", file: file, line: line)
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
    }

    private func waitForText(_ words: String, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        let found = window.staticTexts.matching(NSPredicate(format: "value CONTAINS[c] %@ OR label CONTAINS[c] %@", words, words)).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 6), message, file: file, line: line)
    }

    private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: window.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testFromALengthToTheBreak() {
        launch()
        waitForText("to your goal", "It doesn't say what's left to the goal")
        shoot("menu-ready")
        click(button("90 minutes"))
        waitForText("Until", "Another length doesn't say when it ends")
        click(button("25 minutes"))
        click(button("Start focus"))
        waitForText("Just started", "The session didn't start")
        XCTAssertFalse(button("Start focus").exists)
        shoot("menu-focusing")

        click(button("Pause"))
        waitForText("Paused", "Pause didn't take")
        click(button("Resume"))
        waitForText("Just started", "Resume didn't take")

        click(button("End now"))
        XCTAssertTrue(button("Go again").waitForExistence(timeout: 6), "End now didn't end it")
        shoot("menu-done")
        click(window.buttons["Take a 5-minute break"].firstMatch)
        waitForText("On a break until", "The break didn't start")
        // The break's own full screen lies over the panel from here on.
        shoot("menu-break")
    }

    func testAnOpenSessionCountsUp() {
        launch()
        click(button("Open-ended"))
        waitForText("counts up", "It doesn't say it has no end")
        click(button("Start focus"))
        waitForText("0:0", "It doesn't count from zero")
        click(button("End now"))
        XCTAssertTrue(button("Go again").waitForExistence(timeout: 6), "End now didn't end it")
    }

    /// What isn't about now is behind the "…", and so is the way back.
    func testEverythingElseIsBehindTheMoreButton() {
        launch()
        let more = window.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "More")).firstMatch
        click(more)
        for title in ["Another length…", "Insights", "Apps & sites", "Quick settings", "Use the earlier menu", "Quit FocusGuard"] {
            XCTAssertTrue(app.menuItems[title].firstMatch.waitForExistence(timeout: 6), "\(title) is missing")
        }
        shoot("menu-more")
        click(app.menuItems["Quick settings"].firstMatch)
        waitForText("Quick settings", "The pane didn't open")
    }

    func testTheEarlierMenuIsStillThere() {
        launch(classic: true)
        waitForText("focused today", "The earlier menu didn't open")
        XCTAssertTrue(button("Use the new menu").waitForExistence(timeout: 6))
    }
}
