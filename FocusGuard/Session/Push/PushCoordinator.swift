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
        /// Someone touched the Mac just now, or a video plays.
        var isPresent = true

        var isRight: Bool { place != nil && !isElsewhere && !toolWorks && isPresent }
    }

    enum Outcome { case shown, waiting, tooSoon, notAllowed }

    var readDay: (Date) async -> RidgeReport? = { _ in nil }
    /// How it went before there were pushes, up to the day of the first.
    var readBefore: (Date) async -> PushTally? = { _ in nil }
    var goal: (Date) -> TimeInterval = { FocusGoal.seconds(on: $0) }
    var isDayOff: (Date) -> Bool = { !StreakCalculator.counts($0) }
    /// When the evening line is due, if there's one.
    var eveningDue: (RidgeReport) -> Date? = { _ in nil }
    /// The length to offer. Nil: a meeting is about to start.
    var length: (RidgeKnown, Date) -> Int? = { known, _ in known.suggestion().minutes }
    /// Things may have changed while the day was read.
    var currentMoment: () -> Moment?  = { nil }
    var present: (PushLine, PushWatcher.Drift, _ minutes: Int, _ fill: Double) -> Outcome = { _, _, _, _ in .notAllowed }
    var withdraw: () -> Void = {}
    var log: (String, String?) -> Void = { DecisionLog.shared.record(.push, $0, detail: $1) }

    private(set) var memory: PushMemory
    private let defaults: UserDefaults
    private var watcher = PushWatcher()
    private var nextTry: Date = .distantPast
    private var isConsidering = false
    /// Offered, not on screen yet.
    private var offered: (line: PushLine.Kind, day: String)?
    /// Offered or on screen, not answered.
    private var isOut = false
    /// Whether they get back to work is being watched.
    private var judging: (until: Date, worked: TimeInterval, last: Date, wasAtWork: Bool)?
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
        // Back at it, or a session began: there's nothing left to say.
        if isOut, moment.isAtWork || moment.isElsewhere {
            isOut = false
            offered = nil
            withdraw()
        }
        guard HabitSettings.isOn(HabitSettings.push, defaults), !moment.isElsewhere else { return watcher.reset() }
        guard let drift = watcher.observe(moment.place, at: moment.now), moment.isRight, moment.now >= nextTry, !isConsidering else { return }
        isConsidering = true
        considering = Task {
            await consider(drift, moment.now)
            isConsidering = false
        }
    }

    private func consider(_ drift: PushWatcher.Drift, _ now: Date) async {
        nextTry = now.addingTimeInterval(PushRules.retry)
        guard let report = await readDay(now) else { return }
        // A session, a tool or work itself may have come up while it read.
        guard currentMoment()?.isRight ?? true else { return nextTry = now.addingTimeInterval(PushRules.gap) }
        let goal = goal(report.today.day)
        if let silence = PushRules.silence(report, goal: goal, memory: memory, isDayOff: isDayOff(report.today.day), evening: eveningDue(report), now: now) {
            watcher.finish()
            return log("silent", silence.rawValue)
        }
        guard let minutes = length(report.known, now) else { return }
        let line = PushLine.choose(report, goal: goal, drift: drift, last: memory.records.last?.line, now: now)
        offered = (line.kind, HabitFormat.dayKey(report.today.day))
        isOut = true
        switch present(line, drift, minutes, min(1, report.today.worked / goal)) {
        case .shown:
            shown(at: now)
        case .waiting:
            // A shared screen may outlast it: then the drift gets another, if it does too.
            break
        case .tooSoon:
            (offered, isOut) = (nil, false)
        case .notAllowed:
            (offered, isOut) = (nil, false)
            watcher.finish()
            log("silent", PushRules.Silence.notAllowed.rawValue)
        }
    }

    /// It's on screen.
    func shown(at now: Date) {
        guard let offered else { return }
        self.offered = nil
        watcher.finish()
        memory.records.append(.init(day: offered.day, at: now, line: offered.line))
        memory.save(defaults)
        judging = (now.addingTimeInterval(PushRules.backWithin), 0, now, false)
        log("shown", offered.line.rawValue)
        if memory.before == nil { Task { await noteBefore() } }
    }

    /// The first card's day stays the end of it, however late this is read:
    /// the app may have been quit in the middle.
    private func noteBefore() async {
        guard let first = memory.records.first, let before = await readBefore(first.at), memory.before == nil, !memory.records.isEmpty else { return }
        memory.before = before
        memory.save(defaults)
    }

    func answered(used: Bool) {
        isOut = false
        guard used, let last = memory.records.indices.last else { return }
        memory.records[last].used = true
        memory.save(defaults)
    }

    /// A minute of work within ten minutes is being back at it, pressed or not.
    private func judge(_ moment: Moment) {
        guard var going = judging else { return }
        // Only between two looks that both found work: what a sleeping Mac or
        // a glance leaves in between isn't known to be any.
        let step = min(moment.now, going.until).timeIntervalSince(going.last)
        if moment.isAtWork, going.wasAtWork, step > 0, moment.now.timeIntervalSince(going.last) <= PushRules.gap { going.worked += step }
        going.last = moment.now
        going.wasAtWork = moment.isAtWork
        judging = going
        let isBack = going.worked >= PushRules.backWork
        guard isBack || moment.now >= going.until else { return }
        judging = nil
        guard let last = memory.records.indices.last else { return }
        memory.records[last].back = isBack
        log(isBack ? "back" : "notBack", memory.records[last].line.rawValue)
        if let why = memory.needsRest {
            memory.rest(why, from: moment.now)
            log("rests", why.rawValue)
        }
        memory.save(defaults)
    }

    /// "Erase all data".
    func erase() {
        memory = PushMemory()
        defaults.removeObject(forKey: PushMemory.key)
        watcher.reset()
        offered = nil
        judging = nil
        isOut = false
    }
}
