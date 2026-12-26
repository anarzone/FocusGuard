import XCTest
@testable import FocusGuard

/// The day in one line: at the end of the user's own day, once, whatever the clock says.
@MainActor
final class EveningTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite = ""
    private var said: [EveningWrapUp] = []
    private var until: Date?
    private var reads = 0
    /// Their day starts at 6:00.
    private let start = Calendar.current.date(bySettingHour: 6, minute: 0, second: 0, of: Date(timeIntervalSinceReferenceDate: 820_000_000)) ?? .now
    private var worked = 300.0
    private var knownDays = 10
    private var isDayOff = false
    private var lastPush: Date?
    private var outcome = PushCoordinator.Outcome.shown
    private var withdrawn = 0

    override func setUp() async throws {
        suite = "EveningTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        defaults.set(true, forKey: HabitSettings.eveningWrapUp)
        said = []
        reads = 0
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    private func at(_ hour: Double) -> Date { start.addingTimeInterval((hour - 6) * 3600) }

    /// Work from 12:00, and an hour that ends at half past midnight.
    private func ridge(_ date: Date, minutes: Double, late: Bool = true) -> RidgeDay {
        var pieces: [RidgeInput.Piece] = [.init(start: 6 * 3600, end: 6 * 3600 + minutes * 60, kind: .work, key: "app.Editor")]
        if late { pieces.append(.init(start: 17.5 * 3600, end: 18.5 * 3600, kind: .work, key: "app.Editor")) }
        return .read(RidgeInput(day: Calendar.current.startOfDay(for: date), pieces: pieces))
    }

    private func make(streak: Int = 4) -> EveningCoordinator {
        let evening = EveningCoordinator(defaults: defaults)
        evening.readDay = { [unowned self] now in
            reads += 1
            let day = Int(now.timeIntervalSince(start) / 86_400), from = start.addingTimeInterval(Double(day) * 86_400)
            let known = RidgeKnown(days: (1...max(1, knownDays)).reversed().map { ridge(from.addingTimeInterval(-Double($0) * 86_400), minutes: 200) })
            return RidgeReport(known: known, usual: [], at: now, start: from, today: ridge(from, minutes: worked, late: false), startHour: 6, window: nil)
        }
        evening.readStreak = { _ in streak }
        evening.goal = { _ in 4 * 3600 }
        evening.isDayOff = { [unowned self] _ in isDayOff }
        evening.lastPush = { [unowned self] in lastPush }
        evening.withdraw = { [unowned self] in withdrawn += 1 }
        evening.present = { [unowned self] in
            until = $1
            if outcome == .shown { said.append($0) }
            return outcome
        }
        return evening
    }

    /// Looks every minute, as the app does.
    private func pass(_ from: Double, _ to: Double, _ evening: EveningCoordinator, isFree: Bool = true) async {
        for minute in stride(from: from * 60, to: to * 60, by: 1) {
            evening.tick(now: at(minute / 60), isFree: isFree)
            await evening.looking?.value
        }
    }

    func testItComesBeforeTheirUsualEndAndOnlyOnce() async {
        let evening = make()
        await pass(12, 23.7, evening)
        XCTAssertEqual(said, [], "They usually stop at 0:30, so not before 23:45")
        XCTAssertLessThan(reads, 3, "It doesn't read the day every minute to find out")
        await pass(23.7, 29, evening)
        XCTAssertEqual(said.count, 1, "Midnight changes nothing")
        XCTAssertEqual(said.first?.body(), "Goal reached, 5 days in a row. Longest without a break: 5h.")
        // Restarted that night: still once.
        await pass(24, 25, make())
        XCTAssertEqual(said.count, 1)
        // The next evening it comes again.
        await pass(29, 48.5, evening)
        XCTAssertEqual(said.count, 2)
    }

    func testItWaitsForASessionToEnd() async {
        let evening = make()
        await pass(23.5, 24.5, evening, isFree: false)
        XCTAssertEqual(said, [])
        await pass(24.5, 24.6, evening)
        XCTAssertEqual(said.count, 1)
    }

    /// A shared screen or a call kept it from showing: it comes later, with the numbers of then.
    func testOneThatCouldntShowComesAgainWithNewNumbers() async {
        let evening = make()
        outcome = .waiting
        await pass(23.7, 24, evening)
        XCTAssertEqual(until.map { $0 <= at(24).addingTimeInterval(EveningCoordinator.fresh) }, true, "Out of date after five minutes")
        worked = 320
        outcome = .shown
        await pass(24, 24.5, evening)
        XCTAssertEqual(said.map(\.focusedMinutes), [320])
        // Offered, then a session began before it could show.
        outcome = .waiting
        let other = make()
        defaults.removeObject(forKey: EveningCoordinator.lastDayKey)
        await pass(23.8, 23.82, other)
        await pass(23.82, 23.85, other, isFree: false)
        XCTAssertEqual(withdrawn, 1)
    }

    /// "20m and today's goal is done" and "20m to your goal" five minutes later: once is enough.
    func testNeverRightAfterAPush() async {
        lastPush = at(23.5)
        let evening = make()
        await pass(23.7, 24.45, evening)
        XCTAssertEqual(said, [])
        await pass(24.45, 24.6, evening)
        XCTAssertEqual(said.count, 1)
        let report = RidgeReport(known: RidgeKnown(), usual: [], at: at(23), start: start, today: ridge(start, minutes: 100, late: false), startHour: 6, window: nil)
        func silence(_ hour: Double) -> PushRules.Silence? {
            PushRules.silence(report, goal: 4 * 3600, memory: PushMemory(), isDayOff: false, evening: at(23.75), now: at(hour))
        }
        XCTAssertNil(silence(22.7))
        XCTAssertEqual(silence(22.8), .late, "Nor a push right before it")
    }

    func testADayOffHasNoGoalAndNoStreak() async {
        isDayOff = true
        await pass(23.7, 24, make())
        XCTAssertEqual(said.first?.body(), "Goal reached. Longest without a break: 5h.", "It doesn't make the streak longer")
        XCTAssertEqual(EveningWrapUp(focusedMinutes: 30, goalMinutes: 240, streak: 0, best: nil, tomorrowStart: nil, longest: 1200, isDayOff: true).body(),
                       "Longest without a break: 20m.")
    }

    /// Reading it is all there is to do: that's not letting it go by.
    func testClosingItEveryNightDoesntSwitchItOff() {
        var learning = IslandLearning()
        for night in 0..<30 {
            learning.shown(.wrapUp, now: at(24 + Double(night) * 24))
            learning.passed(.wrapUp, now: at(24 + Double(night) * 24))
            XCTAssertNil(learning.holds(.wrapUp, now: at(24 + Double(night) * 24)))
        }
    }

    func testAShortOrUnknownDayHasNothingToSay() async {
        worked = 10
        await pass(23.5, 28, make())
        XCTAssertEqual(said, [])
        worked = 300
        knownDays = 3
        await pass(23.5, 28, make())
        XCTAssertEqual(said, [], "It doesn't know when their day ends yet")
        defaults.set(false, forKey: HabitSettings.eveningWrapUp)
        knownDays = 10
        await pass(23.5, 28, make())
        XCTAssertEqual(said, [], "Switched off")
    }

    func testWhatItSays() {
        func line(_ minutes: Int, streak: Int = 0, longest: TimeInterval = 58 * 60) -> String {
            EveningWrapUp(focusedMinutes: minutes, goalMinutes: 240, streak: streak, best: nil, tomorrowStart: nil, longest: longest).body()
        }
        XCTAssertEqual(line(300, streak: 1), "Goal reached. Longest without a break: 58m.")
        XCTAssertEqual(line(220), "20m to your goal. Longest without a break: 58m.")
        XCTAssertEqual(line(300, streak: 3, longest: 60), "Goal reached, 3 days in a row.")
    }

    /// The card outlives midnight only when it says so.
    func testItIsntGoneAtMidnight() {
        let presenter = NotificationPresenter(defaults: defaults), arrived = at(23.75)
        let wrapUp = EveningWrapUp(focusedMinutes: 300, goalMinutes: 240, streak: 2, best: nil, tomorrowStart: nil, longest: 3000)
        XCTAssertEqual(IslandRules.expiry(of: presenter.wrapUpMoment(wrapUp, until: at(30)), arrived: arrived), arrived.addingTimeInterval(3 * 3600))
        XCTAssertEqual(IslandRules.expiry(of: presenter.wrapUpMoment(wrapUp), arrived: arrived), at(24))
    }
}
