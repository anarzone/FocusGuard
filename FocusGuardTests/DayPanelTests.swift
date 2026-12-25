import SwiftUI
import XCTest
@testable import FocusGuard

/// Every line the panel can say, and what it draws them on.
@MainActor
final class DayPanelTests: XCTestCase {
    private let minute: TimeInterval = 60
    private let now = CoachFixture.at(0, 17, 6)

    func testTodayAndWhatsLeftToTheGoal() {
        XCTAssertEqual(DayPanelWords.ready(worked: 256 * minute, goal: 300 * minute), .init(big: "4h 16m", under: "44m to your goal"))
        XCTAssertEqual(DayPanelWords.ready(worked: 256 * minute + 20, goal: 300 * minute).under, "44m to your goal", "Never a minute short")
        XCTAssertEqual(DayPanelWords.ready(worked: 300 * minute, goal: 300 * minute), .init(big: "5h", under: "Goal reached"))
        XCTAssertEqual(DayPanelWords.ready(worked: 0, goal: 300 * minute), .init(big: "0m", under: "5h to your goal"))
    }

    func testASessionSaysHowLongIsLeftAndHowLongItsBeenUnbroken() {
        XCTAssertEqual(DayPanelWords.session(shown: 31 * minute + 12, ran: 14 * minute, unbroken: 28 * minute + 40, paused: false), .init(big: "31:12", under: "28m unbroken"))
        XCTAssertEqual(DayPanelWords.session(shown: 45 * minute, ran: 20, unbroken: nil, paused: false).under, "Just started")
        XCTAssertEqual(DayPanelWords.session(shown: 5 * minute, ran: 40 * minute, unbroken: nil, paused: false).under, "40m into this session",
                       "Back from something: not just started")
        XCTAssertEqual(DayPanelWords.session(shown: 45 * minute, ran: 600, unbroken: 600, paused: true).under, "Paused")
    }

    /// A minute away ends a stretch, so that's what it says, and only then.
    func testDriftingSaysWhatComingBackSaves() {
        XCTAssertEqual(DayPanelWords.drifted(away: 36, unbroken: 28 * minute).under, "Come back within 24 seconds and your 28m still count.")
        XCTAssertEqual(DayPanelWords.drifted(away: 59, unbroken: 28 * minute).under, "Come back within 1 second and your 28m still count.")
        XCTAssertEqual(DayPanelWords.drifted(away: 60, unbroken: 28 * minute).under, "That ended your 28m. Go back to start again.")
        XCTAssertEqual(DayPanelWords.drifted(away: 10, unbroken: nil).under, "Go back to your session.")
        XCTAssertEqual(DayPanelWords.drifted(away: 300, unbroken: 28 * minute, working: "Codex").under, "Codex is still working. Your 28m still count.")
    }

    func testAFinishedSessionAndABreak() {
        XCTAssertEqual(DayPanelWords.done(ran: 45 * minute, worked: 312 * minute, goal: 300 * minute), .init(big: "45m", under: "Goal reached, 5h 12m today"))
        XCTAssertEqual(DayPanelWords.done(ran: 20, worked: 60 * minute, goal: 300 * minute), .init(big: "1m", under: "4h to your goal"))
        XCTAssertEqual(DayPanelWords.rest(left: 4 * minute + 5, until: now).big, "4:05")
    }

    // MARK: - The length

    private func known(_ tries: [(minutes: Int, finished: Int, of: Int)]) -> RidgeKnown {
        var known = RidgeKnown()
        known.lengths = tries.map { RidgeKnown.Length(minutes: $0.minutes, started: $0.of, finished: $0.finished) }
        return known
    }

    private func reason(_ minutes: Int, _ known: RidgeKnown, call: Date? = nil) -> String {
        DayPanelWords.reason(for: minutes, known: known, suggested: known.suggestion(untilCall: call?.timeIntervalSince(now)), call: call, now: now)
    }

    func testTheReasonIsAboutThisUser() {
        let mine = known([(25, 6, 6), (45, 44, 48)]), soon = now.addingTimeInterval(54 * minute)
        XCTAssertEqual(reason(45, mine), "Your usual. You finish it 9 times in 10.")
        XCTAssertEqual(reason(45, mine, call: soon), "Your usual. You finish it 9 times in 10. It fits before \(menuClock(soon)).")
        XCTAssertEqual(reason(90, mine), "Until \(menuClock(now.addingTimeInterval(90 * minute))).")
        XCTAssertEqual(reason(90, mine, call: soon), "That runs past \(menuClock(soon)), when you have something.")
        XCTAssertEqual(reason(0, mine), "No end. It counts up until you stop.")
        XCTAssertEqual(reason(25, known([])), "A short one to start with. It learns what you finish.")
        let nearer = now.addingTimeInterval(30 * minute), next = now.addingTimeInterval(10 * minute)
        XCTAssertEqual(reason(25, mine, call: nearer), "Short, so it ends before \(menuClock(nearer)).")
        XCTAssertEqual(reason(45, mine, call: next), "You have something at \(menuClock(next)). Better after it.")
    }

    func testOddsAreNeverRoundedUpOrGuessed() {
        let mine = known([(25, 4, 4), (45, 53, 57), (50, 39, 40)])
        XCTAssertEqual(DayPanelWords.odds(for: 45, known: mine), "9 in 10")
        XCTAssertEqual(DayPanelWords.odds(for: 50, known: mine), "9 in 10", "39 of 40 isn't 10 in 10")
        XCTAssertEqual(DayPanelWords.odds(for: 25, known: mine), "not yet", "4 tries say nothing")
        XCTAssertEqual(DayPanelWords.odds(for: 0, known: mine), "no end")
    }

    func testFourLengthsWithTheOneItOpenedOnAmongThem() {
        XCTAssertEqual(DayPanelWords.lengths(known: known([(45, 9, 10)]), own: 45), [25, 45, 90, 0])
        XCTAssertEqual(DayPanelWords.lengths(known: known([(120, 9, 10)]), own: 120), [25, 90, 120, 0])
        XCTAssertEqual(DayPanelWords.lengths(known: known([]), own: 25), [25, 50, 90, 0])
        XCTAssertEqual(DayPanelWords.lengths(known: known([(45, 9, 10)]), own: 40), [25, 40, 90, 0], "An experiment's length")
        XCTAssertEqual(DayPanelWords.lengths(known: known([(45, 9, 10)]), own: 25), [25, 45, 90, 0], "Short for a meeting: the usual one stays")
    }

    func testItOpensOnTheUsersHabitOrTheirSetting() {
        func opening(_ known: RidgeKnown, usual: Int, callIn minutes: Double? = nil) -> Int {
            let call = minutes.map { now.addingTimeInterval($0 * minute) }
            return DayPanelWords.opening(suggested: known.suggestion(untilCall: call?.timeIntervalSince(now)), usual: usual, call: call, now: now)
        }
        XCTAssertEqual(opening(known([(45, 9, 10)]), usual: 60), 45)
        XCTAssertEqual(opening(known([]), usual: 50), 50, "Nothing known: the length they set, not 25")
        XCTAssertEqual(opening(known([(45, 9, 10)]), usual: 60, callIn: 30), 25)
        XCTAssertLessThanOrEqual(opening(known([]), usual: 50, callIn: 40), 40)
    }

    func testARecapInOneLine() {
        XCTAssertEqual(DayPanelWords.recap(longest: 28 * minute, focused: 40 * minute, drift: ("x.com", 4 * minute)), "Longest stretch 28m. Most drift: x.com, 4m.")
        XCTAssertEqual(DayPanelWords.recap(longest: 45 * minute, focused: 45 * minute, drift: nil), "Longest stretch 45m. No drift.")
        XCTAssertEqual(DayPanelWords.recap(longest: 50, focused: 12 * minute, drift: ("x.com", 4 * minute)), "12m of work, never a whole minute at a time.")
        XCTAssertEqual(DayPanelWords.recap(longest: 0, focused: 0, drift: nil), "No work was tracked in it.")
    }

    // MARK: - The picture

    private func report(at hour: Double, startHour: Int = 5, pieces: [RidgeInput.Piece] = [], window: ClosedRange<TimeInterval>? = nil) -> RidgeReport {
        let start = CoachFixture.at(0, startHour)
        var input = RidgeInput(day: CoachFixture.at(0, 0), pieces: pieces)
        input.until = hour * 3600
        return RidgeReport(known: RidgeKnown(), usual: [], at: start.addingTimeInterval(hour * 3600), start: start, today: .read(input),
                           startHour: startHour, window: window)
    }

    func testThePictureAlwaysShowsAllOfTodayAndNow() {
        let hour: TimeInterval = 3600
        XCTAssertEqual(report(at: 6).shown(), 3 * hour...13 * hour, "8:00 to 18:00 until the user's own hours are known")
        XCTAssertEqual(report(at: 8, window: 6 * hour...20 * hour).shown(), 6 * hour...20 * hour)
        let early = report(at: 8, pieces: [.init(start: 2 * hour, end: 3 * hour, kind: .work, key: "xcode")], window: 6 * hour...20 * hour)
        XCTAssertEqual(early.shown().lowerBound, 1.5 * hour)
        XCTAssertEqual(report(at: 21, window: 6 * hour...20 * hour).shown(more: hour).upperBound, 22.25 * hour)
        XCTAssertGreaterThan(report(at: 0, startHour: 0).shown().upperBound, 0)
    }

    func testUnbrokenIsOnlyWhatsStillGoing() {
        let work = [RidgeInput.Piece(start: 0, end: 1800, kind: .work, key: "xcode")]
        XCTAssertEqual(report(at: 0.5, pieces: work).unbroken, 1800)
        XCTAssertEqual(report(at: 0.51, pieces: work).unbroken, 1800, "36 seconds later it still is")
        XCTAssertNil(report(at: 0.6, pieces: work).unbroken)
    }

    /// What it says while the user is away has to agree with the rules.
    func testAwayCountsFromTheEndOfTheWorkOrOfTheTool() {
        let work = [RidgeInput.Piece(start: 0, end: 1800, kind: .work, key: "xcode"), .init(start: 1800, end: 1830, kind: .neutral, key: "notes")]
        let read = report(at: 0.52, pieces: work), left = read.start.addingTimeInterval(1830)
        XCTAssertEqual(read.away(since: left, now: left.addingTimeInterval(20), runs: []).seconds, 50, accuracy: 0.1, "Notes counted as away too")
        XCTAssertEqual(read.away(since: left, now: left.addingTimeInterval(20), runs: []).held, 1800)

        let run = RunRecord(start: left.addingTimeInterval(-300), tool: "Codex", project: nil, seconds: 400)
        XCTAssertEqual(read.away(since: left, now: left.addingTimeInterval(130), runs: [run]).seconds, 30, accuracy: 0.1, "From its answer on")
        let later = RunRecord(start: left.addingTimeInterval(5), tool: "Codex", project: nil, seconds: 60)
        XCTAssertEqual(read.away(since: left, now: left.addingTimeInterval(80), runs: [later]).seconds, 110, accuracy: 0.1, "One begun later frees nothing")

        // The work ended long before this session drifted.
        XCTAssertNil(read.away(since: left.addingTimeInterval(3600), now: left.addingTimeInterval(3610), runs: []).held)
        // Read before they left: it can't know when the work ended, so it counts from there.
        let before = report(at: 0.499, pieces: [.init(start: 0, end: 1790, kind: .work, key: "xcode")])
        let gone = before.start.addingTimeInterval(1800)
        XCTAssertEqual(before.away(since: gone, now: gone.addingTimeInterval(20), runs: []).seconds, 20, accuracy: 0.1)
    }

    func testTheSkyFollowsTheHourAndIsDarkInDarkMode() {
        XCTAssertEqual(RidgeSky.at(hour: 11, dark: false), .day)
        XCTAssertEqual(RidgeSky.at(hour: 18, dark: false), .gold)
        XCTAssertEqual(RidgeSky.at(hour: 23, dark: false), .night)
        XCTAssertEqual(RidgeSky.at(hour: 11, dark: true), .night)
    }

    /// Nothing tracked, no days known, or a day longer than any window: it
    /// draws something at every size and never traps.
    func testItDrawsWhateverTheDayLooksLike() throws {
        let long = (0..<24).map { RidgeInput.Piece(start: Double($0) * 3600, end: Double($0) * 3600 + 3000, kind: .work, key: "xcode") }
        for report in [nil, report(at: 0), report(at: 24.9, pieces: long), report(at: 3, pieces: [.init(start: 0, end: 90, kind: .distraction, key: "x.com")])] {
            for preview in [0.0, 1, 180] {
                let view = DaySky(words: .ready(worked: 0, goal: 3600), report: report, now: now, preview: preview, risen: preview / 180)
                XCTAssertNotNil(ImageRenderer(content: view.frame(width: 308)).cgImage)
            }
        }
    }
}
