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
    /// What's going on once the day has been read. Nil: still the same.
    private var current: PushCoordinator.Moment?
    private var outcome = PushCoordinator.Outcome.shown
    private var withdrawn = 0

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
        push.currentMoment = { [unowned self] in current }
        push.withdraw = { [unowned self] in withdrawn += 1 }
        push.present = { [unowned self] line, _, minutes, _ in
            guard outcome == .shown else { return outcome }
            shown.append(line)
            self.minutes = minutes
            return .shown
        }
        return push
    }

    private var clock = Date(timeIntervalSinceReferenceDate: 820_000_000)

    /// Lets `minutes` pass in 5-second looks.
    private func pass(_ minutes: Double, _ push: PushCoordinator, on place: String? = nil, working: Bool = false, elsewhere: Bool = false, tool: Bool = false, present: Bool = true) async {
        for _ in 0..<Int(minutes * 12) {
            clock += 5
            push.observe(.init(now: clock, place: place, isAtWork: working, isElsewhere: elsewhere, toolWorks: tool, isPresent: present))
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
        func why(_ report: RidgeReport, memory: PushMemory = PushMemory(), off: Bool = false) -> PushRules.Silence? {
            PushRules.silence(report, goal: 4 * 3600, memory: memory, isDayOff: off, now: now)
        }
        XCTAssertNil(why(open))
        XCTAssertEqual(why(day(worked: 240)), .goalReached, "Rest is earned")
        XCTAssertEqual(why(open, off: true), .dayOff)
        XCTAssertEqual(why(day(worked: 170, window: 3600...9 * 3600)), .late, "An hour after they ever work")
        XCTAssertNil(why(day(worked: 170, window: 3600...12 * 3600)))
        var memory = PushMemory()
        memory.rest(.noHelp, from: now.addingTimeInterval(-86_400))
        XCTAssertEqual(why(open, memory: memory), .resting)
    }

    // MARK: What

    func testItSaysWhatIsTrueToday() {
        func line(_ worked: Double, last: PushLine.Kind? = nil, place: String? = "x.com") -> PushLine {
            PushLine.choose(day(worked: worked), goal: 4 * 3600, drift: .init(minutes: 12, place: place), last: last, now: start)
        }
        XCTAssertEqual(line(170).title, "1h 10m and today's goal is done.")
        XCTAssertEqual(line(170).body, "You've been on x.com for 12 minutes.")
        XCTAssertEqual(line(170, place: nil).body, "You've been on distractions for 12 minutes.")
        XCTAssertEqual(line(170, last: .nearGoal).title, "You did 2h 50m in one go today.", "Not the same twice in a row")
        XCTAssertEqual(line(20).title, "20m done, 3h 40m to go.")
        XCTAssertEqual(line(20, last: .soFar).title, "20m done, 3h 40m to go.", "Nothing else is true yet")
        XCTAssertEqual(line(0).title, "4h to your goal.")
    }

    /// "On x.com for 10 minutes" has to be so: not when some of it was elsewhere, nor when something else is in front.
    func testAPlaceIsNamedOnlyWhenItWasAllThere() {
        func drift(_ place: (Double) -> String) -> PushWatcher.Drift? {
            var watcher = PushWatcher(), drift: PushWatcher.Drift?
            for second in stride(from: 0.0, through: 620, by: 5) { drift = watcher.observe(place(second), at: start.addingTimeInterval(second)) ?? drift }
            return drift
        }
        XCTAssertEqual(drift { _ in "x.com" }, .init(minutes: 10, place: "x.com"))
        XCTAssertEqual(drift { $0 < 390 ? "x.com" : "news.com" }, .init(minutes: 10, place: nil), "6.5 minutes of it")
        XCTAssertEqual(drift { $0 < 610 ? "x.com" : "news.com" }, .init(minutes: 10, place: nil), "It isn't there any more")
        XCTAssertEqual(drift { _ in "" }, .init(minutes: 10, place: nil), "A private window has no name")
    }

    // MARK: The moment has to be right

    /// A tool still working, or nobody there: it waits, and comes while the drift goes on.
    func testWhatStandsInTheWayOnlyPutsItOff() async {
        let push = make()
        await pass(12, push, on: "x.com", tool: true)
        await pass(1, push, on: "x.com", present: false)
        XCTAssertEqual(shown, [])
        await pass(1, push, on: "x.com")
        XCTAssertEqual(shown.map(\.body), ["You've been on x.com for 13 minutes."])
    }

    /// Another card was just there: this one waits five minutes, rather than the whole drift being lost.
    func testAnotherCardJustBeforeIt() async {
        let push = make()
        outcome = .tooSoon
        await pass(11, push, on: "x.com")
        outcome = .shown
        await pass(3, push, on: "x.com")
        XCTAssertEqual(shown, [])
        await pass(2, push, on: "x.com")
        XCTAssertEqual(shown.count, 1)
        XCTAssertEqual(push.memory.records.count, 1)
    }

    /// Behind a shared screen the whole time it could wait: the drift goes on, and so does its chance.
    func testOneThatNeverCameUpGetsAnotherChance() async {
        let push = make()
        outcome = .waiting
        await pass(11, push, on: "x.com")
        XCTAssertTrue(push.memory.records.isEmpty)
        outcome = .shown
        await pass(5, push, on: "x.com")
        XCTAssertEqual(shown.map(\.body), ["You've been on x.com for 15 minutes."])
        await pass(20, push, on: "x.com")
        XCTAssertEqual(shown.count, 1)
    }

    func testAMomentThatChangedWhileItRead() async {
        let push = make()
        current = .init(now: clock, place: "x.com", isElsewhere: true)
        await pass(11, push, on: "x.com")
        current = .init(now: clock, place: nil, isAtWork: true)
        await pass(3, push, on: "x.com")
        XCTAssertEqual(shown, [], "A session began, or they went back to work")
    }

    /// Waiting behind a shared screen, or up: back at work, it goes away by itself.
    func testItGoesOnceTheyreBackAtIt() async {
        let push = make()
        outcome = .waiting
        await pass(10.5, push, on: "x.com")
        await pass(0.2, push, working: true)
        XCTAssertEqual(withdrawn, 1)
        push.shown(at: clock)
        XCTAssertTrue(push.memory.records.isEmpty, "It never came up, so the day still has its card")
    }

    func testOneADayInAnyTimeZone() {
        var memory = PushMemory()
        let today = day(worked: 170)
        memory.records = [.init(day: HabitFormat.dayKey(today.today.day), at: start, line: .soFar)]
        XCTAssertEqual(PushRules.silence(today, goal: 4 * 3600, memory: memory, isDayOff: false, now: start), .alreadyToday)
        XCTAssertFalse(memory.records[0].day.isEmpty)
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

    /// A sleeping Mac, or six glances, is no work. It used to count as being back.
    func testOnlyTimeReallyWorkedCounts() async {
        let push = make()
        await pass(10.5, push, on: "x.com")
        clock += 180
        push.observe(.init(now: clock, isAtWork: true))
        XCTAssertNil(push.memory.records[0].back)
        for _ in 0..<6 {
            clock += 9
            push.observe(.init(now: clock, place: "x.com"))
            clock += 1
            push.observe(.init(now: clock, isAtWork: true))
        }
        XCTAssertNil(push.memory.records[0].back)
        clock += 11 * 3600
        push.observe(.init(now: clock, isAtWork: true))
        XCTAssertEqual(push.memory.records[0].back, false, "Work the next morning isn't within ten minutes")
    }

    private func records(_ back: [Bool], used: Bool = true) -> [PushMemory.Record] {
        back.enumerated().map { .init(day: "day\($0.offset)", at: start.addingTimeInterval(Double($0.offset - 30) * 86_400), line: .soFar, used: used, back: $0.element) }
    }

    func testWhenItShouldRest() {
        func rest(_ back: [Bool], used: Bool = true, before: PushTally?) -> PushMemory.Rest? {
            PushMemory(records: records(back, used: used), before: before).needsRest
        }
        let two = [true, true] + [Bool](repeating: false, count: 6)
        XCTAssertEqual(rest(two, before: PushTally(times: 6, back: 2)), .noHelp, "2 of 8 against 2 of 6")
        XCTAssertNil(rest(two, before: PushTally(times: 20, back: 2)), "2 of 8 against 2 of 20")
        XCTAssertNil(rest(two, before: PushTally(times: 3, back: 3)), "Too little to hold it against")
        XCTAssertNil(rest(two, before: nil))
        XCTAssertEqual(rest([true, false, false, false, false], used: false, before: nil), .letGo, "Four in a row")
        XCTAssertNil(rest([false, false, true, false, false], used: false, before: nil))
    }

    func testItRestsAndThenGetsAFreshStart() async {
        var memory = PushMemory(records: records([true] + [Bool](repeating: false, count: 6)), before: PushTally(times: 6, back: 2))
        memory.save(defaults)
        let push = make()
        await pass(10.5, push, on: "x.com")
        await pass(11, push, on: "x.com")
        XCTAssertEqual(logged.suffix(2), ["notBack:nearGoal", "rests:noHelp"])
        XCTAssertTrue(PushWords.settings(push.memory, quietInCalls: true, now: clock).contains("rests until"))
        report = day(worked: 170, back: -5)
        clock += 5 * 86_400
        await pass(10.5, push, on: "x.com")
        XCTAssertEqual(shown.count, 1)
        clock += Double(PushRules.restDays) * 86_400
        report = day(worked: 170, back: -PushRules.restDays - 5)
        await pass(10.5, push, on: "x.com")
        XCTAssertEqual(shown.count, 2)
        memory = push.memory
        XCTAssertNil(memory.needsRest, "Judged afresh")
    }

    /// Read once, at the first card. Later days only hold what it kept quiet about.
    func testWhatItHasToBeatIsReadOnce() async {
        let push = make()
        var ends: [Date] = []
        // Quit in the middle of the first read: nothing came of it.
        push.readBefore = {
            ends.append($0)
            return ends.count == 1 ? nil : PushTally(times: 16, back: 3)
        }
        for index in 0..<3 {
            report = day(worked: 170, back: -index)
            await pass(10.5, push, on: "x.com")
            await Task.yield()
            clock += 86_400
        }
        XCTAssertEqual(shown.count, 3)
        XCTAssertEqual(push.memory.before, PushTally(times: 16, back: 3))
        XCTAssertEqual(ends, [push.memory.records[0].at, push.memory.records[0].at], "Always up to the first card, and not again once it's known")
    }

    /// The past by the push's own rules: ten minutes in a row, no tool working, back within ten.
    func testLongDriftsOfAPastDay() {
        func read(_ parts: [(Double, RidgeInput.Kind, String)], runs: [RidgeInput.Run] = []) -> [Bool] { PushDrift.read(pieces(parts), runs: runs).map(\.isBack) }
        let first: TimeInterval = 4 * 3600
        XCTAssertEqual(read([(9, .distraction, "x.com"), (20, .work, "e")]), [], "Too short")
        XCTAssertEqual(read([(6, .distraction, "x.com"), (0.5, .neutral, "chat"), (5, .distraction, "news.com"), (20, .work, "e")]), [true])
        XCTAssertEqual(read([(6, .distraction, "x.com"), (2, .work, "e"), (6, .distraction, "x.com")]), [], "Not in a row")
        XCTAssertEqual(read([(30, .distraction, "x.com"), (20, .work, "e")]), [false], "Twenty minutes later")
        XCTAssertEqual(read([(12, .distraction, "x.com"), (0.5, .work, "e"), (30, .neutral, "chat")]), [false], "Half a minute isn't being back")
        XCTAssertEqual(read([(12, .distraction, "x.com"), (20, .work, "e")], runs: [.init(start: first, seconds: 1800)]), [], "A tool worked all along")
        XCTAssertEqual(read([(30, .distraction, "x.com"), (20, .work, "e")], runs: [.init(start: first, seconds: 1500)]), [true], "From when the tool was done")
    }

    /// Only what the push itself would have met: the first of a day, with the goal open, within their hours.
    func testTheTallyCountsWhatThePushWouldHaveMet() {
        var tally = PushTally()
        func drift(_ hour: Double, worked: Double, back: Bool) -> PushDrift { .init(at: hour * 3600, worked: worked * 3600, isBack: back) }
        tally.add([drift(8, worked: 2, back: true), drift(10, worked: 3, back: false)], goal: 4 * 3600, until: 18 * 3600)
        tally.add([drift(14, worked: 5, back: false)], goal: 4 * 3600, until: 18 * 3600)
        tally.add([drift(19, worked: 1, back: false)], goal: 4 * 3600, until: 18 * 3600)
        XCTAssertEqual(tally, PushTally(times: 1, back: 1))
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
}
