import XCTest
@testable import FocusGuard

/// The full-screen moments' waits, and the daily-limit screen's words.
final class MomentsTests: XCTestCase {
    private let ends = Date(timeIntervalSince1970: 1_792_840_000)

    func test_waits_countFromWhenTheScreenCameUp() {
        let shown = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(MomentText.secondsLeft(wait: 5, shownAt: shown, now: shown), 5)
        XCTAssertEqual(MomentText.secondsLeft(wait: 5, shownAt: shown, now: shown.addingTimeInterval(1.6)), 4)
        XCTAssertEqual(MomentText.secondsLeft(wait: 5, shownAt: shown, now: shown.addingTimeInterval(5)), 0)
        XCTAssertEqual(MomentText.secondsLeft(wait: 10, shownAt: shown, now: shown.addingTimeInterval(60)), 0)
        XCTAssertEqual(MomentText.secondsLeft(wait: 0, shownAt: shown, now: shown), 0, "Gentle lets you through right away")
    }

    func test_eachPolicy_findsItsPreset() {
        for preset in DriftResponse.allCases {
            XCTAssertEqual(MomentText.preset(for: preset.overridePolicy), preset)
        }
    }

    func test_clock() {
        XCTAssertEqual(MomentText.clock(18 * 60 + 24), "18:24")
        XCTAssertEqual(MomentText.clock(65 * 60 + 9), "1:05:09")
        XCTAssertEqual(MomentText.clock(-3), "0:00")
    }

    // MARK: - Daily limit

    private func limit(_ preset: DriftResponse, extraLeft: Int? = nil) -> LimitCopy {
        let extra = preset.overridePolicy.extraTime
        return LimitCopy(name: "youtube.com", preset: preset, minutesADay: 30, extraTime: extra,
                         extraLeft: extraLeft ?? extra.timesPerDay, reopensAt: ends)
    }

    func test_limit_standard_offersOneWaitedExtra() {
        let copy = limit(.standard)
        let time = MomentText.time(ends)
        XCTAssertEqual(copy.headline, "That's your youtube.com time for today.")
        XCTAssertEqual(copy.subtitle, "It opens again tomorrow at \(time). Everything else works as usual.")
        XCTAssertTrue(copy.offersExtraTime)
        XCTAssertEqual(copy.note, "Standard gives one extra 5 minutes a day, after a 5-second wait.")
        XCTAssertEqual(copy.footer, "Standard · youtube.com, 30 minutes a day · resets at \(time) ·")
        XCTAssertEqual(copy.editLink, "Edit limit")
    }

    func test_limit_gentle_countsWhatsLeft() {
        XCTAssertEqual(limit(.gentle, extraLeft: 2).note, "Gentle gives an extra 5 minutes up to 3 times a day. 2 left today.")
    }

    func test_limit_extraUsedUp_offersNone() {
        let copy = limit(.standard, extraLeft: 0)
        XCTAssertFalse(copy.offersExtraTime)
        XCTAssertNil(copy.note)
        XCTAssertTrue(copy.subtitle.hasPrefix("You've had today's extra time."))
    }

    func test_limit_strict_onlyChangesForTomorrow() {
        let copy = limit(.strict)
        XCTAssertFalse(copy.offersExtraTime)
        XCTAssertTrue(copy.subtitle.hasPrefix("Strict is on, so there's no extra time."))
        XCTAssertEqual(copy.note, "Want a different limit? In Strict you can change it for tomorrow.")
        XCTAssertEqual(copy.editLink, "Change for tomorrow")
    }
}
