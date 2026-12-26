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
        func dayChanged() {}

        init(_ container: ModelContainer, _ defaults: UserDefaults) {
            self.container = container
            classifier = Classifier(context: container.mainContext)
            stats = StatsStore(container: container)
            smartCategories = SmartCategories(container: container, classifier: classifier, optedOut: { [] }, isUnlocked: { _ in true },
                                              startTrial: { _ in }, model: { nil }, defaults: defaults, flagOn: true)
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
        XCTAssertEqual([model.answered.count + 1, model.answered.count + model.left.count], [2, 3])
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
        use("Editor", 90)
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
}
