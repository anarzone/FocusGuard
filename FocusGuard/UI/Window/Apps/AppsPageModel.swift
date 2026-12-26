import SwiftData
import SwiftUI

/// What the page's model needs of the app.
@MainActor
protocol AppsPageSource: AnyObject {
    var container: ModelContainer { get }
    var classifier: Classifier { get }
    var stats: StatsStore { get }
    var windowPages: WindowPageCache { get }
    var smartCategories: SmartCategories { get }
    /// Smart categories, while they're built and unlocked.
    var smartShown: SmartCategories? { get }
    var limitsNow: [LimitStatus] { get }
    /// What the user said to leave as it is: it isn't asked about.
    var leftAlone: Set<String> { get }
    func leaveAlone(_ key: String, _ leaves: Bool)
    /// Something counts as something else now.
    func dayChanged()
}

extension AppState: AppsPageSource {
    var smartShown: SmartCategories? { AppsSitesPage.smart(self) }
    var limitsNow: [LimitStatus] { limits.activeStatuses }
    func dayChanged() { refreshDay(force: true) }
    var leftAlone: Set<String> { RidgeMemory.load().leftAlone }
    func leaveAlone(_ key: String, _ leaves: Bool) {
        var memory = RidgeMemory.load()
        if leaves { memory.leaveAlone(key) } else { memory.forget(key) }
        memory.save()
    }
}

/// What Apps & Sites shows, in the window and beside the menu, and what its
/// buttons do. Every change can be taken back, one after the other.
@MainActor
@Observable
final class AppsPageModel {
    /// The window has three ranges and the last days' picture. The menu is
    /// about today, with the time in sessions, and reads only that.
    enum Place { case window, menu }
    let place: Place

    init(_ place: Place = .window) {
        self.place = place
        range = place == .menu ? .today : .week
    }

    private(set) var items: [AppsItem] = []
    private(set) var rules: [RuleItem] = []
    private(set) var lately: RidgeLately?
    /// Today's moments, for the menu.
    private(set) var today: RidgePage?
    /// Smart categories' guesses about what wasn't used in this range.
    private var waiting: [AppsItem] = []
    /// What was to be left as it is.
    private var leftAlone: Set<String> = []
    private(set) var hasLoaded = false
    private(set) var range: AppsRange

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
        /// The app, the site or the rule it was about.
        let pattern: String
        let kind: RuleMatchKind
        let name: String
        /// What the rules for it said right after.
        let left: [String]
        /// Nothing was changed but the round: it was set aside.
        var isSkip = false
        /// False when Strict refuses.
        let back: @MainActor () -> Bool
    }
    private var changes: [Change] = []
    var canUndo: Bool { !changes.isEmpty }

    // MARK: Sorting, one at a time

    private(set) var pass: AppsQueue.Pass = .worth
    /// Set aside for now, by key.
    private var skipped: Set<String> = []
    /// Answered since the first question of this round, for "2 of 5".
    private(set) var answered: Set<String> = []
    /// They answered at least one: that's what "Sort your apps" asks for.
    private(set) var hasAnswered = false

    var queue: AppsQueue { AppsQueue(items, waiting: waiting, leftAlone: leftAlone, range: range) }
    /// What's worth asking comes first, also when it turned up during another
    /// pass. Except for the guesses: whoever asked for those gets them first.
    private var inPass: [AppsItem] {
        let queue = queue
        switch pass {
        case .worth:         return queue.worth
        case .small, .check: return queue.worth + queue[pass]
        case .guesses:       return queue.worth.filter { $0.suggestion != nil } + queue.guesses + queue.worth.filter { $0.suggestion == nil }
        }
    }
    /// "2 of 5": one set aside or left as it is still counts.
    var progress: (now: Int, of: Int) { (answered.count + skippedCount + 1, answered.count + inPass.count) }
    /// What's still to be asked, most time first.
    var left: [AppsItem] { inPass.filter { !skipped.contains($0.id) } }
    var asked: AppsItem? { left.first }
    /// Set aside and still not sorted.
    var skippedCount: Int { inPass.filter { skipped.contains($0.id) }.count }

    /// What the panel is about: the one picked, or the next to sort. One without
    /// a rule that nothing knows any more: back to sorting.
    var looked: AppsItem? {
        switch picked {
        case .item(let key): return item(key) ?? asked
        case .rule:          return nil
        case nil:            return asked
        }
    }
    var isAsking: Bool {
        guard case .item(let key) = picked else { return true }
        return item(key) == nil
    }

    func start(_ pass: AppsQueue.Pass) {
        self.pass = pass
        skipped = []
        changes.removeAll(where: \.isSkip)
        answered = []
        picked = nil
    }

    /// The menu was opened with the panel still in it. A round of guesses goes
    /// on where it was; one that's done, or was about today, starts over.
    func reopened() {
        if pass == .worth || left.isEmpty { start(.worth) }
    }

    func skip(_ item: AppsItem) {
        guard skipped.insert(item.id).inserted else { return }
        // ⌘Z takes back the last thing they did, and this was it.
        toast = nil
        keep(Change(pattern: item.target, kind: item.isSite ? .host : .bundleId, name: item.name, left: [], isSkip: true) { [weak self] in
            self?.skipped.remove(item.id)
            return true
        })
    }

    /// Shows an app or a site this may not have read itself.
    func look(at item: AppsItem) {
        if seen[item.id] == nil { seen[item.id] = item }
        picked = .item(item.id)
    }

    // MARK: Reading

    @ObservationIgnored private var loading = 0
    /// Every app and site read so far: one that's picked stays known when
    /// another range is shown, in which it wasn't used.
    @ObservationIgnored private var seen: [String: AppsItem] = [:]
    /// The change being made is its own: `redraw` reads once for it.
    @ObservationIgnored private var isChanging = false
    @ObservationIgnored private var redrawing: Task<Void, Never>?

    /// Something was sorted, here or elsewhere, or a session ended.
    func totalsChanged(_ appState: any AppsPageSource) {
        guard !isChanging else { return }
        Task { await load(appState) }
    }

    func show(_ range: AppsRange, _ appState: any AppsPageSource) async {
        self.range = range
        if let cached = appState.windowPages.apps[range] { items = cached }
        await load(appState)
    }

    func load(_ appState: any AppsPageSource, now: Date = .now) async {
        loading += 1
        let turn = loading, range = range
        if place == .menu { return await loadToday(appState, turn: turn, now: now) }
        if items.isEmpty, let cached = appState.windowPages.apps[range] { items = cached }
        readRules(appState)
        let lately = await appState.stats.ridgeLately(now: now, runs: WaitLog.shared.runs)
        guard turn == loading else { return }
        let usage = await appState.stats.usageRows(from: Self.start(range, now: now, day: lately.start), to: now, limit: AppsModelBuilder.usageLimit)
        // Another range was picked, or something was sorted meanwhile.
        guard turn == loading else { return }
        let fresh = AppsModelBuilder.items(rows: usage, classifier: appState.classifier, smart: appState.smartShown)
        appState.windowPages.apps[range] = fresh
        if self.lately != lately { self.lately = lately }
        take(fresh, appState)
    }

    /// The menu's: a day is quick to read, and its rows have the time in
    /// sessions, which the window's don't: they're not kept with those.
    private func loadToday(_ appState: any AppsPageSource, turn: Int, now: Date) async {
        readRules(appState)
        let page = await appState.stats.ridgePage(nil, now: now, runs: WaitLog.shared.runs, waits: [])
        guard turn == loading else { return }
        let usage = await appState.stats.appUsage(from: page.start, to: now, limit: AppsModelBuilder.usageLimit)
        guard turn == loading else { return }
        if today != page { today = page }
        let own = usage.filter { $0.bundleId != ActivityTracker.selfBundleId || $0.host != nil }
        take(AppsModelBuilder.items(rows: own, classifier: appState.classifier, smart: appState.smartShown), appState)
    }

    private func take(_ fresh: [AppsItem], _ appState: any AppsPageSource) {
        if items != fresh { items = fresh }
        for item in fresh { seen[item.id] = item }
        readRules(appState)
        hasLoaded = true
    }

    /// When an app or a site was in front today, for lighting it up in the
    /// menu's picture.
    func moments(_ key: String) -> [RidgeTrace.Span] {
        RidgeTrace.Span.merged((today?.pieces ?? []).filter { $0.key == key }.map { .init(start: $0.start, end: $0.end) }, gap: 5 * 60, least: 20)
    }

    /// What smart categories sorted on their own, newest first.
    func sortedForUser(_ appState: any AppsPageSource) -> [AppsItem] {
        (appState.smartShown?.sortedForYou ?? []).map { item(about: $0, appState) }
    }

    /// One of smart categories' records, with today's time if it has any.
    private func item(about record: SmartRecord, _ appState: any AppsPageSource) -> AppsItem {
        if let used = items.first(where: { $0.id == record.key }) { return used }
        let c = appState.classifier.classify(bundleId: record.host == nil ? record.key : "", windowTitle: nil, url: record.host.map { "https://\($0)" })
        let row = UsageRow(id: record.key, name: record.name, bundleId: record.bundleId, host: record.host, seconds: 0, classification: c)
        return AppsModelBuilder.items(rows: [row], classifier: appState.classifier, smart: appState.smartShown).first
            ?? AppsItem(row: row, source: .none, ruleKind: nil)
    }

    private func readRules(_ appState: any AppsPageSource) {
        let descriptor = FetchDescriptor<AppRule>(sortBy: [SortDescriptor(\.priority, order: .reverse)])
        let fresh = RuleItemBuilder.items(rules: Persistence.fetch(appState.container.mainContext, descriptor), limits: appState.limitsNow)
        if rules != fresh { rules = fresh }
        let used = Set(items.map(\.id))
        let guesses = (appState.smartShown?.needsYou ?? []).filter { !used.contains($0.key) }.map { item(about: $0, appState) }
        if waiting != guesses { waiting = guesses }
        forgetOutdated(appState)
        let left = appState.leftAlone
        if leftAlone != left { leftAlone = left }
    }

    /// Today is the user's own day: at 1:00 it still began yesterday.
    static func start(_ range: AppsRange, now: Date, day: Date?, calendar: Calendar = .current) -> Date {
        range == .today ? day ?? range.start(now: now, calendar: calendar) : range.start(now: now, calendar: calendar)
    }

    // MARK: Finding

    /// The one looked at. Without time when it wasn't used in this range.
    func item(_ key: String) -> AppsItem? {
        if let used = items.first(where: { $0.id == key }) ?? waiting.first(where: { $0.id == key }) { return used }
        if let before = seen[key] {
            var item = AppsItem(row: before.row.counted(seconds: 0), source: before.source, ruleKind: before.ruleKind)
            item.suggestion = before.suggestion
            item.perVideo = before.perVideo
            item.rulePattern = before.rulePattern
            return item
        }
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

    func sort(_ item: AppsItem, as classification: Classification, _ appState: any AppsPageSource) {
        let wasAsked = picked == nil && asked?.id == item.id
        // Their answer to a guess: it isn't suggested again.
        let guess = item.source == .none ? item.suggestion : nil
        change(item.target, item.isSite ? .host : .bundleId, name: item.name, says: AppsPageWords.sorted(item.name, as: classification), appState) {
            guard let undo = appState.classifier.sort(item.target, isSite: item.isSite, as: classification) else { return nil }
            if let guess { appState.smartCategories.noteAccepted(guess) }
            return {
                guard appState.classifier.undo(undo) else { return false }
                if let guess { appState.smartCategories.putBack(guess) }
                return true
            }
        }
        guard wasAsked, self.item(item.id)?.source == .user else { return }
        hasAnswered = true
        noteAnswered(item)
    }

    /// The last one of a round: the next question starts another.
    private func noteAnswered(_ item: AppsItem) {
        if left.isEmpty { answered = [] } else { answered.insert(item.id) }
    }

    /// Adds a site that wasn't used yet, or a part of one.
    func add(_ address: String, _ kind: RuleMatchKind = .host, as classification: Classification, _ appState: any AppsPageSource) {
        change(address, kind, name: address, says: AppsPageWords.sorted(address, as: classification, kind: kind), appState) {
            appState.classifier.sort(address, kind, as: classification).map { undo in { appState.classifier.undo(undo) } }
        }
    }

    /// A rule was made in the sheet: it's taken back like any other change.
    func added(_ rule: NewRuleSheet.Saved, _ appState: any AppsPageSource) {
        change(rule.pattern, rule.kind, name: rule.name, says: AppsPageWords.sorted(rule.name, as: rule.classification, kind: rule.kind), appState) {
            { appState.classifier.undo(rule.undo) }
        }
    }

    /// Forgets what the user said: FocusGuard's own rule is back, or none.
    func forget(_ item: AppsItem, _ appState: any AppsPageSource) {
        change(item.target, item.isSite ? .host : .bundleId, name: item.name, says: String(localized: "\(item.name) is back to how it was.", comment: "An app or a site"), appState) {
            forget(item.target, item.isSite ? .host : .bundleId, appState)
        }
    }

    /// It stays as it is and isn't asked about again, nor its guess offered.
    func leave(_ item: AppsItem, _ appState: any AppsPageSource) {
        let wasAsked = picked == nil && asked?.id == item.id
        change(item.target, item.isSite ? .host : .bundleId, name: item.name,
               says: String(localized: "\(item.name) stays as it is. It won't ask again.", comment: "An app or a site"), appState) {
            appState.leaveAlone(item.target, true)
            return {
                appState.leaveAlone(item.target, false)
                return true
            }
        }
        if wasAsked { noteAnswered(item) }
    }

    /// Undoes what smart categories did on their own.
    func refuseSmart(_ item: AppsItem, _ appState: any AppsPageSource) {
        change(item.target, item.isSite ? .host : .bundleId, name: item.name, says: String(localized: "\(item.name) is back to how it was.", comment: "An app or a site"), appState) {
            refuseSmart(item.target, appState)
        }
    }

    func change(_ rule: RuleItem, to classification: Classification, _ appState: any AppsPageSource) {
        let name = rule.kind == .titleRegex ? TitleRule.readable(rule.pattern) : rule.title
        change(rule.pattern, rule.kind, name: name, says: AppsPageWords.sorted(name, as: classification, kind: rule.kind), appState) {
            appState.classifier.sort(rule.pattern, rule.kind, as: classification).map { undo in { appState.classifier.undo(undo) } }
        }
    }

    func remove(_ rule: RuleItem, _ appState: any AppsPageSource) {
        change(rule.pattern, rule.kind, name: rule.title,
               says: String(localized: "The rule for \(rule.title) is gone.", comment: "A rule about an app, a site or a window title"), appState) {
            // Smart categories remember that it was taken back, and don't try again.
            rule.source == .smart ? refuseSmart(rule.pattern, appState) ?? forget(rule.pattern, rule.kind, appState)
                : forget(rule.pattern, rule.kind, appState)
        }
        if picked == .rule(rule.id), !rules.contains(where: { $0.id == rule.id }) { picked = nil }
    }

    private func forget(_ pattern: String, _ kind: RuleMatchKind, _ appState: any AppsPageSource) -> (@MainActor () -> Bool)? {
        guard let undo = appState.classifier.forget(pattern, kind) else { return nil }
        // Smart categories had sorted it before the user did: their rule is back.
        if let record = appState.smartCategories.record(for: pattern) { appState.smartCategories.restore(record) }
        return { appState.classifier.undo(undo) }
    }

    /// By their own record, whether or not it's shown here right now.
    private func refuseSmart(_ key: String, _ appState: any AppsPageSource) -> (@MainActor () -> Bool)? {
        guard let record = appState.smartCategories.record(for: key), record.status == .applied, appState.smartCategories.undo(record) else { return nil }
        return {
            appState.smartCategories.putBack(record)
            return true
        }
    }

    /// The last change goes back; pressed again, the one before it.
    func takeBack(_ appState: any AppsPageSource) {
        forgetOutdated(appState)
        guard let change = changes.last else { return }
        isChanging = true
        let isBack = change.back()
        isChanging = false
        guard isBack else { return refuse(change.name) }
        changes.removeLast()
        skipped = skipped.filter { item($0)?.target != change.pattern }
        toast = nil
        guard !change.isSkip else { return picked = nil }
        answered = answered.filter { item($0)?.target != change.pattern }
        follow(change.pattern, appState)
        // Back in front of them, if they were looking at another one.
        if picked != nil, item(change.pattern) != nil { picked = .item(change.pattern) }
        redraw(appState)
    }

    /// Makes a change, says so, and keeps the way back.
    /// - Parameter make: hands back how to undo it. Nil when Strict refuses.
    private func change(_ pattern: String, _ kind: RuleMatchKind, name: String, says text: String, _ appState: any AppsPageSource,
                        make: () -> (@MainActor () -> Bool)?) {
        isChanging = true
        let back = make()
        isChanging = false
        guard let back else { return refuse(name) }
        keep(Change(pattern: pattern, kind: kind, name: name, left: appState.classifier.ruleState(pattern, kind), back: back))
        show(Toast(text: text))
        follow(pattern, appState)
        redraw(appState)
    }

    private func keep(_ change: Change) {
        changes.append(change)
        if changes.count > Self.kept { changes.removeFirst() }
    }

    /// Something was said about the same app elsewhere since then, in the
    /// window or in the day: that's newer, and undoing this would wipe it.
    private func forgetOutdated(_ appState: any AppsPageSource) {
        var checked: Set<String> = []
        for change in changes.reversed() where !change.isSkip {
            guard checked.insert("\(change.kind.rawValue) \(change.pattern)").inserted,
                  appState.classifier.ruleState(change.pattern, change.kind) != change.left else { continue }
            changes.removeAll { !$0.isSkip && $0.kind == change.kind && $0.pattern == change.pattern }
        }
    }

    /// The rows it's about count as their rules say from now on, at once. The
    /// numbers follow when they've been read again.
    private func follow(_ pattern: String, _ appState: any AppsPageSource) {
        let smart = appState.smartShown, host = pattern.split(separator: "/").first.map(String.init) ?? pattern
        func fresh(_ item: AppsItem) -> AppsItem {
            guard item.target == pattern || item.row.host.map({ Classifier.host($0, matches: host) }) == true else { return item }
            let c = appState.classifier.classify(bundleId: item.isSite ? "" : item.row.bundleId, windowTitle: nil, url: item.row.host.map { "https://\($0)" })
            return AppsModelBuilder.items(rows: [item.row.counted(as: c)], classifier: appState.classifier, smart: smart).first ?? item
        }
        items = items.map(fresh)
        seen = seen.mapValues(fresh)
        readRules(appState)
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

    private func redraw(_ appState: any AppsPageSource) {
        // What's being read is from before the change.
        loading += 1
        // Several answers in a row are read once.
        redrawing?.cancel()
        redrawing = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            // The classifier's word that totals changed reaches the store first.
            await appState.stats.forgetPastDays()
            guard !Task.isCancelled else { return }
            // The rows first: the day's rules go back weeks.
            await load(appState)
            guard !Task.isCancelled else { return }
            appState.dayChanged()
        }
    }
}

extension UsageRow {
    /// The same, as something else or for another time.
    func counted(as classification: Classification? = nil, seconds: TimeInterval? = nil) -> UsageRow {
        UsageRow(id: id, name: name, bundleId: bundleId, host: host, seconds: seconds ?? self.seconds,
                 classification: classification ?? self.classification, inSession: seconds == nil ? inSession : 0)
    }
}
