import SwiftData
import XCTest
@testable import FocusGuard

/// Sorting on the new Apps & Sites, click by click, on a store of its own.
@MainActor
final class AppsPageModelTests: XCTestCase {
    private final class Source: AppsPageSource {
        let container: ModelContainer
        let classifier: Classifier
        let stats: StatsStore
        let windowPages = WindowPageCache()
        let smartCategories: SmartCategories
        var smartShown: SmartCategories? { showsSmart ? smartCategories : nil }
        var showsSmart = true
        var limitsNow: [LimitStatus] = []
        private final class Left { var keys: Set<String> = [] }
        private let left: Left
        var leftAlone: Set<String> { left.keys }
        func leaveAlone(_ key: String, _ leaves: Bool) { if leaves { left.keys.insert(key) } else { left.keys.remove(key) } }
        func dayChanged() {}

        init(_ container: ModelContainer, _ defaults: UserDefaults) {
            self.container = container
            classifier = Classifier(context: container.mainContext)
            stats = StatsStore(container: container)
            let left = Left()
            self.left = left
            smartCategories = SmartCategories(container: container, classifier: classifier, optedOut: { [] }, isUnlocked: { _ in true },
                                              startTrial: { _ in }, model: { nil }, leftAlone: { left.keys }, defaults: defaults, flagOn: true)
        }
    }

    private var source: Source!
    private var model: AppsPageModel!
    private var defaults: UserDefaults!
    private let suite = "AppsPageModelTests"
    private var context: ModelContext { source.container.mainContext }

    override func setUpWithError() throws {
        let schema = Schema([Session.self, ActivityEvent.self, TitleOptOut.self, AppRule.self, DailyLimit.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        source = Source(container, defaults)
        model = AppsPageModel()
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        source = nil
        model = nil
    }

    /// Used yesterday at noon, for `minutes`.
    private func use(_ name: String, _ minutes: Double, host: String? = nil, _ kind: Classification = .neutral, daysAgo: Int = 1) {
        let noon = Calendar.current.startOfDay(for: .now).addingTimeInterval(-Double(daysAgo) * 86_400 + 12 * 3600)
        let event = ActivityEvent(startedAt: noon, endedAt: noon.addingTimeInterval(minutes * 60), bundleIdentifier: host == nil ? "app.\(name)" : "com.google.Chrome",
                                  appName: name, url: host.map { "https://\($0)/a" })
        event.classification = kind
        context.insert(event)
    }

    private func load() async throws {
        try context.save()
        // Finished days are remembered, and these tests add to them.
        await source.stats.forgetPastDays()
        await model.load(source)
    }

    private func item(_ name: String) throws -> AppsItem { try XCTUnwrap(model.items.first { $0.name == name }) }

    func testOneAfterTheOtherAndBackAtOnce() async throws {
        use("Editor", 90)
        use("Chat", 60)
        use("Notes", 30)
        try await load()
        XCTAssertEqual(model.asked?.name, "Editor")
        model.sort(try item("Editor"), as: .focus, source)
        XCTAssertEqual(model.asked?.name, "Chat", "At once, before anything is read again")
        XCTAssertEqual([model.progress.now, model.progress.of], [2, 3])
        model.sort(try item("Chat"), as: .distraction, source)
        model.takeBack(source)
        // The next key must hit Chat again, not Notes.
        XCTAssertEqual(model.asked?.name, "Chat")
        XCTAssertEqual(try item("Chat").row.classification, .neutral)
        model.takeBack(source)
        XCTAssertEqual(model.asked?.name, "Editor")
        XCTAssertFalse(model.canUndo)
        XCTAssertEqual(model.answered, [])
    }

    func testSkippedOnesComeBackAndCountOnlyWhileUnsorted() async throws {
        use("Editor", 90)
        use("Chat", 60)
        try await load()
        model.skip(try item("Editor"))
        model.skip(try item("Chat"))
        XCTAssertNil(model.asked)
        XCTAssertEqual(model.skippedCount, 2)
        XCTAssertFalse(model.hasAnswered, "Skipping isn't sorting")
        model.picked = .item("app.Editor")
        model.sort(try item("Editor"), as: .focus, source)
        XCTAssertEqual(model.skippedCount, 1, "Sorted from the list")
        model.start(.worth)
        XCTAssertEqual(model.asked?.name, "Chat")
    }

    func testAnAnswerForgottenIsAskedAgain() async throws {
        use("Chat", 60)
        try await load()
        model.sort(try item("Chat"), as: .focus, source)
        XCTAssertNil(model.asked)
        XCTAssertTrue(model.hasAnswered)
        model.forget(try item("Chat"), source)
        XCTAssertEqual(model.asked?.name, "Chat")
    }

    /// What's new and worth asking comes first, also after the others were checked.
    func testAnotherPassDoesntHideWhatsWorthAsking() async throws {
        use("Brief", 2)
        try await load()
        XCTAssertNil(model.asked, "Two minutes in a week aren't worth it")
        model.start(.small)
        XCTAssertEqual(model.asked?.name, "Brief")
        model.sort(try item("Brief"), as: .neutral, source)
        use("Editor", 90)
        try await load()
        XCTAssertEqual(model.asked?.name, "Editor")
    }

    func testStrictRefusesAndTheUndoStays() async throws {
        use("reddit.com", 40, host: "reddit.com")
        try await load()
        model.sort(try item("reddit.com"), as: .distraction, source)
        source.classifier.isBlockListLocked = { true }
        model.takeBack(source)
        XCTAssertEqual(try item("reddit.com").row.classification, .distraction)
        XCTAssertEqual(model.toast?.canUndo, false)
        XCTAssertTrue(model.canUndo, "For when the session is over")
        source.classifier.isBlockListLocked = { false }
        model.takeBack(source)
        XCTAssertEqual(try item("reddit.com").row.classification, .neutral)
    }

    /// A smart rule for something not used lately, or once Pro is over: it's
    /// really gone, and really back.
    func testDeletingASmartRuleOfAnAppNotUsedLately() async throws {
        let record = SmartRecord(key: "app.Feed", name: "Feed", bundleId: "app.Feed", host: nil, suggested: .distraction, sure: 97, reason: "Late at night",
                                 hours: nil, status: .applied, decidedAt: .now)
        source.smartCategories.putBack(record)
        source.showsSmart = false
        try await load()
        let rule = try XCTUnwrap(model.rules.first { $0.pattern == "app.Feed" })
        XCTAssertEqual(rule.source, .smart)
        model.remove(rule, source)
        XCTAssertTrue(model.rules.isEmpty)
        XCTAssertEqual(source.classifier.classify(bundleId: "app.Feed", windowTitle: nil, url: nil), .neutral)
        model.takeBack(source)
        XCTAssertEqual(model.rules.map(\.source), [.smart])
    }

    func testAnAppPickedStaysKnownInAnotherRange() async throws {
        // Two days: at 2:00, yesterday noon is still today for the user.
        use("Editor", 90, daysAgo: 2)
        try await load()
        model.picked = .item("app.Editor")
        await model.show(.today, source)
        let editor = try XCTUnwrap(model.item("app.Editor"))
        XCTAssertEqual(editor.row.seconds, 0)
        XCTAssertEqual(editor.name, "Editor")
        XCTAssertNil(model.item("app.Never"))
    }

    /// Changing google.com changes docs.google.com's row with it.
    func testASitesOwnPartsFollowAtOnce() async throws {
        use("docs.google.com", 40, host: "docs.google.com")
        use("google.com", 30, host: "google.com", daysAgo: 2)
        use("notgoogle.com", 20, host: "notgoogle.com", daysAgo: 3)
        try await load()
        model.sort(try item("google.com"), as: .focus, source)
        XCTAssertEqual(try item("docs.google.com").row.classification, .focus)
        XCTAssertEqual(try item("docs.google.com").widerRule, "google.com")
        XCTAssertEqual(try item("notgoogle.com").row.classification, .neutral)
    }

    // MARK: - Beside the menu

    /// The menu's rows have the time in sessions, and aren't kept with the
    /// window's, which don't.
    func testTheMenuReadsTodayWithItsSessions() async throws {
        let now = Date.now, session = Session(startedAt: now.addingTimeInterval(-600), status: .active)
        context.insert(session)
        func add(_ name: String, from: Double, minutes: Double, in session: Session?) {
            let start = now.addingTimeInterval(-from * 60)
            let event = ActivityEvent(startedAt: start, endedAt: start.addingTimeInterval(minutes * 60), bundleIdentifier: "app.\(name)", appName: name, session: session)
            event.classification = .neutral
            context.insert(event)
        }
        add("Editor", from: 18, minutes: 6, in: nil)
        add("Editor", from: 8, minutes: 4, in: session)
        add("Chat", from: 3, minutes: 2, in: session)
        use("Yesterday", 60, daysAgo: 2)
        try context.save()
        let menu = AppsPageModel(.menu)
        await menu.load(source, now: now)
        XCTAssertEqual(menu.range, .today)
        XCTAssertEqual(menu.items.map(\.name), ["Editor", "Chat"])
        let editor = try XCTUnwrap(menu.items.first)
        XCTAssertEqual(editor.row.seconds, 600, accuracy: 1)
        XCTAssertEqual(editor.row.inSession, 240, accuracy: 1)
        XCTAssertEqual(AppsPageWords.today(editor), "10m today, 4m of it in sessions")
        XCTAssertEqual(AppsPageWords.today(menu.items[1]), "2m today, all in sessions")
        XCTAssertNil(source.windowPages.apps[.today])
        XCTAssertEqual(menu.moments("app.Editor").count, 1, "Four minutes apart: one light")
        menu.sort(editor, as: .focus, source)
        XCTAssertEqual(try XCTUnwrap(menu.items.first).row.inSession, 240, accuracy: 1, "Sorting keeps the time")
    }

    /// Dozens of guesses about things hardly used mustn't be a queue of dozens.
    func testGuessesAreOfferedNotAsked() async throws {
        use("Editor", 90)
        use("Brief", 2)
        for (key, name) in [("app.Brief", "Brief"), ("app.Old", "Old")] {
            source.smartCategories.putBack(SmartRecord(key: key, name: name, bundleId: key, host: nil, suggested: .focus, sure: 50, reason: "Maybe", hours: nil,
                                                       status: .needsYou, decidedAt: .now))
        }
        try await load()
        XCTAssertEqual(model.left.map(\.name), ["Editor"])
        model.sort(try item("Editor"), as: .focus, source)
        XCTAssertNil(model.asked)
        XCTAssertEqual(model.queue.guesses.map(\.name), ["Brief", "Old"], "Used ones first, then those of other days")
        model.start(.guesses)
        XCTAssertEqual(model.asked?.suggestion?.suggested, .focus)
        model.sort(try XCTUnwrap(model.asked), as: .neutral, source)
        XCTAssertEqual(model.asked?.name, "Old")
        model.sort(try XCTUnwrap(model.asked), as: .focus, source)
        XCTAssertNil(model.asked)
        XCTAssertEqual(source.classifier.classify(bundleId: "app.Old", windowTitle: nil, url: nil), .focus)
        model.takeBack(source)
        XCTAssertEqual(model.asked?.name, "Old", "Its guess waits again")
    }

    func testLeftAsItIsItIsntAskedAgain() async throws {
        use("Chat", 60)
        try await load()
        model.leave(try item("Chat"), source)
        XCTAssertNil(model.asked)
        XCTAssertEqual(source.leftAlone, ["app.Chat"])
        model.start(.worth)
        XCTAssertNil(model.asked, "Nor when the panel is opened anew")
        model.takeBack(source)
        XCTAssertEqual(model.asked?.name, "Chat")
        XCTAssertEqual(source.leftAlone, [])
    }

    func testWhatSmartCategoriesSortedIsListedAlsoWhenNotUsed() async throws {
        source.smartCategories.putBack(SmartRecord(key: "app.Feed", name: "Feed", bundleId: "app.Feed", host: nil, suggested: .distraction, sure: 97,
                                                   reason: "Late at night", hours: nil, status: .applied, decidedAt: .now))
        try await load()
        let sorted = model.sortedForUser(source)
        XCTAssertEqual(sorted.map(\.name), ["Feed"])
        XCTAssertEqual(sorted.first?.suggestion?.reason, "Late at night")
        model.refuseSmart(try XCTUnwrap(sorted.first), source)
        XCTAssertTrue(model.sortedForUser(source).isEmpty)
        model.takeBack(source)
        XCTAssertEqual(model.sortedForUser(source).map(\.name), ["Feed"])
    }

    /// Setting one aside or leaving it is a step too: "2 of 3", not "1 of 2".
    func testSkippingMovesOnAndCanBeTakenBack() async throws {
        use("Editor", 90)
        use("Chat", 60)
        use("Notes", 30)
        try await load()
        model.sort(try item("Editor"), as: .focus, source)
        model.skip(try item("Chat"))
        XCTAssertEqual([model.progress.now, model.progress.of], [3, 3])
        XCTAssertNil(model.toast, "Its undo would have been the one before")
        model.takeBack(source)
        XCTAssertEqual(model.asked?.name, "Chat")
        XCTAssertEqual(try item("Editor").row.classification, .focus, "Only the skip was taken back")
        model.leave(try item("Chat"), source)
        XCTAssertEqual([model.progress.now, model.progress.of], [3, 3])
        model.takeBack(source)
        model.takeBack(source)
        XCTAssertEqual(model.asked?.name, "Editor")
    }

    /// The menu keeps its way back for long. What was said in the window since is newer.
    func testUndoLeavesANewerDecisionAlone() async throws {
        use("Chat", 60)
        use("Editor", 90)
        try await load()
        model.sort(try item("Editor"), as: .focus, source)
        model.sort(try item("Chat"), as: .focus, source)
        let window = AppsPageModel()
        await window.load(source)
        window.sort(try XCTUnwrap(window.items.first { $0.name == "Chat" }), as: .distraction, source)
        model.takeBack(source)
        XCTAssertEqual(source.classifier.classify(bundleId: "app.Chat", windowTitle: nil, url: nil), .distraction)
        XCTAssertEqual(source.classifier.classify(bundleId: "app.Editor", windowTitle: nil, url: nil), .neutral, "The one before it goes back instead")
        XCTAssertFalse(model.canUndo)
    }

    func testAskedForTheGuessesComeFirst() async throws {
        use("Editor", 90)
        use("Brief", 2)
        source.smartCategories.putBack(SmartRecord(key: "app.Brief", name: "Brief", bundleId: "app.Brief", host: nil, suggested: .focus, sure: 50, reason: "Maybe",
                                                   hours: nil, status: .needsYou, decidedAt: .now))
        try await load()
        XCTAssertEqual(model.asked?.name, "Editor")
        model.start(.guesses)
        XCTAssertEqual(model.left.map(\.name), ["Brief", "Editor"])
        model.reopened()
        XCTAssertEqual(model.pass, .guesses, "It isn't done")
        model.skip(try item("Brief"))
        model.skip(try item("Editor"))
        model.reopened()
        XCTAssertEqual(model.asked?.name, "Editor", "A new round when it was")
        // Left alone, its guess is gone everywhere, and comes back with it.
        model.leave(try item("Brief"), source)
        XCTAssertTrue(source.smartCategories.needsYou.isEmpty)
        XCTAssertNil(source.smartCategories.suggestion(for: "app.Brief"))
        XCTAssertNil(source.smartCategories.banner)
        model.takeBack(source)
        XCTAssertEqual(source.smartCategories.needsYou.map(\.name), ["Brief"])
    }

    func testAPartOfASiteIsAddedFromTheSearch() async throws {
        try await load()
        let part = try XCTUnwrap(RuleGuess.address("reddit.com/r/swift"))
        XCTAssertEqual(part.kind, .urlPrefix)
        model.add(part.pattern, part.kind, as: .focus, source)
        XCTAssertEqual(source.classifier.classify(bundleId: "", windowTitle: nil, url: "https://www.reddit.com/r/swift/new"), .focus)
        XCTAssertNotEqual(source.classifier.classify(bundleId: "", windowTitle: nil, url: "https://www.reddit.com/r/all"), .focus)
        XCTAssertEqual(RuleGuess.address("https://github.com/a/b?c=d")?.pattern, "github.com", "A pasted page means its site")
        XCTAssertNil(RuleGuess.address("two words"))
        model.takeBack(source)
        XCTAssertNotEqual(source.classifier.classify(bundleId: "", windowTitle: nil, url: "https://www.reddit.com/r/swift/new"), .focus)
    }
}
