import AppKit
import XCTest

/// Clicks the new window: a day back and forth, the week, the question, an
/// earlier page and back, and a session from start to end.
final class DayWindowClickTests: XCTestCase {
    private var app: XCUIApplication!
    private var window: XCUIElement { app.windows["FocusGuard"] }

    /// - Parameter fixed: whether the new window is forced by an argument,
    ///   which then can't be switched either.
    private func launch(fixed: Bool = true, extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-FocusGuardUITesting", "-FocusGuardUITestSeed", "month",
                               "-calendarAutostart.enabled", "NO", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            + (fixed ? ["-window.classic", "<false/>"] : []) + extra
        app.launch()
        XCTAssertTrue(window.waitForExistence(timeout: 20), "The window didn't open")
    }

    override func setUp() { continueAfterFailure = false }
    override func tearDown() { app?.terminate() }

    private func button(_ label: String) -> XCUIElement { window.buttons[label].firstMatch }

    private func click(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertTrue(element.waitForExistence(timeout: 8), "\(element) is missing", file: file, line: line)
        let screen = NSScreen.main?.frame.width ?? .greatestFiniteMagnitude
        try XCTSkipIf(element.frame.midX > screen, "\(element.label) is past the edge of this \(Int(screen))-point screen")
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
    }

    private func waitForText(_ words: String, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        // Any kind of element: a headline is a heading, not a static text.
        let found = window.descendants(matching: .any)
            .matching(NSPredicate(format: "value CONTAINS[c] %@ OR label CONTAINS[c] %@", words, words)).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 8), message, file: file, line: line)
    }

    /// What's on the screen, not what macOS says is open: on GitHub's Mac the
    /// window once went black while it still reported every button.
    private func assertIsDrawn(_ message: String, file: StaticString = #filePath, line: UInt = #line) {
        let start = button("Start focus")
        XCTAssertTrue(start.waitForExistence(timeout: 8), "\(message): no Start button", file: file, line: line)
        let isYellow = expectation(for: NSPredicate { _, _ in
            let shot = start.screenshot().image
            guard let bits = shot.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)),
                  let color = bits.colorAt(x: bits.pixelsWide / 6, y: bits.pixelsHigh / 2)?.usingColorSpace(.sRGB) else { return false }
            return color.redComponent > 0.8 && color.greenComponent > 0.6 && color.blueComponent < 0.5
        }, evaluatedWith: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [isYellow], timeout: 6), .completed, "\(message): the window isn't drawn", file: file, line: line)
    }

    private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: window.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testADayBackAndForthAndTheWeek() throws {
        launch()
        waitForText("Today,", "It doesn't open on today")
        waitForText("Where it went", "No list of apps")
        assertIsDrawn("On opening")
        XCTAssertFalse(button("Day after").isEnabled, "Nothing after today")
        try click(button("Day before"))
        waitForText("your usual day.", "An earlier day isn't compared with a usual one")
        try click(button("Day after"))
        waitForText("Today,", "Back on today")
        try click(button("Week"))
        waitForText("Where the week went", "The week didn't open")
        waitForText("What it knows about you", "It doesn't say what it knows")
        assertIsDrawn("In the week")
        shoot("day-window-week")
        try click(button("Day"))
        waitForText("Where it went", "Back on the day")
    }

    /// A result nobody has seen is on the day itself; looked at and dropped, it's gone.
    func testAFairTestsResultIsSeenAndDropped() throws {
        launch(extra: ["-FocusGuardUITestTest", "result", "-plan.debugOverride", "pro"])
        waitForText("Your test is done", "The result isn't on the day")
        shoot("day-window-test-result")
        try click(button("See the result"))
        waitForText("On days", "The result didn't open")
        try click(button("Drop it"))
        XCTAssertTrue(button("See the result").waitForNonExistence(timeout: 6), "It's still there")
    }

    /// Ten days of a test aren't thrown away with one click.
    func testARunningTestIsStoppedOnlyWhenAskedTwice() throws {
        launch(extra: ["-FocusGuardUITestTest", "running", "-plan.debugOverride", "pro"])
        waitForText("Test day", "The running test isn't on the day")
        try click(button("Stop the test"))
        waitForText("won't give a result", "It didn't ask")
        try click(button("Keep testing"))
        waitForText("Test day", "It stopped anyway")
        try click(button("Stop the test"))
        try click(button("Stop it"))
        waitForText("Stopped.", "It didn't say so")
        XCTAssertFalse(button("Stop the test").exists)
    }

    /// The month, a day out of it, and one of its sessions under another name.
    func testTheMonthADayOfItAndItsSession() throws {
        launch()
        try click(button("Month"))
        waitForText("Where the month went", "The month didn't open")
        waitForText("Week by week", "The weeks are missing")
        shoot("day-window-month")
        // The days are buttons named by what they held. The last whole ones are there on any date.
        let days = window.buttons.matching(NSPredicate(format: "label CONTAINS 'focus rate' AND NOT label BEGINSWITH 'Session'"))
        // On the 1st there's only today: the sample's other days are in the month before.
        if !days.element(boundBy: 1).waitForExistence(timeout: 4) { try click(button("Previous month")) }
        XCTAssertTrue(days.firstMatch.waitForExistence(timeout: 6), "The month has no days")
        try click(days.firstMatch)
        waitForText("Where it went", "The day didn't open")
        let session = window.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Session: '")).firstMatch
        for _ in 0..<5 where !session.waitForExistence(timeout: 2) { try click(button("Day after")) }
        try click(session)
        let name = app.popovers.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 6), "The session didn't open")
        shoot("day-window-session")
        name.typeKey("a", modifierFlags: .command)
        name.typeText("Quarterly numbers\r")
        XCTAssertTrue(window.buttons.matching(NSPredicate(format: "label CONTAINS 'Quarterly numbers'")).firstMatch.waitForExistence(timeout: 6), "The new name didn't take")
    }

    func testTheQuestionIsAnsweredAndTakenBack() throws {
        launch()
        waitForText("Is notion.so work?", "It doesn't ask")
        shoot("day-window-question")
        try click(button("It's work"))
        waitForText("notion.so counts as work now", "The answer didn't take")
        try click(button("Undo"))
        waitForText("Is notion.so work?", "Undo didn't bring the question back")
    }

    /// Three places, each one click away; the rest is what's needed now and then.
    func testThreePlacesAndTheRest() throws {
        launch()
        try click(button("Apps & Sites"))
        waitForText("Is Xcode work?", "Apps & Sites didn't open")
        try click(button("My day"))
        waitForText("Where it went", "Back didn't take")
        assertIsDrawn("Back on the day")
        try click(window.menuButtons["More"].firstMatch)
        for title in ["Share the week as a picture…", "Export as CSV…", "Use the earlier window"] {
            XCTAssertTrue(app.menuItems[title].firstMatch.waitForExistence(timeout: 6), "\(title) is missing")
        }
        for title in ["Reports", "Analyzer", "Your week", "The day in numbers"] { XCTAssertFalse(app.menuItems[title].firstMatch.exists, "\(title) is a page again") }
        app.typeKey(.escape, modifierFlags: [])
    }

    /// Started from the week, the session's countdown is what shows.
    func testASessionStartedFromTheWeekShowsItsCountdown() throws {
        launch()
        try click(button("Week"))
        waitForText("Where the week went", "The week didn't open")
        try click(button("Start focus"))
        waitForText("Focusing", "The session didn't start")
        waitForText("Where it went", "It stayed on the week")
        try click(button("End now"))
    }

    /// The simple page, a choice, a detailed page and back.
    func testSettingsAndEveryDetailedPage() throws {
        launch()
        try click(button("Settings"))
        waitForText("When I wander off in a session", "Settings didn't open")
        try click(button("Tell me once"))
        XCTAssertFalse(button("Gentle").exists, "How firmly is only for holding the site")
        try click(button("Hold the site"))
        XCTAssertTrue(button("Gentle").waitForExistence(timeout: 6))
        shoot("settings")
        for pane in ["General", "Sessions", "Blocking", "Daily limits", "Notifications", "Integrations", "Privacy & data", "Pro & licence", "About"] {
            try click(button(pane))
            XCTAssertTrue(button("Back to Settings").waitForExistence(timeout: 6), "\(pane) didn't open")
            try click(button("Back to Settings"))
            waitForText("Everything else", "Back from \(pane) didn't take")
        }
        try click(button("My day"))
        waitForText("Where it went", "Back didn't take")
    }

    func testWhatItWasTaughtCanBeForgotten() throws {
        launch()
        try click(button("It's work"))
        try click(button("Settings"))
        waitForText("notion.so is work", "What was taught isn't listed")
        try click(button("Forget notion.so"))
        waitForText("notion.so is back to how it was", "Forget didn't take")
        try click(button("Undo"))
        waitForText("notion.so is work", "Undo didn't take")
    }

    // MARK: - Apps & Sites

    private func openApps() throws {
        launch()
        try click(button("Apps & Sites"))
        waitForText("Is Xcode work?", "It doesn't ask about the most used one first")
    }

    private func buttonStarting(_ words: String) -> XCUIElement {
        window.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", words)).firstMatch
    }

    func testAppsAreSortedOneAfterTheOtherAndTakenBack() throws {
        try openApps()
        shoot("apps")
        try click(button("It's work"))
        waitForText("Is Figma work?", "The next one didn't come")
        // The keys do the same; the page has them from the start.
        app.typeKey("3", modifierFlags: [])
        waitForText("Figma counts as a distraction now", "The key didn't take")
        waitForText("Is Terminal work?", "The third one didn't come")
        app.typeKey("z", modifierFlags: .command)
        waitForText("Is Figma work?", "⌘Z didn't bring it back")
        app.typeKey("z", modifierFlags: .command)
        waitForText("Is Xcode work?", "A second ⌘Z didn't go further back")
        try click(button("Skip"))
        waitForText("Is Figma work?", "Skip didn't go on")
    }

    func testAnAppIsPickedChangedAndForgotten() throws {
        try openApps()
        try click(buttonStarting("x.com,"))
        waitForText("FocusGuard's own guess", "It doesn't say who decided")
        try click(button("Add a limit"))
        waitForText("resets at midnight", "The limit isn't there")
        try click(button("It's neither"))
        waitForText("You said so.", "The change didn't take")
        try click(button("Forget x.com"))
        waitForText("FocusGuard's own guess", "Forget didn't bring back its own rule")
        shoot("apps-picked")
        try click(button("Close"))
        waitForText("Is Xcode work?", "Closing didn't go back to sorting")
    }

    /// One click in the list, without opening the app first.
    func testARowsColumnSortsItWithOneClick() throws {
        try openApps()
        let columns = window.groups["Slack counts as"].firstMatch
        XCTAssertTrue(columns.waitForExistence(timeout: 6), "Slack's columns are missing")
        try click(columns.buttons["Distraction"].firstMatch)
        waitForText("Slack counts as a distraction now", "The click didn't take")
        waitForText("Is Xcode work?", "The question went away")
        try click(button("My day"))
        waitForText("Where it went", "Back didn't take")
    }

    func testASiteIsAddedFromTheSearchAndItsRuleDeleted() throws {
        try openApps()
        let search = window.textFields.firstMatch
        try click(search)
        // Its "1" is a key of the page, which mustn't take it.
        search.typeText("1example.org")
        waitForText("What is 1example.org to you?", "It doesn't offer to add it")
        // The first is the page's own question; this one is about the site.
        let answers = window.buttons.matching(NSPredicate(format: "label == %@", "It's a distraction"))
        XCTAssertGreaterThan(answers.count, 0)
        let own = answers.allElementsBoundByIndex.min { $0.frame.minX < $1.frame.minX }
        try click(XCTUnwrap(own))
        waitForText("1example.org counts as a distraction now", "It wasn't added")
        try click(button("Rules"))
        try click(button("Delete rule 1example.org"))
        waitForText("The rule for 1example.org is gone", "It wasn't deleted")
        try click(button("Undo"))
        XCTAssertTrue(button("Delete rule 1example.org").waitForExistence(timeout: 6), "Undo didn't bring it back")
    }

    func testTheEarlierWindowAndBack() throws {
        launch(fixed: false)
        try click(window.menuButtons["More"].firstMatch)
        try click(app.menuItems["Use the earlier window"].firstMatch)
        try click(button("Use the new window"))
        waitForText("Where it went", "The new window didn't come back")
    }

    func testASessionFromStartToEnd() throws {
        launch()
        try click(button("25 minutes"))
        try click(button("Start focus"))
        XCTAssertTrue(button("Pause").waitForExistence(timeout: 8), "The session didn't start")
        shoot("day-window-session")
        try click(button("Pause"))
        XCTAssertTrue(button("Resume").waitForExistence(timeout: 6), "Pause didn't take")
        try click(button("Resume"))
        try click(button("End now"))
        XCTAssertTrue(button("Go again").waitForExistence(timeout: 6), "End now didn't end it")
        try click(button("Done"))
        XCTAssertTrue(button("Start focus").waitForExistence(timeout: 6), "Done didn't clear it")
    }
}
