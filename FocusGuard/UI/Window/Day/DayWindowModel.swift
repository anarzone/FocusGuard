import SwiftUI

/// What the window shows of the day and the week, and what its buttons do to it.
@MainActor
@Observable
final class DayWindowModel {
    private(set) var page: RidgePage?
    private(set) var week: RidgeWeek?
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
    @ObservationIgnored private var loading = 0

    func load(_ appState: AppState, week wantsWeek: Bool = false, now: Date = .now) async {
        loading += 1
        let turn = loading, runs = WaitLog.shared.runs, waits = WaitLog.shared.records, date = date
        appState.refreshDay(now: now)
        let fresh = await appState.stats.ridgePage(date, now: now, runs: runs, waits: waits)
        // Another day was stepped to meanwhile.
        guard turn == loading else { return }
        if page != fresh { page = fresh }
        guard wantsWeek || week == nil else { return }
        let days = await appState.stats.ridgeWeek(now: now, runs: runs, waits: waits)
        if week != days { week = days }
    }

    // MARK: Which day

    func go(to day: Date?, _ appState: AppState) {
        let today = appState.day?.today.day
        date = day.map { $0 >= today ?? .distantFuture } == true ? nil : day
        Task { await load(appState) }
    }

    func step(_ days: Int, _ appState: AppState) {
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
        let text: String
        switch classification {
        case .focus:       text = String(localized: "\(name) counts as work now, on earlier days too.", comment: "An app or a site")
        case .neutral:     text = String(localized: "\(name) counts as neither now, on earlier days too.", comment: "An app or a site that's neither work nor a distraction")
        case .distraction: text = String(localized: "\(name) counts as a distraction now, on earlier days too.", comment: "An app or a site")
        }
        show(text, before: answering ? answer(key, leaveIt: false) : nil)
        redraw(appState)
    }

    func leaveAlone(_ key: String, _ appState: AppState) {
        undo = nil
        show(String(localized: "\(name(key)) stays as it is. It won't ask again.", comment: "An app or a site"), before: answer(key, leaveIt: true))
        redraw(appState)
    }

    var canUndo: Bool { undo != nil || toast?.before != nil }

    func takeBack(_ appState: AppState) {
        if let undo { appState.classifier.undo(undo) }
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
            await load(appState, week: true)
        }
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
