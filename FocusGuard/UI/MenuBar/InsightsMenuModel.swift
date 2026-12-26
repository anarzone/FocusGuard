import SwiftUI

/// What the menu's Insights shows: any day, or any week. Kept while the menu
/// is closed, so it opens on the last numbers instead of on nothing.
@MainActor
@Observable
final class InsightsMenuModel {
    enum Range: Hashable { case day, week }

    var range = Range.day
    private(set) var day: InsightsDay?
    /// The day's apps and sites, each with the rule behind it.
    private(set) var apps: [AppsItem] = []
    private(set) var week: InsightsWeek?
    /// Days in a row the goal was reached, up to yesterday, by the same days
    /// as the week's. Read after the week: it can go back two months.
    private(set) var streak: Int?
    /// Nil is today, whichever day that is by now.
    private(set) var date: Date?
    /// 0 is this week, -1 the one before.
    private(set) var weekOffset = 0
    /// What was said on the last days, so as not to say it every day.
    private var memory = RidgeMemory.load()
    /// Another day or week was asked for: what's shown is still the one before.
    private(set) var isWaiting = false
    /// Sorted here since the day was read.
    private var sorted: [String: Classification] = [:]
    @ObservationIgnored private var loading = 0
    @ObservationIgnored private var loadedAt: Date?
    /// The week was asked for from outside: opening doesn't go back to today.
    @ObservationIgnored private var isAskedFor = false

    // MARK: Opening

    /// It opens on today, as it always did.
    func opened() {
        defer { isAskedFor = false }
        guard !isAskedFor else { return }
        if range != .day || date != nil { isWaiting = true }
        (range, date, weekOffset) = (.day, nil, 0)
    }

    /// The menu was opened with the panel still in it: a day that was picked
    /// stays for a while, but not until the next morning.
    func reopened(now: Date = .now) {
        if let loadedAt, now.timeIntervalSince(loadedAt) > Self.stays { opened() }
    }
    private static let stays: TimeInterval = 10 * 60

    /// Opens on a week: the coach's is the one before this.
    func ask(forWeek offset: Int) {
        (range, weekOffset, isAskedFor, isWaiting) = (.week, offset, true, true)
    }

    /// Before the panel is first opened, so that it doesn't open empty.
    func prepare(_ appState: any AppsPageSource) async {
        if day == nil { await load(appState) }
        guard week == nil, range == .day else { return }
        let fresh = await appState.stats.insightsWeek(.now, now: .now, runs: WaitLog.shared.runs, waits: WaitLog.shared.records)
        if week == nil, weekOffset == 0 { week = fresh }
        if streak == nil { await readStreak(appState, now: .now, calendar: .current) }
    }

    // MARK: Reading

    func load(_ appState: any AppsPageSource, now: Date = .now, calendar: Calendar = .current) async {
        loading += 1
        let kept = RidgeMemory.load()
        if memory != kept { memory = kept }
        let turn = loading, runs = WaitLog.shared.runs, waits = WaitLog.shared.records
        switch range {
        case .day:
            let fresh = await appState.stats.insightsDay(date, now: now, runs: runs, waits: waits, calendar: calendar)
            // Another day was asked for meanwhile.
            guard turn == loading else { return }
            if day != fresh { day = fresh }
            if !sorted.isEmpty { sorted = [:] }
            let items = AppsModelBuilder.items(rows: InsightsDay.usage(fresh.page), classifier: appState.classifier, smart: appState.smartShown)
            if apps != items { apps = items }
        case .week:
            let at = calendar.date(byAdding: .weekOfYear, value: weekOffset, to: now) ?? now
            let fresh = await appState.stats.insightsWeek(at, now: now, runs: runs, waits: waits, calendar: calendar)
            guard turn == loading else { return }
            if week != fresh { week = fresh }
        }
        loadedAt = now
        if isWaiting { isWaiting = false }
        if range == .week, weekOffset == 0 { await readStreak(appState, now: now, calendar: calendar) }
    }

    /// Two weeks at a time, and only on while none of their days broke it.
    private func readStreak(_ appState: any AppsPageSource, now: Date, calendar: Calendar) async {
        let turn = loading
        var worked: [Date: TimeInterval] = [:], back = 0, count = 0
        while back < StreakCalculator.lookbackDays {
            let (today, days) = await appState.stats.ridgeWorked(back: back, now: now, runs: WaitLog.shared.runs, calendar: calendar)
            guard turn == loading, !days.isEmpty else { return }
            worked.merge(days) { _, new in new }
            back += days.count
            // Midday of the user's today: at 1:00 the calendar is a day ahead.
            count = StreakCalculator.streak(focusByDay: worked, now: today.addingTimeInterval(12 * 3600), calendar: calendar)
            if count < worked.keys.filter({ StreakCalculator.counts($0, calendar: calendar) }).count { break }
        }
        if streak != count { streak = count }
    }

    // MARK: Sorting

    /// What an app or a site counted as that day; at once after it was sorted here.
    func classification(_ item: AppsItem) -> Classification { sorted[item.id] ?? item.row.classification }

    func sort(_ item: AppsItem, as classification: Classification, with apps: AppsPageModel, _ appState: any AppsPageSource) {
        apps.sort(item, as: classification, appState)
        // Strict refused.
        guard apps.toast?.canUndo == true else { return }
        // What's being read is from before it.
        loading += 1
        sorted[item.id] = classification
    }

    // MARK: Which day, which week

    func go(to day: Date?, today: Date?) {
        let asked = day.map { $0 >= today ?? .distantFuture } == true ? nil : day
        if asked != date || range != .day { isWaiting = true }
        date = asked
        range = .day
    }

    func step(_ days: Int, today: Date?, calendar: Calendar = .current) {
        guard let from = date ?? today ?? day?.page.day.day else { return }
        go(to: calendar.startOfDay(days, from: from), today: today)
    }

    func stepWeek(_ weeks: Int) {
        let offset = min(0, max(-Self.weeks, weekOffset + weeks))
        guard offset != weekOffset else { return }
        weekOffset = offset
        isWaiting = true
    }

    /// A year back; Free keeps 30 days.
    func canGoBack(historyStart: Date?, now: Date = .now, calendar: Calendar = .current) -> Bool {
        switch range {
        case .day:
            let earliest = max(historyStart ?? .distantPast, calendar.date(byAdding: .weekOfYear, value: -Self.weeks, to: now) ?? .distantPast)
            guard let shown = date ?? day?.page.day.day else { return false }
            return calendar.startOfDay(-1, from: shown) >= calendar.startOfDay(for: earliest)
        case .week:
            // By the offset: the week shown may still be the one before it.
            guard weekOffset > -Self.weeks, let at = calendar.date(byAdding: .weekOfYear, value: weekOffset - 1, to: now),
                  let first = calendar.dateInterval(of: .weekOfYear, for: at)?.start else { return false }
            return first >= historyStart ?? .distantPast
        }
    }

    private static let weeks = 52

    /// The same in the window.
    var target: DayTarget { range == .day ? DayTarget(day: date) : DayTarget(range: .week, back: -weekOffset) }

    /// What's shown, for exporting it: days by the user's own hours, up to now.
    func shown(now: Date = .now) -> (from: Date, to: Date)? {
        guard !isWaiting else { return nil }
        switch range {
        case .day:  return day.map { ($0.page.start, $0.page.isToday ? now : $0.page.end) }
        case .week: return week.map { ($0.span.start, $0.span.end) }
        }
    }

    // MARK: Said about the day

    /// The same finding the window has. Its question is left out: the Apps
    /// panel next door asks.
    func finding(_ known: RidgeKnown) -> RidgeFinding? {
        guard let page = day?.page else { return nil }
        return RidgeFinding.all(on: page.day, known: known, saidLately: memory.saidLately(on: page.day.day)).first { $0.kind != .question }
    }

    /// It was on screen today: another has its turn tomorrow.
    func noteSaid(_ kind: RidgeFinding.Kind) {
        guard let page = day?.page, page.isToday else { return }
        memory = .load()
        guard memory.said[kind.rawValue] != page.day.day else { return }
        memory.note(kind, on: page.day.day)
        memory.save()
    }
}

/// What the pointer is on in Insights. On its own, so that only the picture
/// beside it is drawn again.
@MainActor
@Observable
final class InsightsPointer {
    private(set) var spans: [RidgeTrace.Span] = []
    @ObservationIgnored private var key: String?

    func entered(_ key: String, _ spans: [RidgeTrace.Span]) {
        self.key = key
        self.spans = spans
    }

    func left(_ key: String) { if self.key == key { clear() } }

    func clear() {
        key = nil
        spans = []
    }
}

/// What the Insights panel and the picture beside it share.
@MainActor
struct InsightsMenuLight {
    let model: InsightsMenuModel
    let pointer: InsightsPointer
    /// Only for today, the day the picture shows.
    var lights: [RidgeTrace.Span] { model.range == .day && model.day?.page.isToday == true ? pointer.spans : [] }
}
