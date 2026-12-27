import XCTest

/// The screens that take over, as they really come: over everything, with the
/// keys. Pictures of them are taken from a copy nobody sees, which has neither.
final class MomentClickTests: ClickTestCase {
    private var app: XCUIApplication!

    private func launch(_ phase: String, _ extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-FocusGuardUITesting", "-FocusGuardUITestPhase", phase, "-window.classic", "<false/>",
                               "-calendarAutostart.enabled", "NO", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + extra
        app.launch()
    }

    override func setUp() { continueAfterFailure = false }
    override func tearDown() { app?.terminate() }

    private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testEscGoesBackToWorkFromTheBlockScreen() {
        launch("block")
        XCTAssertTrue(app.buttons["Back to Xcode"].waitForExistence(timeout: 15), "The block screen didn't come up")
        XCTAssertTrue(app.buttons["2 minutes on x.com"].waitForExistence(timeout: 10), "The pass doesn't open after its wait")
        shoot("block")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.buttons["Back to Xcode"].waitForNonExistence(timeout: 6), "It stays up")
    }

    func testStrictAsksBeforeTheSessionEnds() {
        launch("block", ["-FocusGuardUITestPreset", "strict"])
        XCTAssertTrue(app.buttons["End early"].waitForExistence(timeout: 15), "The block screen didn't come up")
        XCTAssertFalse(app.buttons["2 minutes on x.com"].exists, "Strict has no passes")
        press(app.buttons["End early"])
        XCTAssertTrue(app.buttons["End the session"].waitForExistence(timeout: 6), "It doesn't ask")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.buttons["Back to Xcode"].waitForExistence(timeout: 6), "Esc doesn't keep going")
        press(app.buttons["Back to Xcode"])
        XCTAssertTrue(app.buttons["Back to Xcode"].waitForNonExistence(timeout: 6), "It stays up")
    }

    func testABreakThatIsOverOffersTheNextSession() {
        launch("breakOver")
        XCTAssertTrue(app.buttons["Not now"].waitForExistence(timeout: 15), "The break's end isn't told")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label MATCHES %@", "Start [0-9]+ minutes of focus")).firstMatch.exists)
        shoot("break-over")
        press(app.buttons["5 more minutes"].firstMatch)
        XCTAssertTrue(app.buttons["Hide"].waitForExistence(timeout: 6), "Five more minutes aren't a break again")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.buttons["Hide"].waitForNonExistence(timeout: 6), "It stays up")
    }
}
