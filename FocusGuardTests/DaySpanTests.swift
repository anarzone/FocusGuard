import SwiftData
import XCTest
@testable import FocusGuard

/// My day's months and weeks, by the user's own days, and what's said of them.
@MainActor
final class DaySpanTests: XCTestCase {
    private var container: ModelContainer!
    private var stats: StatsStore!
    private var context: ModelContext { container.mainContext }
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .current
        calendar.firstWeekday = 2
        return calendar
    }

    override func setUp() async throws {
        let schema = Schema([Session.self, ActivityEvent.self, TitleOptOut.self, AppRule.self])
        container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        stats = StatsStore(container: container)
    }

    private func at(_ month: Int, _ day: Int, _ hour: Double = 0) -> Date {
        let start = calendar.date(from: DateComponents(year: 2026, month: month, day: day)) ?? .distantPast
        return calendar.date(byAdding: .second, value: Int(hour * 3600), to: start) ?? start
    }

    private func work(_ month: Int, _ day: Int, _ hour: Double, minutes: Double, _ kind: Classification = .focus) {
        let start = at(month, day, hour)
        let event = ActivityEvent(startedAt: start, endedAt: start.addingTimeInterval(minutes * 60), bundleIdentifier: "app.Editor", appName: "Editor", url: nil, session: nil)
        event.classification = kind
        context.insert(event)
    }

    private func month(_ date: Date, now: Date) async -> InsightsWeek {
        await stats.insightsSpan(.month, date, now: now, runs: [], waits: [], calendar: calendar)
    }

    /// Against the same days of the month before; work at 0:30 on the 1st is still the last day's.
    func testAMonthIsHeldAgainstTheSameDaysOfTheOneBefore() async throws {
        for day in [2, 10, 20, 28] { work(11, day, 10, minutes: 120) }
        for day in [1, 10] { work(12, day, 10, minutes: 180) }
        work(12, 1, 0.5, minutes: 30)
        try context.save()
        let december = await month(at(12, 10, 14), now: at(12, 10, 14))
        XCTAssertEqual(december.week.dates.count, 31)
        XCTAssertEqual(december.week.worked, 6 * 3600, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(december.before), 4 * 3600, accuracy: 1, "The 2nd and the 10th, not the 20th")
        XCTAssertEqual(DayWindowWords.month(december), "2h more than by this day last month.")
        let november = await month(at(11, 15), now: at(12, 10, 14))
        XCTAssertEqual(november.week.dates.count, 30)
        XCTAssertFalse(november.isCurrent)
        XCTAssertEqual(november.week.worked, 8.5 * 3600, accuracy: 1, "With the half hour after midnight")
        XCTAssertNil(november.before, "The app wasn't there in October")
        XCTAssertEqual(DayWindowWords.month(november), "")
    }

    /// The last days of October are no month to compare December's start with.
    func testAMonthTheAppHadOnlyBegunInIsNoComparison() async throws {
        work(11, 29, 10, minutes: 120)
        work(12, 5, 10, minutes: 120)
        try context.save()
        let december = await month(at(12, 6, 14), now: at(12, 6, 14))
        XCTAssertNil(december.before)
    }

    /// Longer than the month before: the 31st has nothing beside it.
    func testTheThirtyFirstDoesntBreakIt() async throws {
        for day in 1...30 { work(11, day, 10, minutes: 60) }
        for day in 1...31 { work(12, day, 10, minutes: 60) }
        try context.save()
        let december = await month(at(12, 31, 14), now: at(12, 31, 14))
        XCTAssertEqual(december.week.worked, 31 * 3600, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(december.before), 30 * 3600, accuracy: 1)
    }

    /// Read a few at a time first, a month has nothing left to read.
    func testReadInStepsNothingIsLeft() async throws {
        for day in 1...20 { work(12, day, 10, minutes: 60) }
        try context.save()
        let now = at(12, 21, 14)
        let unread = await stats.ridgeUnread(.month, now, now: now, calendar: calendar)
        XCTAssertEqual(unread.count, 50, "November and the 20 days of December that are over")
        XCTAssertEqual(unread.first, at(11, 1))
        for from in stride(from: 0, to: unread.count, by: StatsStore.ridgeStep) {
            await stats.ridgeKeep(Array(unread[from..<min(unread.count, from + StatsStore.ridgeStep)]), now: now, runs: [], calendar: calendar)
        }
        let left = await stats.ridgeUnread(.month, now, now: now, calendar: calendar)
        XCTAssertEqual(left, [])
        let whole = await month(now, now: now)
        XCTAssertEqual(whole.week.worked, 20 * 3600, accuracy: 1)
    }

    /// Free keeps 30 days: what's before isn't shown, nor compared with.
    func testDaysThePlanDoesntKeepAreLeftOut() async throws {
        for day in 1...20 { work(12, day, 10, minutes: 60) }
        for day in 1...30 { work(11, day, 10, minutes: 60) }
        try context.save()
        let whole = await month(at(12, 20, 14), now: at(12, 20, 14))
        let clipped = whole.clipped(from: at(12, 6))
        XCTAssertEqual(clipped.week.read.count, 15)
        XCTAssertEqual(clipped.week.dates.count, 31, "Their place stays")
        XCTAssertNil(clipped.before)
        XCTAssertEqual(clipped.span.start, at(12, 6))
        XCTAssertEqual(whole.clipped(from: at(1, 1)), whole)
    }

    func testTheTitleSaysWhichOne() {
        let today = at(12, 26)
        XCTAssertEqual(DayWindowWords.title(.week, back: 0, today: today, calendar: calendar), "This week, so far")
        XCTAssertEqual(DayWindowWords.title(.month, back: 0, today: today, calendar: calendar), "This month, so far")
        XCTAssertTrue(DayWindowWords.title(.month, back: 1, today: today, calendar: calendar).contains("November"))
        XCTAssertTrue(DayWindowWords.title(.week, back: 1, today: today, calendar: calendar).contains("14"))
    }

    func testTheRateAndTheWeeksInWords() {
        XCTAssertEqual(DayWindowWords.rate(worked: 9 * 3600, away: 3600), "90% focus rate, 1h on distractions.")
        XCTAssertEqual(DayWindowWords.rate(worked: 3600, away: 20), "99% focus rate.")
        XCTAssertEqual(DayWindowWords.rate(worked: 0, away: 0), "")
        func week(_ back: Int, _ hours: Double) -> WeekTotal { WeekTotal(start: at(12, 21).addingTimeInterval(Double(-back) * 7 * 86_400), focus: hours * 3600, isCurrent: back == 0) }
        XCTAssertEqual(DayWeeks.line([week(3, 30), week(2, 31), week(1, 25), week(0, 4)]), "A week usually holds 30h of work. Last week had 5h less.")
        XCTAssertEqual(DayWeeks.line([week(3, 30), week(2, 31), week(1, 30.4), week(0, 4)]), "A week usually holds 30h of work. Last week was about that.")
        XCTAssertEqual(DayWeeks.line([week(1, 30), week(0, 4)]), "This week is still going.")
    }
}
