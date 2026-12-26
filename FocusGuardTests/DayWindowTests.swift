import SwiftUI
import XCTest
@testable import FocusGuard

/// What the window says, when it says it, and what it remembers.
@MainActor
final class DayWindowTests: XCTestCase {
    typealias F = CoachFixture
    private typealias Words = DayWindowWords
    private let minute: TimeInterval = 60, hour: TimeInterval = 3600

    private func day(_ index: Int, worked minutes: Double, longest: Double = 0) -> RidgeDay {
        var pieces: [RidgeInput.Piece] = [], at = 5 * hour, left = minutes
        while left > 0 {
            let long = min(left, longest > 0 ? longest : 30)
            pieces.append(.init(start: at, end: at + long * 60, kind: .work, key: "xcode"))
            at += long * 60 + 600
            left -= long
        }
        return .read(RidgeInput(day: F.at(index, 0), pieces: pieces))
    }

    private func known(days: Int = 10) -> RidgeKnown { .make((0..<days).map { day($0, worked: 300) }) }

    // MARK: - Over the picture

    func testTheTitleNamesTheDay() {
        XCTAssertEqual(Words.title(F.at(3, 0), isToday: true, calendar: F.calendar), "Today, Thursday")
        XCTAssertTrue(Words.title(F.at(2, 0), isToday: false, calendar: F.calendar).contains("Wednesday"))
    }

    func testTheGoalAndTheUsualDay() {
        XCTAssertEqual(Words.goal(worked: 256 * minute + 20, goal: 300 * minute, isToday: true), "44m to your goal.")
        XCTAssertEqual(Words.goal(worked: 256 * minute, goal: 300 * minute, isToday: false), "44m under your goal.")
        XCTAssertEqual(Words.goal(worked: 300 * minute, goal: 300 * minute, isToday: true), "Goal reached.")
        XCTAssertEqual(Words.versus(worked: 100 * minute, usual: 97 * minute, isToday: true, knownDays: 20), "About your usual by now.")
        XCTAssertEqual(Words.versus(worked: 100 * minute, usual: 70 * minute, isToday: true, knownDays: 20), "30m more than usual by now.")
        XCTAssertEqual(Words.versus(worked: 100 * minute, usual: 160 * minute, isToday: false, knownDays: 20), "1h less than your usual day.")
        XCTAssertEqual(Words.versus(worked: 5 * minute, usual: 300 * minute, isToday: false, knownDays: 20), "A day off, so there's nothing to compare.")
        XCTAssertEqual(Words.versus(worked: 0, usual: nil, isToday: true, knownDays: 1), "It has seen 1 working day, so it says little yet.")
        XCTAssertEqual(Words.versus(worked: 0, usual: nil, isToday: true, knownDays: 0), "It gets to know your days as you work.")
    }

    /// Tuesday off isn't five hours missing.
    func testTheWeekIsComparedWithAsManyDaysAsWereWorked() {
        let dates = (7..<14).map { F.at($0, 0) }
        let week = RidgeWeek(dates: dates, days: [dates[0]: day(7, worked: 330), dates[1]: day(8, worked: 0), dates[2]: day(9, worked: 330)],
                             today: dates[3], names: [:])
        let (lead, goals) = Words.week(week, known: known(), now: 10 * hour) { _ in 310 * 60 }
        XCTAssertEqual(lead, "1h more than usual for these days.")
        XCTAssertEqual(goals, "Goal reached on 2 of 2 days.")
        let new = Words.week(week, known: RidgeKnown(), now: 10 * hour) { _ in 310 * 60 }
        XCTAssertEqual(new.0, "Goal reached on 2 of 2 days.")
        XCTAssertEqual(new.1, "")
        let monday = RidgeWeek(dates: dates, days: [dates[0]: day(7, worked: 0)], today: dates[0], names: [:])
        XCTAssertEqual(Words.week(monday, known: known(), now: 60) { _ in 310 * 60 }.0, "No working day yet this week.", "Not 0 of 0")
    }

    // MARK: - Findings

    private func page(_ pieces: [RidgeInput.Piece]) -> RidgePage {
        RidgePage(day: .read(RidgeInput(day: F.at(0, 0), pieces: pieces)), start: F.at(0, 5), end: F.at(1, 5), isToday: true, pieces: pieces, names: [:])
    }
    private func clock(_ seconds: TimeInterval) -> String { "\(Int(seconds / 3600) + 5):\(String(format: "%02d", Int(seconds / 60) % 60))" }

    func testEachFindingSaysItsNumbers() throws {
        var known = known()
        known.question = .init(key: "notion.so", ended: 128, of: 295, back: 100)
        known.leadsOff = .init(found: .init(from: "Slack", to: "x.com", times: 26, of: 112, seconds: 17_000, chance: 0.02),
                               checks: (0..<14).map { .init(day: F.at($0, 0), held: $0 < 10, chance: 0.1) })
        known.bestHours = .init(found: .init(hour: 12, rate: 0.9, overall: 0.79), checks: (0..<14).map { .init(day: F.at($0, 0), held: true, chance: 0.5) })
        let day = page([.init(start: 0, end: 1800, kind: .work, key: "xcode"), .init(start: 1800, end: 1920, kind: .neutral, key: "notion.so"),
                        .init(start: 1920, end: 3000, kind: .work, key: "xcode")])
        func say(_ kind: RidgeFinding.Kind) throws -> Words.Said { try XCTUnwrap(Words.say(kind, page: day, known: known, name: { $0 }, clock: clock)) }

        let question = try say(.question)
        XCTAssertEqual(question.title, "Is notion.so work?")
        XCTAssertEqual(question.text, "It ends 4 in 10 of your stretches and counts as neither work nor a distraction. You're usually back in 1m.")
        XCTAssertEqual(question.marks, [.init(start: 1800, end: 1920)])
        let lead = try say(.leadsOff)
        XCTAssertEqual(lead.title, "Slack leads you to x.com")
        XCTAssertEqual(lead.text, "26 of 112 distractions began right after Slack. By chance it would be 2.")
        XCTAssertEqual(lead.proof, "This was so on 10 of the last 14 days. Chance would manage 1.")
        let best = try say(.bestHours)
        XCTAssertEqual(best.title, "17:00 to 19:00 is your clearest time")
        XCTAssertEqual(best.text, "90% of it is work. Across the day it's 79%.")
        XCTAssertEqual(try say(.longest).title, "30m without a break")
        XCTAssertNil(Words.say(.sat, page: day, known: known, name: { $0 }, clock: clock), "Nothing sat that day")
    }

    func testWhatItKnowsNamesOnlyWhatBeatsChance() {
        let new = Words.known(.make((0..<3).map { day($0, worked: 300) }), name: { $0 }, clock: clock)
        XCTAssertEqual(new.map(\.title), ["Your usual day", "The length you finish", "Your best hours", "What leads you off"])
        XCTAssertEqual(new[0].proof, "3 of 7 working days")
        var plain = known()
        plain.leadsOff = .init(found: .init(from: "Slack", to: "x.com", times: 9, of: 30, seconds: 900, chance: 0.2),
                               checks: (0..<14).map { .init(day: F.at($0, 0), held: $0 % 2 == 0, chance: 0.5) })
        let rows = Words.known(plain, name: { $0 }, clock: clock)
        XCTAssertEqual(rows[0].title, "What leads you off")
        XCTAssertEqual(rows[0].proof, "Nothing stands out from chance.")
    }

    func testThePointersWords() {
        XCTAssertEqual(Words.look(.held(1500, app: "Xcode"), at: "14:20", name: { $0 }), "14:20, 25m in, Xcode")
        XCTAssertEqual(Words.look(.held(1500, app: nil), at: "14:20", name: { $0 }), "14:20, 25m in, a short look away")
        XCTAssertEqual(Words.look(.away(key: "x.com", kind: .distraction, 420), at: "14:20", name: { $0 }), "14:20, away on x.com, 7m")
        XCTAssertEqual(Words.look(.waited(key: "x.com", 900), at: "14:20", name: { $0 }), "14:20, x.com while a tool worked, 15m")
        XCTAssertEqual(Words.look(.away(key: "zoom", kind: .call, 1800), at: "14:20", name: { $0 }), "14:20, in a call, 30m")
    }

    // MARK: - Looking back through the day

    func testTheDayUnwindsToWhereTheSunIs() {
        let whole = page([.init(start: 0, end: 3600, kind: .work, key: "xcode"), .init(start: 7200, end: 9000, kind: .work, key: "figma")])
        let early = whole.cut(at: 1800)
        XCTAssertEqual(early.day.worked, 1800)
        XCTAssertEqual(early.day.trace.heights.count, 30, "Drawn only up to there")
        XCTAssertEqual(early.day.apps, ["xcode": 1800])
        XCTAssertEqual(whole.cut(at: 100 * hour).day.worked, whole.day.worked, "Never past now")
        XCTAssertEqual(whole.cut(at: -5).day.worked, 0)
    }

    /// The window moves by its background, and took the sun's drag with it.
    func testDraggingTheSunDoesntMoveTheWindow() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
        window.isMovableByWindowBackground = true
        var moved: [CGFloat] = [], ended = 0
        window.contentView = NSHostingView(rootView: Circle().frame(width: 60, height: 60)
            .overlay { SidewaysDrag(onDrag: { moved.append($0) }, onEnd: { ended += 1 }) }.frame(width: 400, height: 200))
        window.contentView?.layoutSubtreeIfNeeded()
        let hit = try XCTUnwrap(window.contentView?.hitTest(NSPoint(x: 200, y: 100)))
        XCTAssertFalse(hit.mouseDownCanMoveWindow)
        func event(_ type: NSEvent.EventType, _ x: CGFloat) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 100), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                             context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        hit.mouseDown(with: try event(.leftMouseDown, 200))
        hit.mouseDragged(with: try event(.leftMouseDragged, 150))
        hit.mouseDragged(with: try event(.leftMouseDragged, 230))
        hit.mouseUp(with: try event(.leftMouseUp, 230))
        XCTAssertEqual(moved, [-50, 30])
        XCTAssertEqual(ended, 1)
    }

    // MARK: - Memory

    func testAFindingRestsAfterItWasSaidButNotOnTheSameDay() {
        var memory = RidgeMemory()
        memory.note(.bestHours, on: F.at(5, 0))
        XCTAssertEqual(memory.saidLately(on: F.at(5, 0), calendar: F.calendar), [], "Opening the window again changes nothing")
        XCTAssertEqual(memory.saidLately(on: F.at(6, 0), calendar: F.calendar), [.bestHours])
        XCTAssertEqual(memory.saidLately(on: F.at(8, 0), calendar: F.calendar), [.bestHours])
        XCTAssertEqual(memory.saidLately(on: F.at(9, 0), calendar: F.calendar), [])
    }

    func testAnAnswerKeepsItQuietForAWeekAndLeaveItForGood() throws {
        var memory = RidgeMemory()
        XCTAssertTrue(memory.mayAsk(now: F.at(0, 9)))
        memory.answered("notion.so", leaveIt: true, now: F.at(0, 9))
        XCTAssertFalse(memory.mayAsk(now: F.at(6, 9)))
        XCTAssertTrue(memory.mayAsk(now: F.at(7, 9)))
        XCTAssertEqual(memory.leftAlone, ["notion.so"])
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "ridge-memory-tests"))
        defer { defaults.removePersistentDomain(forName: "ridge-memory-tests") }
        memory.save(defaults)
        XCTAssertEqual(RidgeMemory.load(defaults), memory)
        memory.takeBack(to: RidgeMemory())
        XCTAssertTrue(memory.mayAsk(now: F.at(0, 10)))
        XCTAssertEqual(memory.leftAlone, [])
    }

    /// Taking back Tuesday's answer mustn't undo Monday's quiet, or what was said since.
    func testTakingAnAnswerBackLeavesTheRestAlone() {
        var memory = RidgeMemory()
        memory.answered("notion.so", leaveIt: true, now: F.at(0, 9))
        let before = memory
        memory.answered("figma.com", leaveIt: true, now: F.at(8, 9))
        memory.note(.bestHours, on: F.at(8, 0))
        memory.takeBack(to: before)
        XCTAssertEqual(memory.leftAlone, ["notion.so"])
        XCTAssertFalse(memory.mayAsk(now: F.at(6, 9)))
        XCTAssertEqual(memory.said[RidgeFinding.Kind.bestHours.rawValue], F.at(8, 0))
    }

    func testAnswersThatSatForSecondsAreNoFinding() {
        var day = day(0, worked: 60)
        day.sat = 40
        XCTAssertEqual(RidgeFinding.all(on: day, known: known()).map(\.kind), [.longest], "Nothing is listed that has no words")
        day.sat = 90
        XCTAssertTrue(RidgeFinding.all(on: day, known: known()).contains { $0.kind == .sat })
    }

    /// Three places here; the pages that went are still in the earlier window.
    func testTheWindowHasThreePlaces() {
        XCTAssertEqual(MainTab.allCases.filter(\.isPlace), [.home, .apps, .settings])
        for page in [MainTab.reports, .analyzer, .workLog] { XCTAssertTrue(MainTab.shown.contains(page), "\(page) is gone from the earlier window too") }
    }

    /// What the menu's Insights shows is what opens in the window.
    @MainActor
    func testInsightsOpensTheSameInTheWindow() {
        let model = InsightsMenuModel()
        XCTAssertEqual(model.target, DayTarget())
        model.go(to: F.at(3, 0), today: F.at(8, 0))
        XCTAssertEqual(model.target, DayTarget(day: F.at(3, 0)))
        model.range = .week
        model.stepWeek(-2)
        XCTAssertEqual(model.target, DayTarget(range: .week, back: 2))
    }
}
