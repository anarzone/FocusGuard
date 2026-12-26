import SwiftData
import XCTest
@testable import FocusGuard

/// Any day and the week for the window, and sorting that can be taken back.
@MainActor
final class RidgePageTests: XCTestCase {
    typealias F = CoachFixture
    private let hour: TimeInterval = 3600
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUpWithError() throws {
        let schema = Schema([Session.self, ActivityEvent.self, TitleOptOut.self, AppRule.self])
        container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
    }

    @discardableResult
    private func add(_ start: Date, _ minutes: Double, _ kind: Classification, app: String = "Xcode", bundle: String = "com.apple.dt.Xcode",
                     url: String? = nil) -> ActivityEvent {
        let event = ActivityEvent(startedAt: start, endedAt: start.addingTimeInterval(minutes * 60), bundleIdentifier: bundle, appName: app, url: url)
        event.classification = kind
        context.insert(event)
        return event
    }

    // MARK: - Any day

    /// Two weeks from noon to 0:40, then today until 14:00.
    private func fill() throws {
        for day in 0..<14 where day != 9 {
            for clock in stride(from: 12, to: 24, by: 2) {
                add(F.at(day, clock), 50, .focus)
                add(F.at(day, clock, 50), 5, .distraction, app: "Google Chrome", bundle: "com.google.Chrome", url: "https://www.x.com/home")
            }
            add(F.at(day + 1, 0), 40, .focus, app: "Notes", bundle: "com.apple.Notes")
        }
        add(F.at(14, 12), 60, .focus)
        try context.save()
    }

    func testAnEarlierDayIsWholeAndRunsPastMidnight() async throws {
        try fill()
        let stats = StatsStore(container: container)
        let page = await stats.ridgePage(F.at(5, 0), now: F.at(14, 14), runs: [], waits: [], calendar: F.calendar)
        XCTAssertFalse(page.isToday)
        XCTAssertEqual(page.day.day, F.at(5, 0))
        XCTAssertEqual(page.day.worked, 340 * 60, "With the 40 minutes after midnight")
        XCTAssertEqual(page.end.timeIntervalSince(page.start), 24 * hour)
        XCTAssertEqual(page.day.apps, ["com.apple.dt.Xcode": 300 * 60, "com.apple.Notes": 40 * 60])
        XCTAssertEqual(page.day.lost, ["x.com": 30 * 60])
        XCTAssertEqual(page.name("com.apple.Notes"), "Notes")
        XCTAssertEqual(page.names["x.com"], RidgeName(name: "x.com", isSite: true))
        XCTAssertEqual(page.day.apps.values.reduce(0, +), page.day.worked, "Where it went adds up to the day")
    }

    func testTodayStopsNowAndHalfPastMidnightIsStillYesterday() async throws {
        try fill()
        let stats = StatsStore(container: container)
        let today = await stats.ridgePage(nil, now: F.at(14, 14), runs: [], waits: [], calendar: F.calendar)
        XCTAssertTrue(today.isToday)
        XCTAssertEqual(today.day.day, F.at(14, 0))
        XCTAssertEqual(today.end, F.at(14, 14))
        XCTAssertEqual(today.day.worked, 60 * 60)
        let late = await stats.ridgePage(nil, now: F.at(14, 0, 30), runs: [], waits: [], calendar: F.calendar)
        XCTAssertEqual(late.day.day, F.at(13, 0))
        XCTAssertTrue(late.isToday)
        XCTAssertEqual(late.day.worked, 330 * 60, "30 of Sunday night's 40 minutes so far")
        let ahead = await stats.ridgePage(F.at(20, 0), now: F.at(14, 14), runs: [], waits: [], calendar: F.calendar)
        XCTAssertEqual(ahead.day.day, F.at(14, 0), "A day still to come is today")
    }

    func testADayOffIsEmpty() async throws {
        try fill()
        let page = await StatsStore(container: container).ridgePage(F.at(9, 0), now: F.at(14, 14), runs: [], waits: [], calendar: F.calendar)
        XCTAssertEqual(page.day.worked, 0)
        XCTAssertNil(page.day.longest)
        XCTAssertNil(page.look(at: 10 * hour))
        XCTAssertEqual(RidgeShare.work([page.day]), [])
    }

    func testWhatThePointerIsOver() {
        let pieces: [RidgeInput.Piece] = [
            .init(start: 0, end: 1200, kind: .work, key: "xcode"), .init(start: 1200, end: 1240, kind: .neutral, key: "finder"),
            .init(start: 1240, end: 1800, kind: .work, key: "xcode"), .init(start: 1800, end: 2400, kind: .distraction, key: "x.com"),
        ]
        let input = RidgeInput(day: F.at(0, 0), pieces: pieces)
        let page = RidgePage(day: .read(input), start: F.at(0, 5), end: F.at(1, 5), isToday: false, pieces: pieces, names: [:])
        XCTAssertEqual(page.look(at: 600), .held(600, app: "xcode"))
        XCTAssertEqual(page.look(at: 1220), .held(1200, app: nil), "A short look elsewhere is still the stretch")
        XCTAssertEqual(page.look(at: 2000), .away(key: "x.com", kind: .distraction, 600))
        XCTAssertNil(page.look(at: 5000))
        XCTAssertEqual(page.spans(of: "xcode"), [.init(start: 0, end: 1200), .init(start: 1240, end: 1800)])
    }

    /// Fifteen minutes on x.com while a tool works isn't "a short look away",
    /// and isn't time held.
    func testWaitingForAToolIsNamedAsThat() {
        let pieces: [RidgeInput.Piece] = [.init(start: 0, end: 1200, kind: .work, key: "xcode"), .init(start: 1200, end: 2100, kind: .distraction, key: "x.com"),
                                          .init(start: 2100, end: 3000, kind: .work, key: "xcode")]
        let runs = [RidgeInput.Run(start: 1100, seconds: 1000, project: "store")]
        let page = RidgePage(day: .read(RidgeInput(day: F.at(0, 0), pieces: pieces, runs: runs)), start: F.at(0, 5), end: F.at(1, 5), isToday: false,
                             pieces: pieces, runs: runs, names: [:])
        XCTAssertEqual(page.day.stretches.count, 1, "The wait doesn't end it")
        XCTAssertEqual(page.look(at: 1600), .waited(key: "x.com", 900))
        XCTAssertEqual(page.look(at: 2700), .held(1800, app: "xcode"), "20 minutes, then 10 more")
    }

    // MARK: - The week

    func testTheWeekHasAllSevenDaysAndOnlyThoseThatCame() async throws {
        try fill()
        let week = await StatsStore(container: container).ridgeWeek(now: F.at(10, 14), runs: [], waits: [], calendar: F.calendar)
        XCTAssertEqual(week.dates, (7..<14).map { F.at($0, 0) }, "Monday to Sunday")
        XCTAssertEqual(week.read.map(\.day), [7, 8, 9, 10].map { F.at($0, 0) })
        XCTAssertEqual(week.days[F.at(8, 0)]?.worked, 340 * 60)
        XCTAssertEqual(week.days[F.at(9, 0)]?.worked, 0, "The day off is there, empty")
        XCTAssertEqual(week.worked, (340 + 340 + 0 + 50) * 60)
        XCTAssertEqual(RidgeShare.work(week.read).first?.key, "com.apple.dt.Xcode")
        XCTAssertEqual(week.names["com.apple.Notes"]?.name, "Notes")
        XCTAssertNotNil(week.longest)
    }

    func testToolsAreAddedUpByProject() {
        func day(_ runs: [RidgeInput.Run]) -> RidgeDay {
            .read(RidgeInput(day: F.at(0, 0), pieces: [.init(start: 0, end: 7200, kind: .work, key: "xcode")], runs: runs))
        }
        let shares = RidgeShare.tools([day([.init(start: 0, seconds: 1500, project: "store"), .init(start: 600, seconds: 1200, project: "store")]),
                                       day([.init(start: 0, seconds: 600, project: "client"), .init(start: 900, seconds: 30, project: "tiny")])])
        XCTAssertEqual(shares.map(\.key), ["store", "client"])
        XCTAssertEqual(shares.map { ($0.seconds / 60).rounded() }, [45, 10], "Two at once count twice; half a minute isn't listed")
    }

    // MARK: - Sorting, and back

    private func kinds(_ events: [ActivityEvent]) -> [Classification?] { events.map(\.classification) }

    func testUndoBringsBackThatThereWasNoRule() throws {
        let notes = add(F.at(0, 9), 10, .neutral, app: "Notes", bundle: "com.apple.Notes"), other = add(F.at(0, 10), 10, .neutral)
        try context.save()
        let classifier = Classifier(context: context)
        let undo = try XCTUnwrap(classifier.sort("com.apple.Notes", isSite: false, as: .focus))
        XCTAssertEqual(kinds([notes, other]), [.focus, .neutral])
        XCTAssertEqual(classifier.classify(bundleId: "com.apple.Notes", windowTitle: nil, url: nil), .focus)
        classifier.undo(undo)
        XCTAssertEqual(kinds([notes, other]), [.neutral, .neutral])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<AppRule>()), 0)
        XCTAssertEqual(classifier.classify(bundleId: "com.apple.Notes", windowTitle: nil, url: nil), .neutral)
    }

    /// Sorting rewrites a built-in rule in place, so removing "the user's
    /// rule" would lose it for good.
    func testUndoBringsBackABuiltInRuleAndEachPastEventsOwnKind() throws {
        context.insert(AppRule(pattern: "youtube.com", matchKind: .host, classification: .distraction, priority: 100))
        let site = { (day: Int, kind: Classification) in
            self.add(F.at(day, 9), 10, kind, app: "Google Chrome", bundle: "com.google.Chrome", url: "https://m.youtube.com/watch")
        }
        let judged = site(0, .focus), usual = site(1, .distraction)
        try context.save()
        let classifier = Classifier(context: context)
        let undo = try XCTUnwrap(classifier.sort("youtube.com", isSite: true, as: .neutral, now: F.at(2, 0)))
        XCTAssertEqual(kinds([judged, usual]), [.neutral, .neutral])
        let since = site(2, .neutral)
        try context.save()
        classifier.undo(undo)
        XCTAssertEqual(kinds([judged, usual]), [.focus, .distraction], "Each as it was, not all alike")
        XCTAssertEqual(since.classification, .distraction, "What came since counts by the old rule again")
        let rules = try context.fetch(FetchDescriptor<AppRule>())
        XCTAssertEqual(rules.map(\.priority), [100])
        XCTAssertEqual(rules.map(\.classification), [.distraction])
    }

    /// Forgetting "youtube.com is work" must bring FocusGuard's own rule back,
    /// not leave the site without one.
    func testForgettingBringsBackTheBuiltInRule() throws {
        DefaultRules.seedIfNeeded(in: context)
        let visit = add(F.at(0, 9), 10, .distraction, app: "Google Chrome", bundle: "com.google.Chrome", url: "https://www.youtube.com/watch")
        try context.save()
        let own = try context.fetchCount(FetchDescriptor<AppRule>())
        let classifier = Classifier(context: context)
        XCTAssertNotNil(classifier.sort("youtube.com", isSite: true, as: .focus))
        XCTAssertEqual(visit.classification, .focus)
        let undo = try XCTUnwrap(classifier.forget("youtube.com", isSite: true))
        XCTAssertEqual(visit.classification, .distraction)
        XCTAssertEqual(classifier.classify(bundleId: "", windowTitle: nil, url: "https://youtube.com"), .distraction)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<AppRule>()), own)
        classifier.undo(undo)
        XCTAssertEqual(visit.classification, .focus)
        XCTAssertEqual(classifier.classify(bundleId: "", windowTitle: nil, url: "https://youtube.com"), .focus)
    }

    func testForgettingARuleOfTheUsersOwnLeavesNoneAndUndoBringsItBack() throws {
        let notes = add(F.at(0, 9), 10, .neutral, app: "Notes", bundle: "com.apple.Notes")
        try context.save()
        let classifier = Classifier(context: context)
        XCTAssertNotNil(classifier.sort("com.apple.Notes", isSite: false, as: .focus))
        let undo = try XCTUnwrap(classifier.forget("com.apple.Notes", isSite: false))
        XCTAssertEqual(notes.classification, .neutral)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<AppRule>()), 0)
        classifier.undo(undo)
        XCTAssertEqual(notes.classification, .focus)
        XCTAssertEqual(try context.fetch(FetchDescriptor<AppRule>()).map(\.priority), [300], "Still the user's own")
    }

    /// Of two rules that match, the newer one wins: Undo mustn't make the
    /// older one the newer.
    func testForgetAndUndoKeepWhichRuleWins() throws {
        context.insert(AppRule(pattern: "google.com", matchKind: .host, classification: .neutral, priority: 300, createdAt: F.at(0, 1)))
        context.insert(AppRule(pattern: "docs.google.com", matchKind: .host, classification: .focus, priority: 300, createdAt: F.at(0, 2)))
        try context.save()
        let classifier = Classifier(context: context)
        let docs = { classifier.classify(bundleId: "", windowTitle: nil, url: "https://docs.google.com/d/1") }
        XCTAssertEqual(docs(), .focus)
        let undo = try XCTUnwrap(classifier.forget("google.com", isSite: true))
        XCTAssertEqual(docs(), .focus)
        classifier.undo(undo)
        XCTAssertEqual(docs(), .focus)
    }

    func testStrictsLockRefusesToForgetABlockedSite() throws {
        let classifier = Classifier(context: context)
        XCTAssertNotNil(classifier.sort("example.com", isSite: true, as: .distraction))
        classifier.isBlockListLocked = { true }
        XCTAssertNil(classifier.forget("example.com", isSite: true))
        XCTAssertEqual(classifier.classify(bundleId: "", windowTitle: nil, url: "https://example.com"), .distraction)
    }

    func testStrictsLockRefusesToUnblock() throws {
        context.insert(AppRule(pattern: "youtube.com", matchKind: .host, classification: .distraction, priority: 100))
        try context.save()
        let classifier = Classifier(context: context)
        classifier.isBlockListLocked = { true }
        XCTAssertNil(classifier.sort("youtube.com", isSite: true, as: .focus))
        XCTAssertEqual(try context.fetch(FetchDescriptor<AppRule>()).map(\.classification), [.distraction])
    }
}
