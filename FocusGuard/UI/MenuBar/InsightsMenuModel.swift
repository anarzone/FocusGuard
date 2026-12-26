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
    /// Nil is today, whichever day that is by now.
    private(set) var date: Date?
    /// 0 is this week, -1 the one before.
    private(set) var weekOffset = 0
    /// What was said on the last days, so as not to say it every day.
    private var memory = RidgeMemory.load()
    @ObservationIgnored private var loading = 0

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
            day = fresh
            let items = AppsModelBuilder.items(rows: InsightsDay.usage(fresh.page), classifier: appState.classifier, smart: appState.smartShown)
            if apps != items { apps = items }
        case .week:
            let at = calendar.date(byAdding: .weekOfYear, value: weekOffset, to: now) ?? now
            let fresh = await appState.stats.insightsWeek(at, now: now, runs: runs, waits: waits, calendar: calendar)
            guard turn == loading else { return }
            if week != fresh { week = fresh }
        }
    }

    // MARK: Which day, which week

    func go(to day: Date?, today: Date?) {
        date = day.map { $0 >= today ?? .distantFuture } == true ? nil : day
        range = .day
    }

    func step(_ days: Int, today: Date?, calendar: Calendar = .current) {
        guard let from = date ?? today ?? day?.page.day.day else { return }
        go(to: calendar.startOfDay(days, from: from), today: today)
    }

    func stepWeek(_ weeks: Int) { weekOffset = min(0, max(-Self.weeks, weekOffset + weeks)) }

    /// A year back; Free keeps 30 days.
    func canGoBack(historyStart: Date?, now: Date = .now, calendar: Calendar = .current) -> Bool {
        let earliest = max(historyStart ?? .distantPast, calendar.date(byAdding: .weekOfYear, value: -Self.weeks, to: now) ?? .distantPast)
        switch range {
        case .day:
            guard let shown = date ?? day?.page.day.day else { return false }
            return calendar.startOfDay(-1, from: shown) >= calendar.startOfDay(for: earliest)
        case .week:
            guard weekOffset > -Self.weeks, let first = week?.week.dates.first,
                  let before = calendar.date(byAdding: .weekOfYear, value: -1, to: first) else { return false }
            return before >= earliest
        }
    }

    private static let weeks = 52

    /// What's shown, for exporting it: whole days, up to now.
    func shown(now: Date = .now, calendar: Calendar = .current) -> (from: Date, to: Date)? {
        switch range {
        case .day:  return day.map { ($0.page.start, $0.page.isToday ? now : $0.page.end) }
        case .week:
            guard let dates = week?.week.dates, let first = dates.first, let last = dates.last else { return nil }
            return (first, min(now, calendar.startOfDay(1, from: last)))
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
