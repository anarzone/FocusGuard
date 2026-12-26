import SwiftData
import XCTest
@testable import FocusGuard

/// The menu's Insights: its numbers come from the user's own days, like the
/// mountains beside it.
@MainActor
final class InsightsMenuTests: XCTestCase {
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

    /// December 2026: the 21st is a Monday.
    private func at(_ day: Int, _ hour: Double) -> Date {
        let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: day)) ?? .distantPast
        return start.addingTimeInterval(hour * 3600)
    }

    @discardableResult
    private func add(_ day: Int, _ hour: Double, _ minutes: Double, _ kind: Classification, _ app: String = "Editor", site: String? = nil, in session: Session? = nil) -> ActivityEvent {
        let start = at(day, hour)
        let event = ActivityEvent(startedAt: start, endedAt: start.addingTimeInterval(minutes * 60), bundleIdentifier: site == nil ? "app.\(app)" : "com.google.Chrome",
                                  appName: site == nil ? app : "Google Chrome", url: site.map { "https://\($0)/" }, session: session)
        event.classification = kind
        context.insert(event)
        return event
    }

    private func session(_ day: Int, _ hour: Double, _ minutes: Double) -> Session {
        let session = Session(startedAt: at(day, hour), status: .completed, plannedDurationMinutes: Int(minutes))
        session.endedAt = session.startedAt.addingTimeInterval(minutes * 60)
        context.insert(session)
        return session
    }

    private func day(_ date: Date?, now: Date) async -> InsightsDay {
        await stats.insightsDay(date, now: now, runs: [], waits: [], calendar: calendar)
    }
    private func week(_ date: Date, now: Date) async -> InsightsWeek {
        await stats.insightsWeek(date, now: now, runs: [], waits: [], calendar: calendar)
    }

    /// Late work belongs to the day it began on, in every number at once.
    func testAtHalfPastOneItIsStillTheDayBefore() async throws {
        add(24, 15, 60, .focus)
        let late = session(24, 23.5, 60)
        add(24, 23.5, 50, .focus, in: late)
        add(25, 0.4, 6, .distraction, site: "x.com", in: late)
        try context.save()
        let now = at(25, 1.5), today = await day(nil, now: now), week = await week(now, now: now)
        XCTAssertEqual(today.page.day.day, at(24, 0))
        XCTAssertTrue(today.page.isToday)
        XCTAssertEqual(today.page.day.worked, 110 * 60, accuracy: 1)
        XCTAssertEqual(today.inSessions.focus, 50 * 60, accuracy: 1)
        XCTAssertEqual(today.inSessions.distraction, 6 * 60, accuracy: 1)
        XCTAssertEqual(today.between.focus, 60 * 60, accuracy: 1)
        XCTAssertEqual(today.sessions.count, 1)
        XCTAssertEqual(InsightsDay.usage(today.page).map(\.name), ["Editor", "x.com"])
        XCTAssertEqual(week.week.today, at(24, 0))
        XCTAssertEqual(week.week.worked, today.page.day.worked, accuracy: 1, "The week says the same")
        XCTAssertNil(week.week.days[at(25, 0)], "It hasn't begun")
    }

    func testInAndBetweenSessionsAddUpToTheDay() async throws {
        let first = session(23, 9, 45)
        add(23, 9, 30, .focus, in: first)
        add(23, 9.5, 5, .neutral, "Chat", in: first)
        add(23, 9.6, 5, .distraction, site: "x.com", in: first)
        add(23, 11, 40, .focus)
        add(23, 12, 20, .distraction, site: "x.com")
        try context.save()
        let day = await day(at(23, 12), now: at(24, 12))
        XCTAssertFalse(day.page.isToday)
        XCTAssertEqual(day.all.focus, day.page.day.worked, accuracy: 1)
        XCTAssertEqual(day.all.distraction, day.page.day.away, accuracy: 1)
        XCTAssertEqual([day.inSessions.focus, day.inSessions.neutral, day.inSessions.distraction].map { ($0 / 60).rounded() }, [30, 5, 5])
        XCTAssertEqual([day.between.focus, day.between.distraction].map { ($0 / 60).rounded() }, [40, 20])
        XCTAssertEqual(try XCTUnwrap(day.page.day.focusRate), 70.0 / 95, accuracy: 0.001)
    }

    /// Up to the same moment last week while this one is going, whole after.
    func testAWeekIsComparedFairly() async throws {
        for back in [14, 7, 0] {
            for day in 21...25 where day - back > 0 { add(day - back, 10, 60 + Double(back), .focus) }
        }
        add(18, 20, 90, .focus)
        try context.save()
        // Friday at noon: last Friday's evening is still to come.
        let now = at(25, 12), this = await week(now, now: now)
        XCTAssertTrue(this.isCurrent)
        XCTAssertEqual(this.week.worked, 5 * 60 * 60, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(this.before), 5 * 67 * 60, accuracy: 1)
        XCTAssertEqual(InsightsWords.versus(this), "35m less than by this time last week.")
        let last = await week(at(17, 12), now: now)
        XCTAssertFalse(last.isCurrent)
        XCTAssertEqual(last.week.dates.first, at(14, 0))
        XCTAssertEqual(last.week.worked, (5 * 67 + 90) * 60, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(last.before), 5 * 74 * 60, accuracy: 1)
        XCTAssertEqual(InsightsWords.versus(last), "55m more than the week before.")
        XCTAssertEqual(last.best?.day, at(18, 0))
        let first = await week(at(8, 12), now: now)
        XCTAssertNil(first.before)
        XCTAssertEqual(InsightsWords.versus(first), "Nothing was tracked the week before.")
    }

    func testTheDaysAWeekCountsForTheGoal() async throws {
        for day in 21...24 { add(day, 9, day == 22 ? 100 : 300, .focus) }
        add(25, 9, 30, .focus)
        try context.save()
        let now = at(25, 12), week = await week(now, now: now).week
        XCTAssertEqual(InsightsWords.goals(week, goal: { _ in 4 * 3600 }), "3 of 5")
        XCTAssertEqual(InsightsWords.day(at(27, 0), week.days[at(27, 0)], isBest: false).contains("focus rate"), false, "Still to come")
    }

    /// An app that was sorted differently during the day is what most of it was.
    func testAnAppIsWhatMostOfItsTimeWas() async throws {
        add(23, 9, 40, .focus, "Browser")
        add(23, 10, 10, .neutral, "Browser")
        add(23, 11, 0.5, .focus, "Blink")
        try context.save()
        let rows = InsightsDay.usage(await day(at(23, 0), now: at(24, 12)).page)
        XCTAssertEqual(rows.map(\.name), ["Browser"], "Half a minute isn't worth a row")
        XCTAssertEqual(rows.first?.classification, .focus)
        XCTAssertEqual(try XCTUnwrap(rows.first).seconds, 50 * 60, accuracy: 1)
    }

    // MARK: Which day, which week

    private final class Source: AppsPageSource {
        let container: ModelContainer, classifier: Classifier, stats: StatsStore
        let windowPages = WindowPageCache()
        let smartCategories: SmartCategories
        var smartShown: SmartCategories? { nil }
        var limitsNow: [LimitStatus] { [] }
        var leftAlone: Set<String> { [] }
        func leaveAlone(_ key: String, _ leaves: Bool) {}
        func dayChanged() {}

        init(_ container: ModelContainer, _ stats: StatsStore, _ defaults: UserDefaults) {
            self.container = container
            self.stats = stats
            classifier = Classifier(context: container.mainContext)
            smartCategories = SmartCategories(container: container, classifier: classifier, optedOut: { [] }, isUnlocked: { _ in false }, startTrial: { _ in },
                                              model: { nil }, defaults: defaults, flagOn: false)
        }
    }

    func testSteppingThroughDaysAndWeeks() async throws {
        let suite = "InsightsMenuTests", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        add(24, 10, 60, .focus)
        add(25, 10, 30, .focus)
        try context.save()
        let source = Source(container, stats, defaults), model = InsightsMenuModel(), now = at(25, 12), today = at(25, 0)
        await model.load(source, now: now, calendar: calendar)
        XCTAssertEqual(model.day?.page.isToday, true)
        XCTAssertEqual(model.shown(now: now)?.to, now)
        model.step(-1, today: today, calendar: calendar)
        await model.load(source, now: now, calendar: calendar)
        XCTAssertEqual(try XCTUnwrap(model.day).page.day.worked, 3600, accuracy: 1)
        XCTAssertEqual(model.apps.map(\.name), ["Editor"])
        let shown = try XCTUnwrap(model.shown(now: now))
        XCTAssertEqual(shown.to.timeIntervalSince(shown.from), 86_400, accuracy: 1, "The whole day")
        XCTAssertTrue(model.canGoBack(historyStart: nil, now: now, calendar: calendar))
        XCTAssertFalse(model.canGoBack(historyStart: at(24, 0), now: now, calendar: calendar), "Free's history ends there")
        model.step(1, today: today, calendar: calendar)
        XCTAssertNil(model.date, "Today again, whichever day that is by now")

        model.range = .week
        model.stepWeek(1)
        XCTAssertEqual(model.weekOffset, 0, "Nothing to see in the next one")
        await model.load(source, now: now, calendar: calendar)
        XCTAssertEqual(model.week?.isCurrent, true)
        XCTAssertFalse(model.canGoBack(historyStart: at(20, 0), now: now, calendar: calendar))
        XCTAssertTrue(model.canGoBack(historyStart: at(14, 0), now: now, calendar: calendar))
        model.stepWeek(-1)
        await model.load(source, now: now, calendar: calendar)
        XCTAssertEqual(model.week?.week.dates.first, at(14, 0))
        let whole = try XCTUnwrap(model.shown(now: now))
        XCTAssertEqual([whole.from, whole.to], [at(14, 4), at(21, 4)], "By their own hours, as the days in it")
        model.go(to: at(24, 0), today: today)
        XCTAssertEqual(model.range, .day)
        XCTAssertEqual(model.date, at(24, 0))
    }

    /// Each time the panel is opened it's on today, unless the coach sent them to a week.
    func testItOpensOnTodayAgain() async throws {
        let suite = "InsightsMenuTests.open", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        add(24, 10, 60, .focus)
        add(25, 10, 30, .focus)
        try context.save()
        let source = Source(container, stats, defaults), model = InsightsMenuModel(), now = at(25, 12)
        model.go(to: at(24, 0), today: at(25, 0))
        XCTAssertTrue(model.isWaiting)
        XCTAssertNil(model.shown(now: now), "Nothing to export while another day is on its way")
        await model.load(source, now: now, calendar: calendar)
        XCTAssertFalse(model.isWaiting)
        model.reopened(now: now.addingTimeInterval(120))
        XCTAssertEqual(model.date, at(24, 0), "Two minutes later it's still what they were looking at")
        model.reopened(now: now.addingTimeInterval(8 * 3600))
        XCTAssertNil(model.date)
        model.stepWeek(-3)
        model.ask(forWeek: -1)
        model.opened()
        XCTAssertEqual(model.range, .week)
        XCTAssertEqual(model.weekOffset, -1)
        model.opened()
        XCTAssertEqual(model.range, .day)
        XCTAssertEqual(model.weekOffset, 0)
    }

    /// What a page counted as, not what the whole site does.
    func testAPartOfASiteKeepsItsOwnKind() async throws {
        let suite = "InsightsMenuTests.part", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let source = Source(container, stats, defaults)
        _ = source.classifier.sort("youtube.com", isSite: true, as: .focus)
        add(25, 10, 40, .distraction, site: "youtube.com")
        try context.save()
        let model = InsightsMenuModel(), now = at(25, 12)
        await model.load(source, now: now, calendar: calendar)
        let item = try XCTUnwrap(model.apps.first)
        XCTAssertEqual(model.classification(item), .distraction)
        XCTAssertEqual(try XCTUnwrap(model.day).page.moments(of: "youtube.com").count, 1, "A distraction lights up too")
        // Sorted here, it's that at once, and still after the day is read again.
        let apps = AppsPageModel(.menu)
        model.sort(item, as: .neutral, with: apps, source)
        XCTAssertEqual(model.classification(item), .neutral)
        await model.load(source, now: now, calendar: calendar)
        XCTAssertEqual(try XCTUnwrap(model.apps.first).row.classification, .neutral)
        XCTAssertEqual(try XCTUnwrap(model.day).all.distraction, 0, accuracy: 1)
    }

    /// Four hours from 21:30 on are one day's, for the goal and for the streak.
    func testTheStreakCountsTheSameDaysAsTheGoal() async throws {
        let suite = "InsightsMenuTests.streak", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for day in 21...24 { add(day, 21.5, 270, .focus) }
        try context.save()
        let source = Source(container, stats, defaults), model = InsightsMenuModel(), now = at(25, 12)
        model.range = .week
        await model.load(source, now: now, calendar: calendar)
        XCTAssertEqual(InsightsWords.goals(try XCTUnwrap(model.week).week, goal: { _ in 4 * 3600 }), "4 of 4")
        XCTAssertEqual(model.streak, 4)
        let earlier = await week(at(17, 12), now: now)
        XCTAssertEqual(InsightsWords.goals(earlier.week), "–", "A week off")
        // Further back than it reads at once, up to 26 November, when it was missed.
        for back in 1...30 where back != 25 {
            let start = calendar.startOfDay(-back, from: at(21, 0)).addingTimeInterval(9 * 3600)
            let event = ActivityEvent(startedAt: start, endedAt: start.addingTimeInterval(300 * 60), bundleIdentifier: "app.Editor", appName: "Editor", url: nil, session: nil)
            event.classification = .focus
            context.insert(event)
        }
        try context.save()
        await stats.forgetPastDays()
        await model.load(source, now: now, calendar: calendar)
        let since = (1...28).map { calendar.startOfDay(-$0, from: at(25, 0)) }
        XCTAssertEqual(model.streak, since.filter { StreakCalculator.counts($0, calendar: calendar) }.count)
    }

    func testWhatIsSaidAboutEmptyAndShortDays() async throws {
        add(24, 10, 90, .focus)
        try context.save()
        let empty = await day(at(23, 0), now: at(25, 12)).page, short = await day(at(24, 0), now: at(25, 12)).page
        XCTAssertEqual(InsightsWords.versus(empty, usual: 4 * 3600, knownDays: 20, goal: 4 * 3600), "Nothing was tracked that day.")
        XCTAssertEqual(InsightsWords.versus(short, usual: 90 * 60, knownDays: 20, goal: 4 * 3600), "About your usual day. 2h 30m under your goal.")
        XCTAssertEqual(InsightsWords.versus(short, usual: 90 * 60, knownDays: 20, goal: 3600), "About your usual day.")
        XCTAssertTrue(InsightsWords.day(at(24, 0), short.day, isBest: true, goal: 4 * 3600).contains("1h 30m of 4h, 100% focus rate"))
        XCTAssertEqual(InsightsWords.time(BreakdownSnapshot(focus: 3600, neutral: 0, distraction: 600)), "1h 10m, 10m on distractions")
    }

    /// The picture beside it is today's: another day's moments don't belong in it.
    func testOnlyTodayLightsUpBesideIt() async throws {
        let suite = "InsightsMenuTests.light", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        add(25, 10, 30, .focus)
        try context.save()
        let source = Source(container, stats, defaults), light = InsightsMenuLight(model: InsightsMenuModel(), pointer: InsightsPointer())
        await light.model.load(source, now: at(25, 12), calendar: calendar)
        light.pointer.entered("a", [.init(start: 0, end: 60)])
        light.pointer.left("b")
        XCTAssertEqual(light.lights.count, 1)
        light.model.go(to: at(24, 0), today: at(25, 0))
        await light.model.load(source, now: at(25, 12), calendar: calendar)
        XCTAssertTrue(light.lights.isEmpty)
        light.pointer.left("a")
        XCTAssertTrue(light.pointer.spans.isEmpty)
    }
}
