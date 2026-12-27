import SwiftData
import XCTest
@testable import FocusGuard

/// The block screen: the session as a climb, its words, and that every way
/// out does its one thing.
@MainActor
final class BlockScreenTests: XCTestCase {
    private typealias Piece = RidgeInput.Piece

    // MARK: - The climb

    private func work(_ from: Double, _ to: Double) -> Piece { Piece(start: from * 60, end: to * 60, kind: .work, key: "") }
    private func away(_ from: Double, _ to: Double) -> Piece { Piece(start: from * 60, end: to * 60, kind: .distraction, key: "") }

    /// 27 of 45 minutes at work, then two away.
    private func plain(left: Double = 27, now: Double = 29, timeLeft: Double? = 16) -> BlockClimb {
        BlockClimb([work(0, left)], left: left * 60, now: now * 60, timeLeft: timeLeft.map { $0 * 60 })
    }

    func testItClimbsWhileTheyWorkAndSlidesWhileTheyreAway() throws {
        let climb = plain(), peak = try XCTUnwrap(climb.peak), last = try XCTUnwrap(climb.heights.last)
        XCTAssertEqual(peak.minutes, 27)
        XCTAssertEqual(peak.at, 27 * 60, accuracy: 40)
        XCTAssertEqual(Double(peak.height), 1 - exp(-27.0 / 36), accuracy: 0.02, "As high as My day draws it")
        XCTAssertLessThan(last, peak.height - 0.1)
        XCTAssertEqual(climb.ahead.first, last, "What's ahead begins where they are")
        XCTAssertGreaterThan(climb.endHeight, last)
    }

    func testTheEndIsWhereTheSessionEnds() {
        let climb = plain()
        XCTAssertEqual(climb.end, 45 * 60)
        XCTAssertTrue(climb.hasEnd)
        XCTAssertEqual(Double(climb.finished.count) * BlockClimb.step, climb.end, accuracy: 2 * BlockClimb.step)
        XCTAssertEqual(climb.finished.max(), climb.finished.last, "The sun stands on the top")
        XCTAssertGreaterThan(climb.across(climb.end), 0.65)
        XCTAssertLessThan(climb.across(climb.end), 0.85)
        XCTAssertGreaterThan(climb.across(0), 0.05)
        XCTAssertGreaterThanOrEqual(climb.across(Double(climb.heights.count + climb.ahead.count) * BlockClimb.step), 1, "No cliff at the right")
    }

    func testASessionWithoutAnEndGoesOnAWhile() {
        let climb = plain(timeLeft: nil)
        XCTAssertFalse(climb.hasEnd)
        XCTAssertEqual(climb.end, (29 + 15) * 60)
        XCTAssertEqual(plain(now: 29.3, timeLeft: nil).window, plain(now: 29.7, timeLeft: nil).window, "Not drawn anew every second")
    }

    func testEarlierTimesAwayStayOnTheShore() {
        let climb = BlockClimb([work(0, 10), away(10, 14), work(14, 26), away(26, 26.5), work(26.5, 30)], left: 30 * 60, now: 32 * 60, timeLeft: 13 * 60)
        XCTAssertEqual(climb.away.map { Int($0.start / 60) }, [10, 30], "Half a minute isn't one")
        XCTAssertEqual(climb.peak?.minutes, 16, "Held since the last time away")
    }

    func testWhatsTrackedAfterTheyLeftIsTimeAway() {
        // The drift's own event is among the session's, and runs on.
        let climb = BlockClimb([work(0, 27), away(27, 29), work(29, 40)], left: 27 * 60, now: 29 * 60, timeLeft: 16 * 60)
        XCTAssertEqual(climb, plain())
    }

    func testAToolAtWorkHoldsTheHeightEarlierButNotNow() throws {
        let run = RidgeInput.Run(start: 10 * 60, seconds: 60 * 60)
        let held = BlockClimb([work(0, 10.1), away(10.1, 14), work(14, 27)], runs: [run], left: 27 * 60, now: 29 * 60, timeLeft: 16 * 60)
        XCTAssertEqual(held.away.count, 1, "Away while a tool worked cost nothing")
        XCTAssertLessThan(try XCTUnwrap(held.heights.last), try XCTUnwrap(held.peak).height - 0.1, "This time does")
    }

    func testTheVeryFirstMomentsDontBreakIt() {
        for climb in [BlockClimb([], left: 0, now: 0, timeLeft: 45 * 60), BlockClimb([], left: 0, now: 3, timeLeft: nil), BlockClimb([], left: 10, now: 5, timeLeft: 0),
                      BlockClimb([work(0, 1)], left: 60, now: 61, timeLeft: 1)] {
            XCTAssertNil(climb.peak)
            XCTAssertLessThan(climb.window.lowerBound, climb.window.upperBound)
            XCTAssertTrue(climb.across(climb.end).isFinite)
            XCTAssertFalse(climb.ahead.isEmpty)
        }
    }

    func testALongSessionStaysOnTheScreen() {
        let climb = BlockClimb([work(0, 200)], left: 200 * 60, now: 202 * 60, timeLeft: 38 * 60)
        XCTAssertGreaterThan(climb.across(climb.end), 0.65)
        XCTAssertLessThan(climb.across(climb.end), 0.92)
        XCTAssertEqual(climb.deep.count, 1)
        XCTAssertLessThanOrEqual(climb.heights.max() ?? 0, 1)
    }

    func testTheSessionsEventsBecomePieces() {
        let start = Date(timeIntervalSince1970: 1_792_800_000)
        func event(_ from: Double, _ to: Double, _ kind: Classification?) -> ActivityEvent {
            let event = ActivityEvent(startedAt: start.addingTimeInterval(from), endedAt: start.addingTimeInterval(to), bundleIdentifier: "a", appName: "A")
            event.classification = kind
            return event
        }
        let pieces = RidgeInput.pieces([event(100, 200, .distraction), event(-20, 100, .focus), event(150, 260, nil), event(260, 260, .focus)], from: start)
        XCTAssertEqual(pieces.map(\.start), [0, 100, 200], "In order, none before the session, none overlapping")
        XCTAssertEqual(pieces.map(\.end), [100, 200, 260])
        XCTAssertEqual(pieces.map(\.kind), [.work, .distraction, .neutral])
    }

    func testTheSitesNameKeepsClearOfTheClock() {
        let room: ClosedRange<CGFloat> = 16...1264, clock: ClosedRange<CGFloat> = 950...1000
        XCTAssertEqual(BlockClimb.labelStart(600, width: 90, clock: clock, room: room), 600)
        XCTAssertEqual(BlockClimb.labelStart(900, width: 90, clock: clock, room: room), 842, "Ends before it")
        XCTAssertEqual(BlockClimb.labelStart(1200, width: 90, clock: nil, room: room), 1174, "Stays on the screen")
        XCTAssertEqual(BlockClimb.labelStart(100, width: 900, clock: clock, room: room), 32)
        XCTAssertEqual(BlockClimb.labelStart(20, width: 1000, clock: clock, room: room), 16)
    }

    // MARK: - Words

    private let ends = Date(timeIntervalSince1970: 1_792_840_000)

    private func words(_ preset: DriftResponse = .standard, into: Int = 27, timeLeft: Double? = 16.3, endsAt: Date? = nil, paused: Bool = true) -> BlockWords {
        BlockWords(place: "x.com", session: "Storefront", preset: preset, into: into, timeLeft: timeLeft.map { $0 * 60 }, endsAt: endsAt, isTabPaused: paused)
    }

    func testBigSaysWhatsLeft() {
        XCTAssertEqual(words().big, "17 min to go")
        XCTAssertEqual(words(timeLeft: 0).big, "1 min to go")
        XCTAssertEqual(words(timeLeft: 72).big, "1h 12m to go")
        XCTAssertEqual(words(timeLeft: nil).big, "27 min so far")
        XCTAssertEqual(words(into: 72, timeLeft: nil).big, "1h 12m so far")
    }

    func testTheLineSaysWhatTheyLeft() {
        XCTAssertEqual(words().line, "You were 27 minutes into Storefront when you went to x.com.")
        XCTAssertEqual(words(into: 1).line, "You'd only just started Storefront when you went to x.com.")
        XCTAssertEqual(words(timeLeft: nil).line, "You were in the middle of Storefront when you went to x.com.")
    }

    func testTheFootSaysWhatHoldsAndUntilWhen() {
        let time = MomentText.time(ends)
        XCTAssertEqual(words(endsAt: ends).foot, "The x.com tab is paused until \(time).")
        XCTAssertEqual(words(timeLeft: nil).foot, "The x.com tab is paused until the session ends.")
        XCTAssertEqual(words(.gentle, paused: false).foot, "Time on x.com counts as time away.")
        XCTAssertEqual(words(.strict, endsAt: ends).foot, "Strict is on: no passes. x.com is back at \(time).")
        XCTAssertEqual(words(.strict).foot, "Strict is on: no passes. x.com is back when the session ends.")
        XCTAssertEqual(BlockWords.end("Storefront", minutes: 28), "End Storefront now? It's saved as 28 minutes.")
        XCTAssertEqual(BlockWords.end("Storefront", minutes: 1), "End Storefront now? It's saved as 1 minute.")
    }

    func testTimeAwayAndLongNames() {
        XCTAssertEqual(BlockWords.away(4), "0:04")
        XCTAssertEqual(BlockWords.away(102), "1:42")
        XCTAssertEqual(BlockWords.away(605), "10:05")
        XCTAssertEqual(BlockWords.short("x.com"), "x.com")
        XCTAssertEqual(BlockWords.short("a-rather-long-subdomain.an-extremely-long-domain-name-example.com"), "a-rather-lon…me-example.com")
    }

    // MARK: - Ways out

    private final class Seen { var log: [String] = []; var message: OverlayMessage? }

    private func screen(_ seen: Seen) -> BlockOverlayController {
        let screen = BlockOverlayController { message in
            seen.log.append("up")
            seen.message = message
            return { seen.log.append($0 == .back ? "climbs away" : "down") }
        }
        screen.onPresent = { _ in seen.log.append("tab paused") }
        screen.onBackToWork = { [weak screen] in seen.log.append("back, up: \(screen?.isPresenting ?? true)") }
        screen.onAllowForSession = { seen.log.append("for work") }
        screen.onOverride = { seen.log.append("pass") }
        screen.onLetThrough = { seen.log.append("let through") }
        screen.onEndSession = { seen.log.append("ended") }
        screen.onStartFocus = { seen.log.append("focus \($0)") }
        screen.onExtraTime = { _ in seen.log.append("extra") }
        return screen
    }

    private func drift(_ policy: OverridePolicy = .standard) -> BlockRequest {
        BlockRequest(appName: "Google Chrome", bundleId: "com.google.Chrome", host: "x.com", reason: .drift(policy))
    }

    func testBackToWorkClimbsAwayAndGoesBackAtOnce() {
        let seen = Seen(), screen = screen(seen)
        screen.present(drift())
        seen.message?.onBackToWork()
        XCTAssertEqual(seen.log, ["up", "tab paused", "climbs away", "back, up: false"], "The app comes back under it, not after it")
        XCTAssertTrue(seen.message?.stage.isGoingBack ?? false)
        XCTAssertTrue(seen.message?.stage.isLeaving ?? false, "Nothing more to press")
        XCTAssertNil(screen.current)
    }

    func testTheOtherWaysOut() {
        for (press, says) in [({ $0.onAllowForSession() }, ["for work", "let through"]), ({ $0.onOverride() }, ["pass", "let through"]),
                              ({ $0.onEndSession() }, ["ended"])] as [((OverlayMessage) -> Void, [String])] {
            let seen = Seen(), screen = screen(seen)
            screen.present(drift())
            if let message = seen.message { press(message) }
            XCTAssertEqual(seen.log, ["up", "tab paused", "down"] + says)
            XCTAssertFalse(seen.message?.stage.isGoingBack ?? true)
            XCTAssertFalse(screen.isPresenting)
        }
    }

    func testALimitsCloseButtonJustCloses() {
        let seen = Seen(), screen = screen(seen)
        screen.present(BlockRequest(appName: "Google Chrome", bundleId: "com.google.Chrome", host: "x.com",
                                    reason: .dailyLimit(LimitBlock(limitID: UUID(), name: "x.com", minutesToday: 30, extraTime: OverridePolicy.standard.extraTime, extraLeft: 1))))
        seen.message?.onBackToWork()
        XCTAssertEqual(seen.log, ["up", "tab paused", "down", "back, up: false"])
        XCTAssertFalse(seen.message?.stage.isGoingBack ?? true)
    }

    func testItComesUpAgainWithNothingLeftOver() {
        let seen = Seen(), screen = screen(seen)
        screen.present(drift(.strict))
        seen.message?.stage.isConfirming = true
        screen.present(drift(.strict))
        XCTAssertEqual(seen.log.filter { $0 == "up" }.count, 1, "Once is enough")
        screen.dismiss()
        screen.dismiss()
        XCTAssertEqual(seen.log.filter { $0 == "down" }.count, 1)
        screen.present(drift(.strict))
        XCTAssertFalse(seen.message?.stage.isConfirming ?? true)
        XCTAssertFalse(seen.message?.stage.isLeaving ?? true)
    }

    func testWithNoDisplayNothingIsUp() {
        let screen = BlockOverlayController { _ in nil }
        screen.present(drift())
        XCTAssertFalse(screen.isPresenting, "It tries again at the next look")
    }

    private func context(_ label: String, into: Double = 27, left: Date = .now) -> BlockContext {
        BlockContext(sessionLabel: label, climb: plain(), elapsed: 0, into: into * 60, timeLeft: nil, endsAt: nil, left: left)
    }

    func testItDoesntChangeWhileItGoes() {
        let stage = BlockStage(), now = Date.now
        XCTAssertNil(stage.look({ _ in nil }, now: now).context)
        XCTAssertEqual(stage.look({ _ in self.context("a") }, now: now).context?.sessionLabel, "a")
        XCTAssertEqual(stage.look({ _ in nil }, now: now).context?.sessionLabel, "a", "The session ended a moment before its screen goes")
        XCTAssertEqual(stage.look({ _ in self.context("b") }, now: now.addingTimeInterval(1)).now, now.addingTimeInterval(1))
        XCTAssertTrue(stage.steady("tab") { true })
        stage.isLeaving = true
        let seen = stage.look({ _ in self.context("c") }, now: now.addingTimeInterval(2))
        XCTAssertEqual(seen.context?.sessionLabel, "b")
        XCTAssertEqual(seen.now, now.addingTimeInterval(1))
        XCTAssertTrue(stage.steady("tab") { false }, "Letting the site through opens its tab again at once")
    }

    func testTheyLeftWhenTheyLeft() {
        let stage = BlockStage(), left = Date.now.addingTimeInterval(-102)
        var asked: [Date?] = []
        _ = stage.look({ asked.append($0); return self.context("a", into: 27, left: left) }, now: .now)
        // The tracker lost count: nobody was at the Mac.
        let later = stage.look({ asked.append($0); return self.context("a", into: 33, left: .now) }, now: .now)
        XCTAssertEqual(asked, [nil, left])
        XCTAssertEqual(later.context?.into, 27 * 60)
    }

    func testTimeOnAPassBelongsToTheSameTimeAway() {
        // Off at minute 27, two minutes let through, blocked again at 31.
        XCTAssertEqual(BlockClimb.left([work(0, 27), away(27, 29), away(29, 31)], streak: 31 * 60), 27 * 60)
        XCTAssertEqual(BlockClimb.left([work(0, 27), away(27, 28.5), away(31, 33)], streak: 33 * 60), 27 * 60, "Two and a half minutes on the block screen before the pass")
        XCTAssertEqual(BlockClimb.left([work(0, 27), away(27, 28.5), away(40, 42)], streak: 42 * 60), 40 * 60, "Nobody was there")
        XCTAssertEqual(BlockClimb.left([work(0, 27), away(27, 28), work(28, 30), away(30, 31)], streak: 30 * 60), 30 * 60, "Back at work in between")
        XCTAssertEqual(BlockClimb.left([work(0, 27), away(27, 40)], streak: 27 * 60), 27 * 60)
        XCTAssertEqual(BlockClimb.left([away(0, 5), work(9, 27)], streak: 27 * 60), 27 * 60)
        XCTAssertEqual(BlockClimb.left([], streak: -3), 0)
    }

    func testAWayOutIsTakenOnce() {
        let seen = Seen(), screen = screen(seen)
        screen.present(BlockRequest(appName: "Google Chrome", bundleId: "com.google.Chrome", host: "x.com",
                                    reason: .dailyLimit(LimitBlock(limitID: UUID(), name: "x.com", minutesToday: 30, extraTime: OverridePolicy.gentle.extraTime, extraLeft: 3))))
        seen.message?.onExtraTime()
        seen.message?.onExtraTime()
        seen.message?.onBackToWork()
        seen.message?.onStartFocus(45)
        XCTAssertEqual(seen.log, ["up", "tab paused", "down", "extra", "let through"], "Return twice while it fades takes one of the day's extras")
    }

    func testTheHillsComeOnce() async throws {
        let seen = Seen(), screen = screen(seen)
        screen.hillsProvider = { [0.1, 0.4, 0.2] }
        screen.present(drift())
        for _ in 0..<50 where seen.message?.stage.hills.isEmpty ?? true { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(seen.message?.stage.hills, [0.1, 0.4, 0.2])
    }
}
