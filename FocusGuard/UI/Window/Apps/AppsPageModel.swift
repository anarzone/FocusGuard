import SwiftData
import SwiftUI

/// What the new Apps & Sites shows, and what its buttons do. Every change can
/// be taken back, one after the other.
@MainActor
@Observable
final class AppsPageModel {
    private(set) var items: [AppsItem] = []
    private(set) var rules: [RuleItem] = []
    private(set) var lately: RidgeLately?
    private(set) var hasLoaded = false
    private(set) var range: AppsRange = .week

    /// What was picked in the list. Nil: the next one to sort, if any.
    var picked: Picked?
    enum Picked: Equatable {
        /// An app or a site, by the rule or usage key.
        case item(String)
        /// A rule about part of a site or window titles.
        case rule(UUID)
    }

    /// "Slack counts as work now", with the way back.
    private(set) var toast: Toast?
    struct Toast: Equatable {
        let id = UUID()
        let text: String
        var canUndo = true
        static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
    }

    /// One change, and how to take it back.
    private struct Change {
        /// What it was about, to ask about again.
        let key: String?
        let back: @MainActor () -> Void
    }
    private var changes: [Change] = []
    var canUndo: Bool { !changes.isEmpty }

    // MARK: Sorting, one at a time

    private(set) var pass: AppsQueue.Pass = .worth
    /// Set aside for now, by key.
    private(set) var skipped: Set<String> = []
    /// Answered in this pass.
    private(set) var answered: [String] = []

    var queue: AppsQueue { AppsQueue(items, range: range) }
    /// What's still to be asked in this pass, most time first.
    var left: [AppsItem] { queue[pass].filter { !skipped.contains($0.id) && !answered.contains($0.id) } }
    var asked: AppsItem? { left.first }

    func start(_ pass: AppsQueue.Pass) {
        self.pass = pass
        skipped = []
        answered = []
        picked = nil
    }

    func skip(_ item: AppsItem) { skipped.insert(item.id) }

    // MARK: Reading

    @ObservationIgnored private var loading = 0

    func show(_ range: AppsRange, _ appState: AppState) async {
        self.range = range
        if let cached = appState.windowPages.apps[range] { items = cached }
        await load(appState)
    }

    func load(_ appState: AppState, now: Date = .now) async {
        loading += 1
        let turn = loading, range = range
        if items.isEmpty, let cached = appState.windowPages.apps[range] { items = cached }
        readRules(appState)
        async let rows = appState.stats.usageRows(from: Self.start(range, now: now, day: appState.day?.start), to: now, limit: AppsModelBuilder.usageLimit)
        async let days = appState.stats.ridgeLately(now: now, runs: WaitLog.shared.runs)
        let (usage, lately) = await (rows, days)
        // Another range was picked, or something was sorted meanwhile.
        guard turn == loading else { return }
        let fresh = AppsModelBuilder.items(rows: usage, classifier: appState.classifier, smart: AppsSitesPage.smart(appState))
        appState.windowPages.apps[range] = fresh
        if items != fresh { items = fresh }
        if self.lately != lately { self.lately = lately }
        readRules(appState)
        hasLoaded = true
    }

    private func readRules(_ appState: AppState) {
        let descriptor = FetchDescriptor<AppRule>(sortBy: [SortDescriptor(\.priority, order: .reverse)])
        let fresh = RuleItemBuilder.items(rules: Persistence.fetch(appState.container.mainContext, descriptor), limits: appState.limits.activeStatuses)
        if rules != fresh { rules = fresh }
    }

    /// Today is the user's own day: at 1:00 it still began yesterday.
    static func start(_ range: AppsRange, now: Date, day: Date?, calendar: Calendar = .current) -> Date {
        range == .today ? day ?? range.start(now: now, calendar: calendar) : range.start(now: now, calendar: calendar)
    }

    // MARK: Finding

    func item(_ key: String) -> AppsItem? {
        if let used = items.first(where: { $0.id == key }) { return used }
        // It has a rule and wasn't used: the same page about it, without time.
        guard let rule = rules.first(where: { ($0.kind == .host || $0.kind == .bundleId) && $0.pattern == key }) else { return nil }
        let row = UsageRow(id: key, name: rule.title, bundleId: rule.kind == .host ? "" : key, host: rule.kind == .host ? key : nil,
                           seconds: 0, classification: rule.classification)
        return AppsItem(row: row, source: rule.source, ruleKind: rule.kind, rulePattern: key)
    }

    /// A rule about part of an app or a site decides some of its time.
    func hasNarrowerRule(_ item: AppsItem) -> Bool {
        rules.contains { rule in
            rule.kind == .titleRegex || (rule.kind == .urlPrefix && item.row.host.map { Classifier.url("https://\(rule.pattern)", matchesPrefix: $0) } == true)
        }
    }

    // MARK: Changing

    /// Returns false when Strict keeps it blocked.
    @discardableResult
    func sort(_ item: AppsItem, as classification: Classification, _ appState: AppState) -> Bool {
        let key = item.target, name = item.name
        let wasAsked = picked == nil && asked?.id == item.id
        guard let undo = appState.classifier.sort(key, isSite: item.isSite, as: classification) else {
            refuse(name)
            return false
        }
        // Their answer to a guess: it isn't suggested again.
        let guess = item.source == .none ? item.suggestion : nil
        if let guess { appState.smartCategories.accept(guess, as: classification) }
        if wasAsked { answered.append(item.id) }
        // At once; the numbers follow.
        items = items.map { $0.id == item.id ? $0.sorted(as: classification) : $0 }
        note(AppsPageWords.sorted(name, as: classification), key: item.id, appState) {
            appState.classifier.undo(undo)
            if let guess { appState.smartCategories.putBack(guess) }
        }
        return true
    }

    /// Adds a site that wasn't used yet.
    func add(site: String, as classification: Classification, _ appState: AppState) {
        guard let undo = appState.classifier.sort(site, isSite: true, as: classification) else { return refuse(site) }
        note(AppsPageWords.sorted(site, as: classification), key: nil, appState) { appState.classifier.undo(undo) }
    }

    /// Forgets what the user said: FocusGuard's own rule is back, or none.
    func forget(_ item: AppsItem, _ appState: AppState) {
        guard let undo = appState.classifier.forget(item.target, isSite: item.isSite) else { return refuse(item.name) }
        if let record = appState.smartCategories.record(for: item.target) { appState.smartCategories.restore(record) }
        note(String(localized: "\(item.name) is back to how it was.", comment: "An app or a site"), key: nil, appState) { appState.classifier.undo(undo) }
    }

    /// Undoes what smart categories did on their own.
    func refuseSmart(_ item: AppsItem, _ appState: AppState) {
        guard let record = item.suggestion else { return }
        guard appState.smartCategories.undo(record) else { return refuse(item.name) }
        note(String(localized: "\(item.name) is back to how it was.", comment: "An app or a site"), key: nil, appState) { appState.smartCategories.putBack(record) }
    }

    func change(_ rule: RuleItem, to classification: Classification, _ appState: AppState) {
        guard let undo = appState.classifier.sort(rule.pattern, rule.kind, as: classification) else { return refuse(rule.title) }
        note(AppsPageWords.sorted(rule.title, as: classification), key: nil, appState) { appState.classifier.undo(undo) }
    }

    func remove(_ rule: RuleItem, _ appState: AppState) {
        guard let undo = appState.classifier.forget(rule.pattern, rule.kind) else { return refuse(rule.title) }
        if picked == .rule(rule.id) { picked = nil }
        if let record = appState.smartCategories.record(for: rule.pattern) { appState.smartCategories.restore(record) }
        note(String(localized: "The rule for \(rule.title) is gone.", comment: "A rule about an app, a site or a window title"), key: nil, appState) { appState.classifier.undo(undo) }
    }

    /// The last change goes back; pressed again, the one before it.
    func takeBack(_ appState: AppState) {
        guard let change = changes.popLast() else { return }
        change.back()
        if let key = change.key {
            answered.removeAll { $0 == key }
            // Back in front of them, if that's where they said it.
            if picked != nil { picked = .item(key) }
        }
        toast = nil
        redraw(appState)
    }

    private func note(_ text: String, key: String?, _ appState: AppState, back: @escaping @MainActor () -> Void) {
        changes.append(Change(key: key, back: back))
        if changes.count > Self.kept { changes.removeFirst() }
        show(Toast(text: text))
        redraw(appState)
    }

    private func refuse(_ name: String) {
        show(Toast(text: String(localized: "\(name) stays blocked until this Strict session ends.", comment: "An app or a site"), canUndo: false))
    }

    private func show(_ toast: Toast) {
        self.toast = toast
        Task {
            try? await Task.sleep(for: .seconds(12))
            if self.toast == toast { self.toast = nil }
        }
    }

    /// Each keeps how its past visits counted: a page's worth is plenty.
    private static let kept = 50

    private func redraw(_ appState: AppState) {
        // What's being read is from before the change.
        loading += 1
        readRules(appState)
        Task {
            // The classifier's word that totals changed reaches the store first.
            await appState.stats.forgetPastDays()
            appState.refreshDay(force: true)
            await load(appState)
        }
    }
}

extension AppsItem {
    /// As the user just sorted it, until the numbers are read again.
    func sorted(as classification: Classification) -> AppsItem {
        var row = UsageRow(id: row.id, name: row.name, bundleId: row.bundleId, host: row.host, seconds: row.seconds, classification: classification)
        row.inSession = self.row.inSession
        return AppsItem(row: row, source: .user, ruleKind: isSite ? .host : .bundleId, rulePattern: target)
    }
}
