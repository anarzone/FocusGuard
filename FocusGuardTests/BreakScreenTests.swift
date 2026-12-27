import XCTest
@testable import FocusGuard

/// The break's screen: what it says, the day it draws, and that a break that
/// runs out is told once, on the screen or on a card.
@MainActor
final class BreakScreenTests: XCTestCase {
    private let suite = "BreakScreenTests"
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    // MARK: - Words

    private let ends = Date(timeIntervalSince1970: 1_792_840_000)

    func testItSaysWhatStillHoldsYouBack() {
        let time = MomentText.time(ends)
        XCTAssertEqual(BreakCopy.until(ends, .none), "Break until \(time). Nothing is blocked until then.")
        XCTAssertEqual(BreakCopy.until(ends, .limits), "Break until \(time). Only your daily limits still count.", "Limits run on in a break")
        XCTAssertEqual(BreakCopy.until(ends, .never), "Break until \(time).")
    }

    func testAtTheEndItSaysWhereTheDayStands() {
        func day(_ worked: Double, goal: Double?) -> BreakDay {
            var day = BreakDay()
            day.worked = worked * 60
            day.goal = goal.map { $0 * 60 }
            return day
        }
        XCTAssertEqual(BreakCopy.over(nil, next: 45), "Ready for another 45 minutes?")
        XCTAssertEqual(BreakCopy.over(day(0, goal: 300), next: 45), "Ready for another 45 minutes?")
        XCTAssertEqual(BreakCopy.over(day(130, goal: 300), next: 45), "2h 10m of work so far, 2h 50m to your goal.")
        XCTAssertEqual(BreakCopy.over(day(265, goal: 300), next: 45), "4h 25m of work so far. Another 45 minutes gets you to your goal of 5h.")
        XCTAssertEqual(BreakCopy.over(day(255, goal: 300), next: 45), "4h 15m of work so far. Another 45 minutes gets you to your goal of 5h.", "To the minute")
        XCTAssertEqual(BreakCopy.over(day(254, goal: 300), next: 45), "4h 14m of work so far, 46m to your goal.")
        XCTAssertEqual(BreakCopy.over(day(312, goal: 300), next: 45), "5h 12m of work so far. That's past your goal of 5h.")
        XCTAssertEqual(BreakCopy.over(day(300.4, goal: 300), next: 45), "5h of work so far. You've reached your goal.", "Not past it yet")
        XCTAssertEqual(BreakCopy.over(day(130.5, goal: 300), next: 45), "2h 10m of work so far, 2h 50m to your goal.", "Rounded like the menu's")
        XCTAssertEqual(BreakCopy.over(day(60, goal: nil), next: 45), "1h of work so far.", "A day off has no goal")
    }

    func testTipsTakeTurns() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        XCTAssertEqual(BreakCopy.tip(at: start), BreakCopy.tips[0])
        XCTAssertEqual(BreakCopy.tip(at: start.addingTimeInterval(21)), BreakCopy.tips[1])
        XCTAssertEqual(BreakCopy.tip(at: start.addingTimeInterval(20 * Double(BreakCopy.tips.count))), BreakCopy.tips[0])
    }

    // MARK: - The day it draws

    /// 9 hours into the day: work from 6:00 to 8:00, and a session from 8:14 to 8:59.
    private func report() -> RidgeReport {
        let start = Date(timeIntervalSince1970: 1_792_800_000), hour: TimeInterval = 3600
        let today = RidgeDay.read(RidgeInput(day: start, pieces: [
            .init(start: 6 * hour, end: 8 * hour, kind: .work, key: "a"),
            .init(start: 8 * hour, end: 8 * hour + 840, kind: .distraction, key: "b"),
            .init(start: 8 * hour + 840, end: 9 * hour - 60, kind: .work, key: "a"),
        ], until: 9 * hour))
        return RidgeReport(known: RidgeKnown(), usual: [], at: start.addingTimeInterval(9 * hour), start: start, today: today, startHour: 4, window: nil)
    }

    private func session(_ report: RidgeReport) -> (span: DateInterval, running: TimeInterval) {
        (DateInterval(start: report.start.addingTimeInterval(8 * 3600 + 840), duration: 45 * 60), 45 * 60)
    }

    func testNowIsNearTheRightEdgeAndTheMorningIsInView() {
        let day = BreakDay(report(), session: nil, goal: 5 * 3600, isDayOff: false)
        XCTAssertEqual(Double(day.across(9 * 60)), BreakDay.now, accuracy: 0.001)
        XCTAssertGreaterThan(day.across(6 * 60), 0.02, "Half an hour before the first work, or four hours at least")
        XCTAssertLessThan(day.across(6 * 60), 0.3)
        XCTAssertGreaterThanOrEqual(day.window.upperBound - day.window.lowerBound, BreakDay.least)
        XCTAssertNil(day.peak)
    }

    func testTheMountainSlopesDownAcrossTheBreakToTheEdge() throws {
        let day = BreakDay(report(), session: nil, goal: 5 * 3600, isDayOff: false)
        XCTAssertGreaterThanOrEqual(day.across(day.heights.count - 1), 1, "No cliff at now")
        let last = try XCTUnwrap(day.heights.last)
        XCTAssertLessThan(last, day.heights[9 * 60 - 3])
    }

    func testTheSessionsPeakCarriesItsMinutes() throws {
        let report = report(), day = BreakDay(report, session: session(report), goal: 5 * 3600, isDayOff: false)
        let peak = try XCTUnwrap(day.peak)
        XCTAssertEqual(peak.minutes, 45)
        XCTAssertTrue((8 * 60 + 40...9 * 60).contains(peak.minute), "\(peak.minute)")
        XCTAssertEqual(day.deep.count, 2)
    }

    func testAnEmptyDayStillHasAScreen() {
        let start = Date(timeIntervalSince1970: 1_792_800_000)
        let empty = RidgeReport(known: RidgeKnown(), usual: [], at: start.addingTimeInterval(60), start: start, today: RidgeDay(day: start), startHour: 4, window: nil)
        let day = BreakDay(empty, session: (DateInterval(start: start, duration: 30), 30), goal: 3600, isDayOff: false)
        XCTAssertNil(day.peak)
        XCTAssertEqual(day.highest(before: 0.6), 0)
        XCTAssertEqual(Double(day.across(1)), BreakDay.now, accuracy: 0.001)
    }

    func testMountainsStayBelowTheWords() {
        let layout = MomentLayout(size: CGSize(width: 1280, height: 800))
        XCTAssertEqual(layout.lift(under: 280, height: 0.4), 1, "Low ones aren't touched")
        let lift = layout.lift(under: 280, height: 0.95)
        XCTAssertLessThan(lift, 1)
        XCTAssertGreaterThan(layout.horizon - 0.95 * layout.rise * lift, 280)
        XCTAssertGreaterThanOrEqual(layout.lift(under: 590, height: 1), 0.25, "Never flat")
        XCTAssertEqual(layout.lift(under: 0, height: 1), 1, "Words not measured yet")
    }

    // MARK: - The sun

    /// Whether anything of the sun shows above the mountains and the water.
    private func shows(_ day: BreakDay, _ layout: MomentLayout, _ lift: CGFloat, at center: CGPoint) -> Bool {
        let radius = layout.sunRadius * 1.1
        return stride(from: -radius, through: radius, by: 2).contains { dx in
            let edge = layout.horizon - CGFloat(day.height(at: (center.x + dx) / layout.size.width)) * layout.rise * lift
            return center.y - (radius * radius - dx * dx).squareRoot() < edge - 3
        }
    }

    func testTheSunIsGoneWhenTheBreakIsAndNotBefore() {
        let screens = [CGSize(width: 1280, height: 800), CGSize(width: 1024, height: 674), CGSize(width: 3440, height: 1400)]
        var days = [BreakDay(), BreakDay(report(), session: nil, goal: 3600, isDayOff: false)]
        // Mountains right where it goes down.
        var full = days[1]
        full.heights = full.heights.map { _ in 0.8 }
        days.append(full)
        var jagged = days[1]
        jagged.heights = jagged.heights.indices.map { $0 % 40 < 30 ? Float($0 % 40) / 40 : 0.1 }
        days.append(jagged)
        for (index, day) in days.enumerated() {
            for size in screens {
                let layout = MomentLayout(size: size)
                for lift in [1, 0.6] as [CGFloat] {
                    let sunset = BreakSunset(day, layout: layout, lift: lift)
                    XCTAssertFalse(shows(day, layout, lift, at: sunset.at(1)), "Day \(index), \(size), \(lift): still there at the end")
                    XCTAssertTrue(shows(day, layout, lift, at: sunset.at(0.93)), "Day \(index), \(size), \(lift): gone too early")
                    XCTAssertTrue(shows(day, layout, lift, at: sunset.at(0)))
                }
            }
        }
    }

    func testTheSunNeverComesNearTheWords() {
        for size in [CGSize(width: 1024, height: 674), CGSize(width: 1280, height: 775), CGSize(width: 3440, height: 1400)] {
            let layout = MomentLayout(size: size)
            for day in [BreakDay(), BreakDay(report(), session: nil, goal: 3600, isDayOff: false)] {
                for lift in [0.4, 0.7, 1] as [CGFloat] {
                    XCTAssertGreaterThanOrEqual(BreakSunset(day, layout: layout, lift: lift).from.x - layout.sunRadius * 1.35, BreakSunset.wordsEnd(layout))
                }
            }
            XCTAssertGreaterThan(BreakSunset.wordsEnd(layout) - layout.edge, 420, "Room for the words")
        }
    }

    func testTheSunGoesDownAndNeverBackUp() {
        let sunset = BreakSunset(BreakDay(report(), session: nil, goal: 3600, isDayOff: false), layout: MomentLayout(size: CGSize(width: 1280, height: 800)), lift: 1)
        let heights = stride(from: 0, through: 1, by: 0.05).map { sunset.at($0).y }
        XCTAssertEqual(heights, heights.sorted())
        XCTAssertLessThan(sunset.clear, sunset.to.y)
    }

    // MARK: - The end is told once

    private struct Rig {
        let screen: BreakOverlayController
        let breaks: BreakManager
        /// What the user would see: "up", "down", "card", and which break it asked for.
        let seen: Seen

        final class Seen { var log: [String] = []; var view: BreakOverlayView? }
    }

    /// Wired as AppState does it.
    private func rig() -> Rig {
        let seen = Rig.Seen(), breaks = BreakManager(defaults: defaults)
        let screen = BreakOverlayController { view in
            seen.log.append("up")
            seen.view = view
            return { seen.log.append("down") }
        }
        screen.onSkip = { breaks.skip() }
        screen.onExtend = { breaks.extend(byMinutes: $0) }
        screen.onAnotherBreak = { minutes in
            seen.log.append("another \(minutes)")
            breaks.startBreak(durationMinutes: minutes)
            screen.present(breakManager: breaks)
        }
        screen.onStartFocus = { seen.log.append("focus \($0)") }
        screen.onOfferEnded = { seen.log.append("cards may show") }
        breaks.onBreakCompleted = { if !screen.breakRanOut() { seen.log.append("card") } }
        breaks.onBreakEnded = { if !screen.isOffering { screen.dismiss() } }
        return Rig(screen: screen, breaks: breaks, seen: seen)
    }

    private func begin(_ rig: Rig) {
        rig.breaks.startBreak(durationMinutes: 5)
        rig.screen.present(breakManager: rig.breaks)
    }

    private func runOut(_ rig: Rig) { rig.breaks.checkExpiration(now: .now.addingTimeInterval(3 * 3600)) }

    func testABreakThatEndsOnItsScreenShowsNoCard() {
        let rig = rig()
        begin(rig)
        runOut(rig)
        XCTAssertEqual(rig.seen.log, ["up"], "Still up, and no card")
        XCTAssertTrue(rig.screen.isOffering)
        rig.seen.view?.onClose()
        XCTAssertEqual(rig.seen.log, ["up", "down", "cards may show"])
        XCTAssertFalse(rig.screen.isPresenting)
    }

    func testAHiddenBreakEndsWithTheCard() {
        let rig = rig()
        begin(rig)
        rig.seen.view?.onClose()
        XCTAssertTrue(rig.breaks.isOnBreak, "Hidden, not over")
        runOut(rig)
        XCTAssertEqual(rig.seen.log, ["up", "down", "card"])
    }

    func testEndingItEarlyTakesTheScreenAwayAndOffersNothing() {
        let rig = rig()
        begin(rig)
        rig.seen.view?.onSkip()
        XCTAssertEqual(rig.seen.log, ["up", "down"])
        XCTAssertFalse(rig.breaks.isOnBreak)
        XCTAssertFalse(rig.screen.isOffering)
    }

    func testTheClockStaysWhileTheScreenGoes() {
        let stage = BreakStage(), first = BreakState(startedAt: .now, plannedDuration: 300), second = BreakState(startedAt: .now, plannedDuration: 600)
        XCTAssertNil(stage.look(nil))
        XCTAssertEqual(stage.look(first), first)
        XCTAssertEqual(stage.look(nil), first)
        XCTAssertEqual(stage.look(second), second)
    }

    func testFiveMoreDuringItMakesItLonger() {
        let rig = rig()
        begin(rig)
        rig.seen.view?.onMore()
        XCTAssertEqual(rig.breaks.current?.plannedDuration, 600)
        XCTAssertEqual(rig.seen.log, ["up"])
    }

    func testFiveMoreAfterItIsANewBreakOnTheSameScreen() {
        let rig = rig()
        begin(rig)
        runOut(rig)
        rig.seen.view?.onMore()
        XCTAssertEqual(rig.seen.log, ["up", "another 5"], "Never taken down in between")
        XCTAssertEqual(rig.breaks.current?.plannedDuration, 300)
        XCTAssertFalse(rig.screen.isOffering)
        runOut(rig)
        XCTAssertTrue(rig.screen.isOffering, "And that one ends the same way")
        XCTAssertFalse(rig.seen.log.contains("card"))
    }

    func testStartBeginsTheUsualLengthAndTakesTheScreenAway() {
        let rig = rig()
        rig.screen.nextMinutes = { 25 }
        begin(rig)
        runOut(rig)
        rig.seen.view?.onStart()
        XCTAssertEqual(rig.seen.log, ["up", "focus 25", "down", "cards may show"])
    }

    func testASessionStartedElsewhereEndsTheOffer() {
        let rig = rig()
        begin(rig)
        rig.screen.endOffer()
        XCTAssertTrue(rig.screen.isPresenting, "A running break isn't an offer")
        runOut(rig)
        rig.screen.endOffer()
        XCTAssertFalse(rig.screen.isPresenting)
        rig.screen.endOffer()
        XCTAssertEqual(rig.seen.log.filter { $0 == "down" }.count, 1)
    }

    /// ⌘H would leave neither the screen nor the card.
    func testItCantBeHiddenBehindTheAppsBack() {
        let window = MomentWindow(covering: NSRect(x: 0, y: 0, width: 100, height: 100), level: .normal, behavior: [])
        XCTAssertFalse(window.canHide)
        window.close()
    }

    func testWithNoScreenToCoverTheCardComes() {
        let breaks = BreakManager(defaults: defaults), screen = BreakOverlayController { _ in nil }
        breaks.startBreak(durationMinutes: 5)
        screen.present(breakManager: breaks)
        XCTAssertFalse(screen.isPresenting)
        XCTAssertFalse(screen.breakRanOut())
    }

    func testTheDayIsReadAgainAtTheEnd() async throws {
        let rig = rig()
        var reads = 0
        rig.screen.readDay = {
            reads += 1
            var day = BreakDay()
            day.worked = Double(reads) * 3600
            return day
        }
        begin(rig)
        for _ in 0..<50 where rig.screen.stage.day == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(rig.screen.stage.day?.worked, 3600)
        runOut(rig)
        for _ in 0..<50 where rig.screen.stage.day?.worked != 7200 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(rig.screen.stage.day?.worked, 7200)
    }
}
