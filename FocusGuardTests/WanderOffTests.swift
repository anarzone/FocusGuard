import SwiftData
import XCTest
@testable import FocusGuard

@MainActor
final class WanderOffTests: XCTestCase {
    private var presenter: EscalationEngineTests.RecordingPresenter!
    private var overlay: EscalationEngineTests.StubOverlay!
    private var engine: EscalationEngine!
    private let start = Date(timeIntervalSince1970: 1_798_000_000)

    override func setUp() async throws {
        try await super.setUp()
        presenter = EscalationEngineTests.RecordingPresenter()
        overlay = EscalationEngineTests.StubOverlay()
        engine = EscalationEngine(presenter: presenter, overlay: overlay)
    }

    /// On `kind` from `from` to `to` seconds in, looked at every 5 seconds.
    private func spend(_ from: TimeInterval, _ to: TimeInterval, on kind: Classification = .distraction) {
        for second in stride(from: from, through: to, by: 5) {
            engine.observe(snapshot: ActivitySnapshot(bundleIdentifier: "com.google.Chrome", appName: "Chrome", windowTitle: nil, url: "https://x.com/home",
                                                      classification: kind, observedAt: start.addingTimeInterval(second)), isInSession: true)
        }
    }

    func testSteppingInIsWhatItAlwaysDid() {
        XCTAssertEqual(engine.wander, .stepIn)
        spend(0, 95)
        XCTAssertEqual(presenter.distractionCalls.count, 1)
        XCTAssertEqual(overlay.presentCount, 1)
    }

    func testLeftAloneNothingComesButTheDriftIsStillThere() {
        engine.wander = .leaveAlone
        spend(0, 900)
        XCTAssertTrue(presenter.distractionCalls.isEmpty)
        XCTAssertEqual(overlay.presentCount, 0)
        XCTAssertEqual(engine.currentStreakStartedAt, start, "The menu still says how long it has been")
        XCTAssertNil(engine.blockDeadline(at: start.addingTimeInterval(20)), "Nothing may say the site is about to be put away")
    }

    func testToldOnceASessionAndNotAgain() {
        engine.wander = .tellOnce
        spend(0, 25)
        XCTAssertTrue(presenter.distractionCalls.isEmpty)
        spend(30, 600)
        XCTAssertEqual(presenter.distractionCalls.count, 1)
        spend(605, 610, on: .focus)
        spend(615, 900)
        XCTAssertEqual(presenter.distractionCalls.count, 1, "Not for the next one either")
        XCTAssertEqual(overlay.presentCount, 0)
        engine.resetForSessionEnd()
        spend(1000, 1040)
        XCTAssertEqual(presenter.distractionCalls.count, 2, "The next session has its own")
    }

    func testTheCardComesWhileGoingBackStillSavesTheStretch() {
        XCTAssertLessThan(WanderOff.tellAfter, RidgeRules.grace)
    }

    func testStrictLeftAloneNeitherBlocksNorShowsADeadline() {
        engine.strictMode = true
        engine.wander = .leaveAlone
        spend(0, 60)
        XCTAssertEqual(overlay.presentCount, 0)
        XCTAssertFalse(engine.stepsIn(at: start))
    }

    /// "Strict after 17:00" was taken on by the user, for a while.
    func testAnExperimentStepsInWhateverTheChoice() {
        engine.wander = .leaveAlone
        engine.presetOverride = { [start] now in now >= start.addingTimeInterval(100) ? .strict : nil }
        spend(0, 95)
        XCTAssertEqual(overlay.presentCount, 0)
        spend(100, 105)
        XCTAssertEqual(overlay.presentCount, 1)
        XCTAssertEqual(engine.presetInForce(at: start.addingTimeInterval(100)), .strict)
        XCTAssertEqual(engine.presetInForce(at: start), .standard)
    }

    /// Strict's wait belongs to its pause screen: on the one card, "It's for
    /// work" has to work at once.
    func testItsForWorkNeedsNoWaitWithoutAPauseScreen() {
        engine.strictMode = true
        XCTAssertEqual(engine.forWorkWait, 10)
        engine.wander = .tellOnce
        XCTAssertEqual(engine.forWorkWait, 0)
    }

    func testTheCoachsRuleIsNamedOnlyWhereItComesFirst() {
        engine.presetOverride = { _ in .strict }
        XCTAssertNil(engine.coachInstead(at: start), "Stepping in anyway, there's nothing to explain")
        engine.wander = .leaveAlone
        XCTAssertEqual(engine.coachInstead(at: start), .strict)
    }

    func testLettingGoTakesTheScreenDown() {
        spend(0, 95)
        XCTAssertTrue(overlay.isPresenting)
        engine.wander = .leaveAlone
        engine.letGo()
        XCTAssertFalse(overlay.isPresenting)
        XCTAssertNil(engine.currentStreakStartedAt)
    }

    func testThePickedPresetIsNilWhenTunedByHand() {
        XCTAssertEqual(engine.picked, .standard)
        engine.blockThreshold = 77
        XCTAssertNil(engine.picked)
        XCTAssertEqual(engine.preset, .standard)
    }

    func testDailyLimitsKeepTheirRules() {
        for wander in WanderOff.allCases {
            engine.wander = wander
            XCTAssertEqual(engine.policy, .standard)
        }
    }

    func testTheChoiceIsKept() {
        let defaults = UserDefaults(suiteName: "WanderOffTests-\(UUID().uuidString)")!
        XCTAssertEqual(WanderOff.load(defaults), .stepIn, "Whoever never chose keeps what they had")
        WanderOff.tellOnce.save(defaults)
        XCTAssertEqual(WanderOff.load(defaults), .tellOnce)
    }

    // MARK: - What it was taught

    func testOnlyWhatTheUserSaidIsListed() throws {
        let schema = Schema([Session.self, ActivityEvent.self, TitleOptOut.self, AppRule.self, DailyLimit.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let context = container.mainContext
        DefaultRules.seedIfNeeded(in: context)
        context.insert(AppRule(pattern: "figma.com", matchKind: .host, classification: .focus, priority: 150))
        XCTAssertEqual(SettingsTaught.items(in: context, memory: RidgeMemory()), [], "Neither FocusGuard's own rules nor smart categories'")

        let classifier = Classifier(context: context)
        XCTAssertNotNil(classifier.sort("notion.so", isSite: true, as: .focus))
        var memory = RidgeMemory()
        memory.leaveAlone("slack.com")
        let items = SettingsTaught.items(in: context, memory: memory)
        XCTAssertEqual(items.map(\.text), ["slack.com stays as it is", "notion.so is work"])
        XCTAssertEqual(items.map(\.isSite), [true, true])
        memory.forget("slack.com")
        XCTAssertEqual(memory.leftAlone, [])
    }
}
