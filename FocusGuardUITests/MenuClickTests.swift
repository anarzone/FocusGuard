import AppKit
import XCTest

/// Clicks the menu's panel from setting a length to the break, with real
/// mouse events, in a window of its own (`UITestMode.opensMenu`).
final class MenuClickTests: ClickTestCase {
    private var app: XCUIApplication!
    private var window: XCUIElement { app.windows["Menu"] }

    private func launch(classic: Bool = false, extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-FocusGuardUITesting", "-FocusGuardUITestMenu", "YES", "-menu.classic", classic ? "<true/>" : "<false/>",
                               "-calendarAutostart.enabled", "NO", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + extra
        app.launch()
        XCTAssertTrue(window.waitForExistence(timeout: 15), "The panel didn't open")
    }

    override func setUp() { continueAfterFailure = false }
    override func tearDown() { app?.terminate() }

    private func button(_ label: String) -> XCUIElement { window.buttons[label].firstMatch }

    private func click(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 6), "\(element) is missing", file: file, line: line)
        press(element)
    }

    private func waitForText(_ words: String, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        // Any kind of element: a headline is a heading, not a static text.
        let found = window.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS[c] %@ OR label CONTAINS[c] %@", words, words)).firstMatch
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
        shoot("menu-break")
        // The break's own full screen lies over the panel, and has the keys.
        XCTAssertTrue(app.buttons["Hide"].waitForExistence(timeout: 6), "The break has no screen")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.buttons["Hide"].waitForNonExistence(timeout: 6), "Esc doesn't hide it")
        waitForText("On a break until", "Hiding the screen ended the break")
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

    /// Insights, apps and quick settings are one click away, as they were in
    /// the earlier menu; the rest is behind the "…".
    func testEveryPaneIsOneClickAway() {
        launch()
        for title in ["Insights", "Apps & sites", "Quick settings"] {
            click(button(title))
            XCTAssertTrue(button("Close \(title)").waitForExistence(timeout: 6), "\(title) didn't open")
            shoot("menu-\(title)")
            click(button(title))
        }
    }

    /// Any day and any week, and back to the day from the week's picture.
    func testTheSameWeekOpensInTheWindow() {
        launch(extra: ["-FocusGuardUITestSeed", "month", "-window.classic", "<false/>"])
        click(button("Insights"))
        click(button("Week"))
        click(button("Previous week"))
        click(button("Open in the window ›"))
        let main = app.windows["FocusGuard"]
        XCTAssertTrue(main.waitForExistence(timeout: 10), "The window didn't open")
        // An earlier week, not this one: there's a way back to it.
        XCTAssertTrue(main.buttons["This week"].firstMatch.waitForExistence(timeout: 10), "It isn't on the week that was open")
    }

    func testInsightsGoThroughDaysAndWeeks() {
        launch(extra: ["-FocusGuardUITestSeed", "month"])
        click(button("Insights"))
        waitForText("Today, ", "It doesn't open on today")
        waitForText("Where it went", "Today's apps are missing")
        shoot("menu-insights-day")
        click(button("Day before"))
        waitForText("your usual day", "It didn't go to the day before")
        click(button("Day after"))
        waitForText("Today, ", "It didn't come back to today")
        click(button("Week"))
        waitForText("This week", "The week didn't open")
        waitForText("last week.", "It isn't compared with the week before")
        shoot("menu-insights-week")
        click(button("Previous week"))
        waitForText("Last week", "It didn't go a week back")
        // The title is there at once, its days a moment later: only then can they be clicked.
        waitForText("the week before", "The earlier week wasn't read")
        // Any day of it, by what its picture says.
        let day = window.buttons.matching(NSPredicate(format: "label CONTAINS 'focus rate'")).firstMatch
        click(day)
        waitForText("usual day", "The day didn't open from the picture")
        shoot("menu-insights-earlier-day")
    }

    /// The Apps pane from the first question to a site added from the search.
    func testAppsAreSortedBesideTheMenu() {
        launch(extra: ["-FocusGuardUITestSeed", "month"])
        click(button("Apps & sites"))
        waitForText("Is Xcode work?", "It doesn't ask about the most used one first")
        shoot("menu-apps")
        app.typeKey("1", modifierFlags: [])
        waitForText("Xcode counts as work now", "The key didn't take")
        // One click in a row, without opening it first.
        let columns = window.groups["x.com counts as"].firstMatch
        click(columns.buttons["Neither"].firstMatch)
        waitForText("x.com counts as neither now", "The row's column didn't take")
        app.typeKey("z", modifierFlags: .command)
        app.typeKey("z", modifierFlags: .command)
        waitForText("Is Xcode work?", "⌘Z twice didn't go back to the start")

        let search = window.textFields.firstMatch
        click(search)
        search.typeText("1fd.example")
        waitForText("What is 1fd.example to you?", "It doesn't offer to add it")
        search.typeKey(.return, modifierFlags: [])
        waitForText("1fd.example counts as a distraction now", "Return didn't add it")
        shoot("menu-apps-added")
    }

    func testEverythingElseIsBehindTheMoreButton() {
        launch()
        click(window.menuButtons["More"].firstMatch)
        for title in ["Another length…", "All settings…", "Use the earlier menu", "Quit FocusGuard"] {
            XCTAssertTrue(app.menuItems[title].firstMatch.waitForExistence(timeout: 6), "\(title) is missing")
        }
        shoot("menu-more")
    }

    func testTheEarlierMenuIsStillThere() {
        launch(classic: true)
        waitForText("focused today", "The earlier menu didn't open")
        XCTAssertTrue(button("Use the new menu").waitForExistence(timeout: 6))
    }
}
