import Foundation

/// Watches for the moment, says the one line, and then looks whether it helped.
@MainActor
final class PushCoordinator {
    /// What it goes by right now.
    struct Moment {
        var now: Date
        /// The distraction in front, "" for one that isn't to be named. Nil: something else, or nobody's there.
        var place: String?
        var isAtWork = false
        /// In a session, on a break or in a call: other rules hold there.
        var isElsewhere = false
        var toolWorks = false
    }

    var readDay: (Date) async -> RidgeReport? = { _ in nil }
    var goal: (Date) -> TimeInterval = { FocusGoal.seconds(on: $0) }
    var isDayOff: (Date) -> Bool = { !StreakCalculator.counts($0) }
    /// Offers the card. `shown` is called when it's really on screen.
    var present: (PushLine, _ minutes: Int, _ fill: Double) -> Void = { _, _, _ in }
    var log: (String, String?) -> Void = { DecisionLog.shared.record(.push, $0, detail: $1) }

    private(set) var memory: PushMemory
    private let defaults: UserDefaults
    private var watcher = PushWatcher()
    /// Offered, not on screen yet.
    private var offered: (line: PushLine.Kind, day: Date, without: PushHistory)?
    /// On screen or just answered: whether they get back to work is being watched.
    private var judging: (until: Date, worked: TimeInterval, last: Date, without: PushHistory)?
    /// The read after a long drift, for tests to wait on.
    private(set) var considering: Task<Void, Never>?

    init(defaults: UserDefaults) {
        self.defaults = defaults
        memory = .load(defaults)
    }

    /// The three cards this one took the place of go quiet, once. They're
    /// still in Settings for whoever wants them.
    static func retireOlderCards(_ defaults: UserDefaults) {
        guard !defaults.bool(forKey: "push.retiredOlder") else { return }
        defaults.set(true, forKey: "push.retiredOlder")
        for key in [HabitSettings.autoStartOffer] + PickUpSettings.offByDefault { defaults.set(false, forKey: key) }
    }

    func observe(_ moment: Moment) {
        judge(moment)
        guard HabitSettings.isOn(HabitSettings.push, defaults), !moment.isElsewhere else { return watcher.reset() }
        guard let drift = watcher.observe(moment.place, at: moment.now) else { return }
        considering = Task { await consider(drift, moment) }
    }

    private func consider(_ drift: PushWatcher.Drift, _ moment: Moment) async {
        guard let report = await readDay(moment.now) else { return }
        let goal = goal(report.today.day), day = report.today.day
        if let silence = PushRules.silence(report, goal: goal, memory: memory, toolWorks: moment.toolWorks, isDayOff: isDayOff(day), now: moment.now) {
            return log("silent", silence.rawValue)
        }
        let without = memory.without(report.known.days)
        guard memory.helps(without: without) else {
            memory.rest(from: moment.now)
            memory.save(defaults)
            return log("rests", nil)
        }
        let line = PushLine.choose(report, goal: goal, place: drift.place, last: memory.records.last?.line, now: moment.now)
        offered = (line.kind, day, without)
        present(line, report.known.suggestion().minutes, min(1, report.today.worked / goal))
    }

    /// It's on screen.
    func shown(at now: Date) {
        guard let offered else { return }
        self.offered = nil
        memory.records.append(.init(day: offered.day, at: now, line: offered.line))
        memory.save(defaults)
        judging = (now.addingTimeInterval(PushRules.backWithin), 0, now, offered.without)
        log("shown", offered.line.rawValue)
    }

    func answered(used: Bool) {
        guard used, let last = memory.records.indices.last else { return }
        memory.records[last].used = true
        memory.save(defaults)
    }

    /// A minute of work within ten minutes is being back at it, pressed or not.
    private func judge(_ moment: Moment) {
        guard var going = judging else { return }
        // The tracker may look seldom; what's between two far looks isn't known.
        if moment.isAtWork { going.worked += min(moment.now.timeIntervalSince(going.last), PushRules.gap) }
        going.last = moment.now
        judging = going
        let isBack = going.worked >= PushRules.backWork
        guard isBack || moment.now >= going.until else { return }
        judging = nil
        guard let last = memory.records.indices.last else { return }
        memory.records[last].back = isBack
        memory.save(defaults)
        log(isBack ? "back" : "notBack", memory.records[last].line.rawValue)
    }

    /// "Erase all data".
    func erase() {
        memory = PushMemory()
        defaults.removeObject(forKey: PushMemory.key)
        watcher.reset()
        offered = nil
        judging = nil
    }
}
