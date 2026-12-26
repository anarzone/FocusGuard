import XCTest
@testable import FocusGuard

/// The one push a day: when it comes, what it says, and whether it helps.
@MainActor
final class PushTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 820_000_000)
    private var defaults: UserDefaults!
    private var suite = ""
    private var shown: [PushLine] = []
    private var minutes = 0
    private var logged: [String] = []
    private var report: RidgeReport?

    override func setUp() async throws {
        suite = "PushTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        shown = []
        logged = []
        report = day(worked: 170)
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    // MARK: Made-up days

    private func pieces(_ parts: [(Double, RidgeInput.Kind, String)]) -> [RidgeInput.Piece] {
        var cursor: TimeInterval = 4 * 3600
        return parts.map { minutes, kind, key in
            defer { cursor += minutes * 60 }
            return .init(start: cursor, end: cursor + minutes * 60, kind: kind, key: key)
        }
    }

    /// A day with this much work in one go.
    private func day(worked: Double, back: Int = 0, known: RidgeKnown = RidgeKnown(), window: ClosedRange<TimeInterval>? = nil) -> RidgeReport {
        let date = Calendar.current.startOfDay(for: start.addingTimeInterval(-Double(back) * 86_400))
        let today = RidgeDay.read(RidgeInput(day: date, pieces: worked > 0 ? pieces([(worked, .work, "app.Editor")]) : []))
        return RidgeReport(known: known, usual: [], at: start, start: start.addingTimeInterval(-10 * 3600), today: today, startHour: 6, window: window)
    }

    private func make() -> PushCoordinator {
        let push = PushCoordinator(defaults: defaults)
        push.readDay = { [unowned self] _ in report }
        push.goal = { _ in 4 * 3600 }
        push.isDayOff = { _ in false }
        push.log = { [unowned self] outcome, detail in logged.append([outcome, detail].compactMap { $0 }.joined(separator: ":")) }
        push.present = { [unowned self, unowned push] line, minutes, _ in
            shown.append(line)
            self.minutes = minutes
            push.shown(at: clock)
        }
        return push
    }

    private var clock = Date(timeIntervalSinceReferenceDate: 820_000_000)

    /// Lets `minutes` pass in 5-second looks.
    private func pass(_ minutes: Double, _ push: PushCoordinator, on place: String? = nil, working: Bool = false, elsewhere: Bool = false, tool: Bool = false) async {
        for _ in 0..<Int(minutes * 12) {
            clock += 5
            push.observe(.init(now: clock, place: place, isAtWork: working, isElsewhere: elsewhere, toolWorks: tool))
            await push.considering?.value
        }
    }

    // MARK: When

    func testItSpeaksAfterTenMinutesInARowAndNotAgainThatDay() async {
        let push = make()
        await pass(9.5, push, on: "x.com")
        XCTAssertEqual(shown, [])
        await pass(1, push, on: "x.com")
        XCTAssertEqual(shown.count, 1)
        XCTAssertTrue(shown[0].body.contains("x.com"))
        await pass(40, push, on: "x.com")
        await pass(5, push, working: true)
        await pass(30, push, on: "news.com")
        XCTAssertEqual(shown.count, 1, "Once a day, whatever comes after")
        XCTAssertEqual(logged.last, "silent:alreadyToday")
    }

    /// Two minutes of something else and it starts over; a look of half a minute doesn't count.
    func testOnlyMinutesInARowCount() async {
        let push = make()
        await pass(8, push, on: "x.com")
        await pass(2, push, working: true)
        await pass(8, push, on: "x.com")
        XCTAssertEqual(shown, [])
        await pass(0.5, push)
        await pass(2, push, on: "x.com")
        XCTAssertEqual(shown.count, 1)
    }

    /// In a session, a call or a break other rules hold, and what came before is forgotten.
    func testElsewhereItSaysNothing() async {
        let push = make()
        await pass(20, push, on: "x.com", elsewhere: true)
        await pass(9, push, on: "x.com")
        XCTAssertEqual(shown, [])
        defaults.set(false, forKey: HabitSettings.push)
        await pass(20, push, on: "x.com")
        XCTAssertEqual(shown, [], "Switched off")
    }

    func testWhyItStaysQuiet() {
        let now = start, open = day(worked: 170)
        func why(_ report: RidgeReport, memory: PushMemory = PushMemory(), tool: Bool = false, off: Bool = false) -> PushRules.Silence? {
            PushRules.silence(report, goal: 4 * 3600, memory: memory, toolWorks: tool, isDayOff: off, now: now)
        }
        XCTAssertNil(why(open))
        XCTAssertEqual(why(day(worked: 240)), .goalReached, "Rest is earned")
        XCTAssertEqual(why(open, tool: true), .toolWorks)
        XCTAssertEqual(why(open, off: true), .dayOff)
        XCTAssertEqual(why(day(worked: 170, window: 3600...9 * 3600)), .late, "An hour after they ever work")
        XCTAssertNil(why(day(worked: 170, window: 3600...12 * 3600)))
        var memory = PushMemory()
        memory.rest(from: now.addingTimeInterval(-86_400))
        XCTAssertEqual(why(open, memory: memory), .resting)
    }

    // MARK: What

    func testItSaysWhatIsTrueToday() {
        func line(_ worked: Double, last: PushLine.Kind? = nil, place: String? = "x.com") -> PushLine {
            PushLine.choose(day(worked: worked), goal: 4 * 3600, place: place, last: last, now: start)
        }
        XCTAssertEqual(line(170).title, "1h 10m and today's goal is done.")
        XCTAssertEqual(line(170).body, "You've been on x.com for 10 minutes.")
        XCTAssertEqual(line(170, place: nil).body, "You've been on distractions for 10 minutes.")
        XCTAssertEqual(line(170, last: .nearGoal).title, "You did 2h 50m in one go today.", "Not the same twice in a row")
        XCTAssertEqual(line(20).title, "20m done, 3h 40m to go.")
        XCTAssertEqual(line(20, last: .soFar).title, "20m done, 3h 40m to go.", "Nothing else is true yet")
        XCTAssertEqual(line(0).title, "4h to your goal.")
    }

    /// Two places, neither most of it: neither is named.
    func testAPlaceIsNamedOnlyWhenItWasMostlyThat() {
        var watcher = PushWatcher(), drift: PushWatcher.Drift?
        for second in stride(from: 0.0, through: 620, by: 5) {
            drift = watcher.observe(second < 310 ? "x.com" : "news.com", at: start.addingTimeInterval(second)) ?? drift
        }
        XCTAssertNotNil(drift)
        XCTAssertNil(drift?.place)
        watcher.reset()
        drift = nil
        for second in stride(from: 0.0, through: 620, by: 5) { drift = watcher.observe("", at: start.addingTimeInterval(second)) ?? drift }
        XCTAssertNotNil(drift)
        XCTAssertNil(drift?.place, "A private window has no name")
    }

    // MARK: Whether it helps

    func testBackAtWorkWithinTenMinutesIsWhatCounts() async {
        let push = make()
        await pass(10.5, push, on: "x.com")
        await pass(3, push, on: "x.com")
        await pass(1.5, push, working: true)
        XCTAssertEqual(push.memory.records.map(\.back), [true])
        XCTAssertEqual(logged, ["shown:nearGoal", "back:nearGoal"])
        XCTAssertEqual(PushMemory.load(defaults), push.memory, "It's kept")

        report = day(worked: 170, back: -1)
        clock += 86_400
        await pass(10.5, push, on: "x.com")
        await pass(11, push, on: "x.com")
        XCTAssertEqual(push.memory.records.map(\.back), [true, false])
        XCTAssertEqual(shown.map(\.kind), [.nearGoal, .longest])
    }

    /// No better than saying nothing: it goes quiet for a month, then gets a fresh start.
    func testItGoesQuietWhenItDoesntHelp() async {
        var known = RidgeKnown()
        // Six days with a long drift each; twice they went back by themselves.
        known.days = (20..<26).map { back in
            let date = Calendar.current.startOfDay(for: start.addingTimeInterval(-Double(back) * 86_400))
            return .read(RidgeInput(day: date, pieces: pieces([(30, .work, "app.Editor"), (12, .distraction, "x.com"), (20, back < 22 ? .work : .neutral, "app.Other")])))
        }
        var memory = PushMemory()
        XCTAssertEqual(memory.without(known.days), PushHistory(times: 6, back: 2))
        for index in 0..<8 {
            memory.records.append(.init(day: start.addingTimeInterval(-Double(index + 1) * 86_400), at: start.addingTimeInterval(-Double(index + 1) * 86_400), line: .soFar, back: index < 2))
        }
        XCTAssertFalse(memory.helps(without: PushHistory(times: 6, back: 2)), "2 of 8 against 2 of 6")
        XCTAssertTrue(memory.helps(without: PushHistory(times: 20, back: 2)), "2 of 8 against 2 of 20")
        XCTAssertTrue(memory.helps(without: PushHistory(times: 2, back: 2)), "Too little to hold it against")
        memory.save(defaults)

        let push = make()
        report = day(worked: 170, known: known)
        await pass(10.5, push, on: "x.com")
        XCTAssertEqual(shown, [])
        XCTAssertEqual(logged, ["rests"])
        XCTAssertTrue(PushWords.settings(push.memory, without: PushHistory(), now: clock).contains("rests until"))
        clock += Double(PushRules.restDays + 1) * 86_400
        report = day(worked: 170, back: -PushRules.restDays - 1, known: known)
        await pass(10.5, push, on: "x.com")
        XCTAssertEqual(shown.count, 1, "Judged afresh after the rest")
    }

    /// Kept in step with the rule itself: ten minutes in a row, back within ten.
    func testLongDriftsOfAPastDay() {
        func read(_ parts: [(Double, RidgeInput.Kind, String)]) -> PushHistory { .read(pieces(parts)) }
        XCTAssertEqual(read([(9, .distraction, "x.com"), (20, .work, "e")]), PushHistory(), "Too short")
        XCTAssertEqual(read([(6, .distraction, "x.com"), (0.5, .neutral, "chat"), (5, .distraction, "news.com"), (20, .work, "e")]), PushHistory(times: 1, back: 1))
        XCTAssertEqual(read([(6, .distraction, "x.com"), (2, .work, "e"), (6, .distraction, "x.com")]), PushHistory(), "Not in a row")
        XCTAssertEqual(read([(30, .distraction, "x.com"), (20, .work, "e")]), PushHistory(times: 1, back: 0), "Twenty minutes later")
        XCTAssertEqual(read([(12, .distraction, "x.com"), (0.5, .work, "e"), (30, .neutral, "chat")]), PushHistory(times: 1, back: 0), "Half a minute isn't being back")
    }

    // MARK: Around it

    func testTheOlderCardsGoQuietOnce() {
        defaults.set(true, forKey: HabitSettings.autoStartOffer)
        PushCoordinator.retireOlderCards(defaults)
        XCTAssertFalse(HabitSettings.isOn(HabitSettings.autoStartOffer, defaults))
        defaults.set(true, forKey: HabitSettings.autoStartOffer)
        PushCoordinator.retireOlderCards(defaults)
        XCTAssertTrue(HabitSettings.isOn(HabitSettings.autoStartOffer, defaults), "Switched on again, it stays on")
    }

    func testFourLetGoByAndItPauses() {
        var learning = IslandLearning()
        for index in 0..<4 {
            learning.shown(.push, now: start.addingTimeInterval(Double(index) * 86_400))
            learning.passed(.push, now: start.addingTimeInterval(Double(index) * 86_400))
        }
        XCTAssertNotNil(learning.holds(.push, now: start.addingTimeInterval(4 * 86_400)))
    }
}
