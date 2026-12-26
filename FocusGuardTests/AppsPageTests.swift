import SwiftData
import XCTest
@testable import FocusGuard

/// The new Apps & Sites: what's worth asking about, when an app is used and
/// what it ends, taking back any change, and what the page says.
@MainActor
final class AppsPageTests: XCTestCase {
    typealias F = CoachFixture
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUpWithError() throws {
        let schema = Schema([Session.self, ActivityEvent.self, TitleOptOut.self, AppRule.self])
        container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
    }

    @discardableResult
    private func add(_ start: Date, _ minutes: Double, _ kind: Classification, app: String = "Xcode", bundle: String = "com.apple.dt.Xcode",
                     url: String? = nil, title: String? = nil) -> ActivityEvent {
        let event = ActivityEvent(startedAt: start, endedAt: start.addingTimeInterval(minutes * 60), bundleIdentifier: bundle, appName: app,
                                  windowTitle: title, url: url)
        event.classification = kind
        context.insert(event)
        return event
    }

    private func item(_ name: String, minutes: Double, _ source: RuleSource = .none, _ c: Classification = .neutral, host: String? = nil,
                      perVideo: Bool = false) -> AppsItem {
        AppsItem(row: UsageRow(id: host ?? "app.\(name)", name: name, bundleId: "app.\(name)", host: host, seconds: minutes * 60, classification: c),
                 source: source, ruleKind: nil, perVideo: perVideo)
    }

    // MARK: - What's worth asking

    func testOnlyWhatMattersIsAskedAbout() {
        let items = [item("Editor", minutes: 300), item("Chat", minutes: 6), item("Once", minutes: 4), item("Site", minutes: 90, .builtIn, .distraction),
                     item("Guessed", minutes: 20, .smart, .focus), item("Mine", minutes: 50, .user, .focus),
                     item("youtube.com", minutes: 40, .builtIn, .distraction, host: "youtube.com", perVideo: true)]
        let queue = AppsQueue(items, range: .week)
        XCTAssertEqual(queue.worth.map(\.name), ["Editor", "Chat"])
        XCTAssertEqual(queue.small.map(\.name), ["Once"], "Four minutes in a week change nothing")
        XCTAssertEqual(queue.check.map(\.name), ["Guessed", "Site"], "What was guessed about them first; videos are judged one by one")
        XCTAssertEqual(AppsQueue(items, range: .today).worth.map(\.name), ["Editor", "Chat", "Once"], "On one day it does")
        XCTAssertEqual(AppsQueue(items, range: .month).worth.map(\.name), ["Editor"])
    }

    func testAWaitingGuessIsARoundOfItsOwn() {
        var brief = item("Brief", minutes: 2)
        brief.suggestion = SmartRecord(key: "app.Brief", name: "Brief", bundleId: "app.Brief", host: nil, suggested: .focus, sure: 40, reason: "Maybe",
                                       hours: nil, status: .needsYou, decidedAt: F.at(0, 9))
        let queue = AppsQueue([brief], waiting: [item("Old", minutes: 0)], range: .week)
        XCTAssertEqual(queue.guesses.map(\.name), ["Brief", "Old"])
        XCTAssertTrue(queue.worth.isEmpty && queue.small.isEmpty)
        let left = AppsQueue([brief], leftAlone: ["app.Brief"], range: .week)
        XCTAssertTrue(left.worth.isEmpty && left.guesses.isEmpty && left.small.isEmpty)
        XCTAssertEqual(left.leftAsIs, 1)
        XCTAssertEqual(AppsPageWords.rest(left), "The rest is sorted. You left 1 as is.")
    }

    func testItNeverAsksAboutItself() {
        let own = AppsItem(row: UsageRow(id: ActivityTracker.selfBundleId, name: "FocusGuard", bundleId: ActivityTracker.selfBundleId, host: nil,
                                         seconds: 9000, classification: .neutral), source: .none, ruleKind: nil)
        XCTAssertEqual(AppsQueue([own], range: .week), AppsQueue([], range: .week))
    }

    // MARK: - The last days

    func testTheLastDaysAndWhenEachWasInFront() async throws {
        for day in 0..<10 {
            add(F.at(day, 9), 120, .focus)
            add(F.at(day, 11), 10, .neutral, app: "Google Chrome", bundle: "com.google.Chrome", url: "https://www.notion.so/page")
        }
        try context.save()
        let lately = await StatsStore(container: container).ridgeLately(now: F.at(9, 11, 5), runs: [], calendar: F.calendar)
        XCTAssertEqual(lately.dates, (3...9).map { F.at($0, 0) }, "Seven, today with them, oldest first")
        XCTAssertEqual(lately.days[F.at(8, 0)]?.worked, 120 * 60)
        let notion = try XCTUnwrap(lately.spans["notion.so"])
        XCTAssertEqual(notion.count, 7)
        XCTAssertEqual(notion[F.at(9, 0)]?.first.map { $0.end - $0.start }, 5 * 60, "Today only up to now")
        XCTAssertEqual(lately.start.addingTimeInterval(notion[F.at(9, 0)]?.first?.start ?? 0), F.at(9, 11))
    }

    private func lately(_ spans: [[RidgeTrace.Span]]) -> RidgeLately {
        let days = spans.indices.map { F.at($0, 0) }
        return RidgeLately(dates: days, days: [:], start: F.at(0, 4), spans: ["a": Dictionary(uniqueKeysWithValues: zip(days, spans))])
    }

    func testMostlyIsSaidOnlyWhenItIs() {
        func span(_ from: Double, _ to: Double) -> RidgeTrace.Span { .init(start: from * 3600, end: to * 3600) }
        let mornings = lately([[span(5, 6)], [span(5.5, 7)], [span(6, 7), span(14, 14.5)]])
        XCTAssertEqual(mornings.mostly("a"), 4 * 3600...7 * 3600)
        XCTAssertNil(lately([[span(2, 3)], [span(8, 9)], [span(14, 15)]]).mostly("a"), "Spread over the day")
        XCTAssertNil(lately([[span(5, 7)], [span(5, 7)]]).mostly("a"), "Two days say nothing")
        XCTAssertNil(lately([[span(5, 5.05)], [span(5, 5.05)], [span(5, 5.05)]]).mostly("a"), "Nor do nine minutes")
        XCTAssertNil(mornings.mostly("b"))
    }

    func testHowOftenItEndsAStretch() {
        func stretch(_ key: String?, back: TimeInterval = 120, held: TimeInterval = 1200) -> RidgeStretch {
            RidgeStretch(start: 0, end: held, worked: held, endedBy: key.map { .init(key: $0, kind: .neutral, seconds: back) })
        }
        var day = RidgeDay(day: F.at(0, 0))
        day.stretches = [stretch("slack", back: 60), stretch("slack", back: 180), stretch("slack", back: 120), stretch("x.com"), stretch(nil),
                         stretch("slack", held: 60)]
        let known = RidgeKnown(days: [day])
        XCTAssertEqual(known.ended(by: "slack"), .init(key: "slack", ended: 3, of: 5, back: 120), "Of all five: a minute's work isn't a stretch")
        XCTAssertNil(known.ended(by: "x.com"), "Once isn't worth a word")
    }

    // MARK: - Any change can be taken back

    func testPartOfASiteIsSortedForgottenAndTakenBack() throws {
        context.insert(AppRule(pattern: "youtube.com", matchKind: .host, classification: .distraction, priority: 100))
        let short = add(F.at(0, 9), 5, .distraction, app: "Chrome", bundle: "com.google.Chrome", url: "https://www.youtube.com/shorts/abc")
        let video = add(F.at(0, 10), 5, .distraction, app: "Chrome", bundle: "com.google.Chrome", url: "https://www.youtube.com/watch?v=1")
        try context.save()
        let classifier = Classifier(context: context)
        let sorted = try XCTUnwrap(classifier.sort("youtube.com/shorts", .urlPrefix, as: .focus))
        XCTAssertEqual([short, video].map(\.classification), [.focus, .distraction])
        let forgotten = try XCTUnwrap(classifier.forget("youtube.com/shorts", .urlPrefix))
        XCTAssertEqual(short.classification, .distraction, "The site's rule counts again")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<AppRule>()), 1)
        classifier.undo(forgotten)
        XCTAssertEqual(short.classification, .focus)
        XCTAssertEqual(try context.fetch(FetchDescriptor<AppRule>()).filter { $0.matchKind == .urlPrefix }.map(\.priority), [310])
        classifier.undo(sorted)
        XCTAssertEqual(short.classification, .distraction)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<AppRule>()), 1)
    }

    func testAWindowTitleRuleIsChangedDeletedAndTakenBack() throws {
        let pattern = TitleRule.pattern(containing: "PR #")
        context.insert(AppRule(pattern: pattern, matchKind: .titleRegex, classification: .focus, priority: 300, createdAt: F.at(0, 1)))
        try context.save()
        let classifier = Classifier(context: context)
        let now = { classifier.classify(bundleId: "x", windowTitle: "PR #12", url: nil) }
        let changed = try XCTUnwrap(classifier.sort(pattern, .titleRegex, as: .distraction))
        XCTAssertEqual(now(), .distraction)
        classifier.undo(changed)
        XCTAssertEqual(now(), .focus)
        let deleted = try XCTUnwrap(classifier.forget(pattern, .titleRegex))
        XCTAssertEqual(now(), .neutral)
        classifier.undo(deleted)
        XCTAssertEqual(now(), .focus)
        XCTAssertEqual(try context.fetch(FetchDescriptor<AppRule>()).map(\.createdAt), [F.at(0, 1)], "As old as it was")
    }

    func testStrictHoldsABlockingTitleRule() throws {
        let pattern = TitleRule.pattern(containing: "Feed")
        context.insert(AppRule(pattern: pattern, matchKind: .titleRegex, classification: .distraction, priority: 300))
        try context.save()
        let classifier = Classifier(context: context)
        classifier.isBlockListLocked = { true }
        XCTAssertNil(classifier.sort(pattern, .titleRegex, as: .focus))
        XCTAssertNil(classifier.forget(pattern, .titleRegex))
        XCTAssertEqual(classifier.classify(bundleId: "x", windowTitle: "Feed", url: nil), .distraction)
    }

    /// Notes was neither, was said to be neither, became work elsewhere: Undo
    /// makes all of it neither again.
    func testUndoIsExactWhenItWasSortedAgainElsewhere() throws {
        let notes = add(F.at(0, 9), 10, .neutral, app: "Notes", bundle: "com.apple.Notes")
        try context.save()
        let classifier = Classifier(context: context)
        let undo = try XCTUnwrap(classifier.sort("com.apple.Notes", isSite: false, as: .neutral))
        classifier.setOverride(bundleId: "com.apple.Notes", classification: .focus)
        XCTAssertEqual(notes.classification, .focus)
        XCTAssertTrue(classifier.undo(undo))
        XCTAssertEqual(notes.classification, .neutral)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<AppRule>()), 0)
    }

    func testUndoLeavesARuleMadeSinceStanding() throws {
        let short = add(F.at(0, 9), 5, .distraction, app: "Chrome", bundle: "com.google.Chrome", url: "https://www.youtube.com/shorts/abc")
        let video = add(F.at(0, 10), 5, .distraction, app: "Chrome", bundle: "com.google.Chrome", url: "https://www.youtube.com/watch?v=1")
        try context.save()
        let classifier = Classifier(context: context)
        let undo = try XCTUnwrap(classifier.sort("youtube.com", isSite: true, as: .neutral))
        XCTAssertNotNil(classifier.sort("youtube.com/shorts", .urlPrefix, as: .focus))
        XCTAssertTrue(classifier.undo(undo))
        XCTAssertEqual([short, video].map(\.classification), [.focus, .distraction])
    }

    /// "It's a distraction", then a Strict session: taking it back would unblock it.
    func testStrictHoldsBackAnUndoThatUnblocks() throws {
        let classifier = Classifier(context: context)
        let undo = try XCTUnwrap(classifier.sort("reddit.com", isSite: true, as: .distraction))
        let harmless = try XCTUnwrap(classifier.sort("example.com", isSite: true, as: .focus))
        classifier.isBlockListLocked = { true }
        XCTAssertFalse(classifier.undo(undo))
        XCTAssertEqual(classifier.classify(bundleId: "", windowTitle: nil, url: "https://reddit.com"), .distraction)
        XCTAssertTrue(classifier.undo(harmless), "This one blocks nothing")
        classifier.isBlockListLocked = { false }
        XCTAssertTrue(classifier.undo(undo))
        XCTAssertEqual(classifier.classify(bundleId: "", windowTitle: nil, url: "https://reddit.com"), .neutral)
    }

    /// Found by the store: all of the site's visits, and none of another's.
    func testVisitsToASite() throws {
        let own = ["https://www.example.com/a", "http://docs.example.com", "https://EXAMPLE.com/B", "https://example.com:8080/x"]
        let others = ["https://notexample.com/", "https://example.com.evil.net/", "https://search.test/?q=example.com"]
        for (index, url) in (own + others).enumerated() { add(F.at(0, 9 + index), 5, .neutral, app: "Chrome", bundle: "com.google.Chrome", url: url) }
        add(F.at(1, 9), 5, .neutral)
        try context.save()
        for pattern in ["example.com", "www.Example.com", "https://example.com/a"] {
            XCTAssertEqual(Set(Classifier.visits(to: pattern, in: context).compactMap(\.url)), Set(own), pattern)
        }
        XCTAssertEqual(Classifier.visits(to: "", in: context).count, 0)
        // A rule with a port never matched a page, so there's nothing to go back over either.
        XCTAssertFalse(Classifier.url("https://example.com:8080/x", matchesPrefix: "example.com:8080/x"))
        XCTAssertEqual(Classifier.visits(to: "example.com:8080/x", in: context).count, 0)
    }

    // MARK: - What was typed

    func testWhatWasTypedSaysWhatItIs() {
        XCTAssertEqual(RuleGuess.kind("reddit.com"), .host)
        XCTAssertEqual(RuleGuess.kind("https://www.reddit.com/"), .host)
        XCTAssertEqual(RuleGuess.kind("youtube.com/shorts"), .urlPrefix)
        XCTAssertEqual(RuleGuess.kind("https://www.youtube.com/watch?v=abc"), .host, "A pasted page means its site")
        XCTAssertEqual(NewRuleSheet.prefix("reddit.com/r/swift?sort=new#top"), "reddit.com/r/swift", "Only the path can match")
        XCTAssertNil(NewRuleSheet.prefix("reddit.com/?feed=home"))
        XCTAssertEqual(RuleGuess.kind("PR #12"), .titleRegex)
        XCTAssertNil(RuleGuess.kind("Slack"), "An app, or a word in a title")
        XCTAssertNil(RuleGuess.kind("reddit."))
        XCTAssertNil(RuleGuess.kind("  "))
        XCTAssertEqual(NewRuleDraft(typed: "Invoice").kind, .titleRegex)
        XCTAssertTrue(NewRuleDraft(titles: "").isKindPicked)
        XCTAssertFalse(NewRuleDraft(typed: "a.com/b").isKindPicked)
    }

    // MARK: - What it says

    func testWhoDecidedMatchesWhatItCountsAs() {
        XCTAssertEqual(AppsPageWords.source(item("A", minutes: 9), narrower: false), "You haven't said yet, so it counts as neither.")
        // A rule about its windows made most of it work: "neither" would be wrong.
        XCTAssertEqual(AppsPageWords.source(item("A", minutes: 9, .none, .focus), narrower: true),
                       "You haven't said yet. A rule about its windows or pages decides most of it.")
        XCTAssertEqual(AppsPageWords.source(item("A", minutes: 9, .user, .focus), narrower: true), "You said so.")
    }

    /// docs.google.com under a rule for google.com: there's nothing of its own to forget.
    func testAWiderRuleSaysWhichOneItIs() throws {
        let classifier = Classifier(context: context)
        XCTAssertNotNil(classifier.sort("google.com", isSite: true, as: .focus))
        let rows = [UsageRow(id: "docs.google.com", name: "docs.google.com", bundleId: "b", host: "docs.google.com", seconds: 600, classification: .focus),
                    UsageRow(id: "google.com", name: "google.com", bundleId: "b", host: "google.com", seconds: 600, classification: .focus),
                    UsageRow(id: "b", name: "Browser", bundleId: "b", host: nil, seconds: 600, classification: .neutral)]
        let items = AppsModelBuilder.items(rows: rows, classifier: classifier)
        XCTAssertEqual(items.map(\.widerRule), ["google.com", nil, nil])
        XCTAssertEqual(AppsPageWords.source(items[0], narrower: false), "It goes by the rule for google.com.")
        XCTAssertEqual(AppsPageWords.source(items[1], narrower: false), "You said so.")
    }

    func testFactsAndTotals() {
        let clock: (TimeInterval) -> String = { "\(Int($0 / 3600)):00" }
        XCTAssertNil(AppsPageWords.facts(ended: nil, mostly: nil, clock: clock))
        XCTAssertEqual(AppsPageWords.facts(ended: .init(key: "a", ended: 5, of: 40, back: 130), mostly: 9 * 3600...12 * 3600, clock: clock),
                       "Mostly between 9:00 and 12:00. 5 of your last 40 stretches of work ended here. You're usually back in 2m.")
        let items = [item("A", minutes: 60, .user, .focus), item("B", minutes: 30, .user, .distraction), item("C", minutes: 500)]
        XCTAssertEqual(AppsPageWords.total(items, range: .week), "1h of work, 30m on distractions")
        XCTAssertEqual(AppsPageWords.total([items[0]], range: .today), "1h of work today")
        XCTAssertEqual(AppsPageWords.total([items[2]], range: .week), "8h 20m in the last 7 days", "The first day: all of it neither, and not nothing")
        XCTAssertEqual(AppsPageWords.total([], range: .today), "Nothing tracked today yet.")
        XCTAssertEqual(AppsPageWords.sorted("PR #", as: .focus, kind: .titleRegex), "Windows with “PR #” in the title count as work from now on.")
    }

    func testAnAppThatWasntUsedSaysSo() {
        XCTAssertEqual(AppsPageWords.used(item("A", minutes: 0), range: .week), "App · not used in the last 7 days")
        XCTAssertEqual(AppsPageWords.used(item("A", minutes: 0.5), range: .today), "App · Under a minute today")
        XCTAssertEqual(AppsPageWords.used(item("A", minutes: 48, host: "a.com"), range: .week), "Site · 48m in the last 7 days")
    }

    /// At 1:00 the user's day still began yesterday.
    func testTodayIsTheUsersOwnDay() {
        let now = F.at(3, 1), began = F.at(2, 4)
        XCTAssertEqual(AppsPageModel.start(.today, now: now, day: began, calendar: F.calendar), began)
        XCTAssertEqual(AppsPageModel.start(.today, now: now, day: nil, calendar: F.calendar), F.at(3, 0))
        XCTAssertEqual(AppsPageModel.start(.week, now: now, day: began, calendar: F.calendar), AppsRange.week.start(now: now, calendar: F.calendar))
    }
}
