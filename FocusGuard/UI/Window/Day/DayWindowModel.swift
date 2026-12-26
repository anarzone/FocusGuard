import SwiftUI

/// What the window shows of the day and the week, and what its buttons do to it.
@MainActor
@Observable
final class DayWindowModel {
    enum Range: Hashable {
        case day, week, month
        var unit: Calendar.Component { self == .month ? .month : .weekOfYear }
    }

    private(set) var range = Range.day
    /// The day with its sessions.
    private(set) var day: InsightsDay?
    var page: RidgePage? { day?.page }
    /// The week or the month that's shown.
    private(set) var span: InsightsWeek?
    var week: RidgeWeek? { span?.week }
    /// How many weeks or months back it is.
    private(set) var back = 0
    /// Another one was asked for: what's shown is still the one before.
    private(set) var isWaiting = false
    /// Time at work in each of the last weeks, oldest first, this one last.
    /// Nil until they're read.
    private(set) var weeks: [WeekTotal]?
    private(set) var memory = RidgeMemory.load()
    /// Nil is today, whichever day that is by now.
    private(set) var date: Date?
    /// "notion.so is work", with the way back.
    private(set) var toast: Toast?

    struct Toast: Equatable {
        let id = UUID()
        let text: String
        /// The memory from before, when this was an answer to the question.
        fileprivate let before: RidgeMemory?
        static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
    }

    @ObservationIgnored private var undo: Classifier.SortUndo?
    /// What it's about.
    @ObservationIgnored private var sortedKey: String?
    @ObservationIgnored private var loading = 0
    /// This week and this month as last read.
    @ObservationIgnored private var lastRead: [Range: InsightsWeek] = [:]

    func load(_ appState: AppState, now: Date = .now) async {
        loading += 1
        let turn = loading, runs = WaitLog.shared.runs, waits = WaitLog.shared.records, date = date, range = range
        appState.refreshDay(now: now)
        // The menu's Insights says things too, and Settings forgets some.
        let kept = RidgeMemory.load()
        if memory != kept { memory = kept }
        let fresh = await appState.stats.insightsDay(date, now: now, runs: runs, waits: waits)
        // Another day was stepped to meanwhile.
        guard turn == loading else { return }
        if day != fresh { day = fresh }
        guard range != .day else { return isWaiting = false }
        let stats = appState.stats, at = Calendar.current.date(byAdding: range.unit, value: -back, to: now) ?? now
        let unread = await stats.ridgeUnread(range.unit, at, now: now)
        for from in stride(from: 0, to: unread.count, by: StatsStore.ridgeStep) {
            guard turn == loading else { return }
            await stats.ridgeKeep(Array(unread[from..<min(unread.count, from + StatsStore.ridgeStep)]), now: now, runs: runs)
        }
        var whole = await stats.insightsSpan(range.unit, at, now: now, runs: runs, waits: waits)
        guard turn == loading else { return }
        if let start = Entitlements.shared.historyStart() { whole = whole.clipped(from: start) }
        if span != whole { span = whole }
        if back == 0 { lastRead[range] = whole }
        isWaiting = false
        if range == .month { await readWeeks(appState, now: now, runs: runs, turn: turn) }
    }

    /// The last eight weeks, a step at a time.
    private func readWeeks(_ appState: AppState, now: Date, runs: [RunRecord], turn: Int) async {
        let calendar = Calendar.current, start = Entitlements.shared.historyStart() ?? .distantPast
        var totals: [Date: TimeInterval] = [:], back = 0, current: Date?
        while back < Self.weekCount * 7 {
            let (today, days) = await appState.stats.ridgeWorked(back: back, now: now, runs: runs)
            guard turn == loading, !days.isEmpty else { return }
            current = calendar.dateInterval(of: .weekOfYear, for: today)?.start
            for (day, worked) in days where day >= start {
                // Half a week isn't a short one: Free starts with its first whole one.
                guard let week = calendar.dateInterval(of: .weekOfYear, for: day)?.start, week >= start else { continue }
                totals[week, default: 0] += worked
            }
            back += days.count
        }
        guard let current else { return }
        // An earlier day may be the one that's open.
        totals[current, default: 0] += (page?.isToday == true ? page?.day.worked : appState.day?.today.worked) ?? 0
        let first = calendar.date(byAdding: .weekOfYear, value: 1 - Self.weekCount, to: current) ?? current
        let fresh = totals.filter { $0.key >= first }.map { WeekTotal(start: $0.key, focus: $0.value, isCurrent: $0.key == current) }.sorted { $0.start < $1.start }
        // Weeks before the app was there aren't weeks without work.
        let shown = Array(fresh.drop { $0.focus < 60 })
        if weeks != shown { weeks = shown }
    }
    private static let weekCount = 8

    // MARK: Which day, week or month

    func show(_ range: Range, _ appState: AppState) {
        guard range != self.range || back != 0 else { return }
        self.range = range
        back = 0
        span = remembered(range, appState)
        isWaiting = range != .day && span == nil
        Task { await load(appState) }
    }

    func go(to day: Date?, _ appState: AppState) {
        let today = appState.day?.today.day
        date = day.map { $0 >= today ?? .distantFuture } == true ? nil : day
        range = .day
        back = 0
        Task { await load(appState) }
    }

    /// What another part of the app asked for. While a session runs that's
    /// today: a week would hide its countdown, and the way back with it.
    func show(_ target: DayTarget, _ appState: AppState) {
        guard target.range != .day else { return go(to: target.day, appState) }
        guard appState.sessionManager.currentSession == nil else { return go(to: nil, appState) }
        if target.back == 0 { span = remembered(target.range, appState) } else if range != target.range || back != target.back { span = nil }
        range = target.range
        back = target.back
        isWaiting = span == nil
        Task { await load(appState) }
    }

    /// This week or month as it was last read today: never a week's numbers
    /// for a month, nor last month's on the 1st.
    private func remembered(_ range: Range, _ appState: AppState) -> InsightsWeek? {
        lastRead[range].flatMap { $0.week.today == appState.day?.today.day ? $0 : nil }
    }

    /// What's shown, for exporting it: by the user's own hours, up to now.
    func shown(now: Date = .now) -> DateInterval? {
        guard !isWaiting else { return nil }
        guard range == .day else { return span?.span }
        return page.map { DateInterval(start: $0.start, end: max($0.start, $0.isToday ? now : $0.end)) }
    }

    /// The week that starts on `week`, from the month's bars.
    func go(toWeek week: Date, _ appState: AppState) {
        let calendar = Calendar.current, today = appState.day?.today.day ?? .now
        guard let current = calendar.dateInterval(of: .weekOfYear, for: today)?.start else { return }
        if range != .week { span = nil }
        range = .week
        back = max(0, calendar.dateComponents([.weekOfYear], from: week, to: current).weekOfYear ?? 0)
        isWaiting = true
        Task { await load(appState) }
    }

    /// Free keeps 30 days; the arrow stops there.
    func canGoBack(historyStart: Date?) -> Bool {
        guard let historyStart else { return true }
        let start = Calendar.current.startOfDay(for: historyStart)
        if range == .day { return page.map { $0.day.day > start } ?? true }
        return !isWaiting && (week?.dates.first).map { $0 > start } ?? false
    }
    var canGoOn: Bool { range == .day ? date != nil : back > 0 }

    func step(_ days: Int, _ appState: AppState) {
        guard range == .day else {
            back = max(0, back - days)
            isWaiting = true
            Task { await load(appState) }
            return
        }
        // From the day asked for last, which may still be loading.
        guard let from = date ?? appState.day?.today.day ?? page?.day.day else { return }
        go(to: Calendar.current.startOfDay(days, from: from), appState)
    }

    // MARK: Sorting

    func name(_ key: String) -> String { page?.names[key]?.name ?? week?.names[key]?.name ?? Self.appName(key) }
    func isSite(_ key: String) -> Bool { page?.names[key]?.isSite ?? week?.names[key]?.isSite ?? (NSWorkspace.shared.urlForApplication(withBundleIdentifier: key) == nil && key.contains(".")) }

    /// An app only earlier days know, by its own name.
    static func appName(_ key: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: key) else { return key }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    func sort(_ key: String, as classification: Classification, answering: Bool = false, _ appState: AppState) {
        let name = name(key)
        guard let undo = appState.classifier.sort(key, isSite: isSite(key), as: classification) else {
            self.undo = nil
            show(String(localized: "\(name) stays blocked until this Strict session ends.", comment: "An app or a site"))
            return
        }
        self.undo = undo
        sortedKey = key
        show(AppsPageWords.sorted(name, as: classification), before: answering ? answer(key, leaveIt: false) : nil)
        redraw(appState)
    }

    func leaveAlone(_ key: String, _ appState: AppState) {
        undo = nil
        show(String(localized: "\(name(key)) stays as it is. It won't ask again.", comment: "An app or a site"), before: answer(key, leaveIt: true))
        redraw(appState)
    }

    var canUndo: Bool { undo != nil || toast?.before != nil }

    func takeBack(_ appState: AppState) {
        if let undo, let key = sortedKey, !appState.classifier.undo(undo) {
            self.undo = nil
            show(String(localized: "\(name(key)) stays blocked until this Strict session ends.", comment: "An app or a site"))
            return
        }
        if let before = toast?.before {
            memory = .load()
            memory.takeBack(to: before)
            memory.save()
        }
        undo = nil
        toast = nil
        redraw(appState)
    }

    /// Returns the memory from before, for the way back.
    private func answer(_ key: String, leaveIt: Bool) -> RidgeMemory {
        // Settings writes to it too.
        memory = .load()
        let before = memory
        memory.answered(key, leaveIt: leaveIt, now: .now)
        memory.save()
        return before
    }

    /// Something with no way back.
    func say(_ text: String) {
        undo = nil
        show(text)
    }

    private func show(_ text: String, before: RidgeMemory? = nil) {
        let toast = Toast(text: text, before: before)
        self.toast = toast
        Task {
            try? await Task.sleep(for: .seconds(12))
            if self.toast == toast {
                self.toast = nil
                undo = nil
            }
        }
    }

    private func redraw(_ appState: AppState) {
        Task {
            // The classifier's word that totals changed reaches the store first.
            await appState.stats.forgetPastDays()
            appState.refreshDay(force: true)
            await load(appState)
        }
    }

    // MARK: Sessions

    func rename(_ summary: SessionSummary, to name: String, _ appState: AppState) {
        if let session = appState.session(summary.modelID) { appState.sessionManager.rename(session, to: name) }
        Task { await load(appState) }
    }

    /// Its activity stays; how often a length is finished was counted with it.
    func delete(_ summary: SessionSummary, _ appState: AppState) {
        if let session = appState.session(summary.modelID) { appState.sessionManager.delete(session) }
        redraw(appState)
    }

    // MARK: Findings

    /// The day's findings, the one to say first; the question only today.
    func findings(_ known: RidgeKnown) -> [RidgeFinding] {
        guard let page else { return [] }
        return RidgeFinding.all(on: page.day, known: known, saidLately: memory.saidLately(on: page.day.day))
            .filter { page.isToday || $0.kind != .question }
    }

    /// It was on screen today: it makes way for another tomorrow.
    func noteSaid(_ kind: RidgeFinding.Kind) {
        guard let page, page.isToday, kind != .question, memory.said[kind.rawValue] != page.day.day else { return }
        memory = .load()
        memory.note(kind, on: page.day.day)
        memory.save()
    }
}
