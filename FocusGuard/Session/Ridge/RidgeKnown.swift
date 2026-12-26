import Foundation

/// What the last working days say about the user. Every part stays empty
/// until there's enough to go by.
struct RidgeKnown: Equatable, Sendable {
    /// Something that counts as neither work nor a distraction, and ends
    /// stretch after stretch: the one thing worth asking about. The answer is
    /// a rule in Apps & Sites, like any other.
    struct Question: Equatable, Sendable {
        let key: String
        let ended: Int
        let of: Int
        /// How soon the user is usually back.
        let back: TimeInterval
    }

    /// One planned length, and how often it ran to the end.
    struct Length: Equatable, Sendable {
        let minutes: Int
        var started = 0
        var finished = 0
        var share: Double { started > 0 ? Double(finished) / Double(started) : 0 }
    }

    var days: [RidgeDay] = []
    var bestHours = RidgeHabit<RidgeBestHours>(found: nil, checks: [])
    var leadsOff = RidgeHabit<RidgeLeadsOff>(found: nil, checks: [])
    var question: Question?
    /// Shortest first.
    var lengths: [Length] = []

    /// - Parameters:
    ///   - days: finished working days, oldest first. Only the last `periodDays` count.
    ///   - leftAlone: what the user said to leave as it is.
    ///   - mayAsk: false for a while after an answer.
    static func make(_ days: [RidgeDay], leftAlone: Set<String> = [], mayAsk: Bool = true) -> RidgeKnown {
        let days = Array(days.suffix(RidgeRules.periodDays))
        var known = RidgeKnown(days: days)
        known.bestHours = .make(days, find: RidgeBestHours.find) { $0.held(on: $1) }
        known.leadsOff = .make(days, find: RidgeLeadsOff.find) { $0.held(on: $1) }
        known.question = mayAsk ? question(days, leftAlone: leftAlone) : nil
        var lengths: [Int: Length] = [:]
        for attempt in days.flatMap(\.tries) {
            lengths[attempt.minutes, default: Length(minutes: attempt.minutes)].started += 1
            if attempt.finished { lengths[attempt.minutes]?.finished += 1 }
        }
        known.lengths = lengths.values.sorted { $0.minutes < $1.minutes }
        return known
    }

    private static func question(_ days: [RidgeDay], leftAlone: Set<String>) -> Question? {
        guard days.count >= RidgeRules.namingDays else { return nil }
        let ends = ends(days)
        var stays: [String: [TimeInterval]] = [:]
        for end in ends where end.kind == .neutral && !leftAlone.contains(end.key) { stays[end.key, default: []].append(end.seconds) }
        guard let key = RidgeMath.most(stays.mapValues(\.count)), let top = stays[key], let back = RidgeMath.median(top) else { return nil }
        let share = Double(top.count) / Double(ends.count)
        guard top.count >= RidgeRules.askTimes, share >= RidgeRules.askShare else { return nil }
        return Question(key: key, ended: top.count, of: ends.count, back: back)
    }

    /// What ended the stretches worth counting, when something on the Mac did.
    private static func ends(_ days: [RidgeDay]) -> [RidgeStretch.End] {
        days.flatMap(\.stretches).filter { $0.held >= RidgeRules.endedAfter }.compactMap(\.endedBy)
    }

    /// How often one app or site ended a stretch. Nil: too seldom to say.
    func ended(by key: String) -> Question? {
        let its = Self.ends(days).filter { $0.key == key }, all = days.flatMap(\.stretches).filter { $0.held >= RidgeRules.endedAfter }.count
        guard its.count >= RidgeRules.endedTimes, let back = RidgeMath.median(its.map(\.seconds)) else { return nil }
        return Question(key: key, ended: its.count, of: all, back: back)
    }

    /// Whether there are enough days to say what's usual.
    var knowsUsual: Bool { days.count >= RidgeRules.namingDays }

    /// The usual time at work by `seconds` into the day.
    func usual(by seconds: TimeInterval) -> TimeInterval? {
        guard knowsUsual else { return nil }
        return RidgeMath.average(days) { $0.worked(until: seconds) }
    }

    var usualDay: TimeInterval? {
        knowsUsual ? RidgeMath.average(days) { $0.worked } : nil
    }

    /// How long answers sit on a usual day.
    var usualSat: TimeInterval {
        RidgeMath.average(days) { $0.sat }
    }

    /// The middle stretch, of those over 5 minutes.
    var middleStretch: TimeInterval? {
        RidgeMath.median(days.flatMap(\.stretches).map(\.held).filter { $0 >= RidgeRules.endedAfter })
    }

    // MARK: How long to go for

    struct Suggestion: Equatable, Sendable {
        enum Reason: Equatable, Sendable {
            /// The length used most, and finished most times.
            case habit
            /// Nothing known yet.
            case start
            /// The habit doesn't fit before the next call; this does.
            case beforeCall
            /// Nothing fits before it: this one, after the call.
            case afterCall
        }

        let minutes: Int
        let reason: Reason
    }

    /// - Parameter untilCall: how long until the next call, when there is one.
    func suggestion(untilCall: TimeInterval? = nil) -> Suggestion {
        // Of two used as often, the shorter: they're in order.
        var habit: Length?
        for length in lengths where length.started >= RidgeRules.tries && length.share >= RidgeRules.finished {
            if length.started > (habit?.started ?? 0) { habit = length }
        }
        let free = untilCall.map { $0 / 60 } ?? .infinity
        if let habit, free >= Double(habit.minutes) { return Suggestion(minutes: habit.minutes, reason: .habit) }
        if free < Double(RidgeRules.shortest) { return Suggestion(minutes: habit?.minutes ?? RidgeRules.shortest, reason: .afterCall) }
        return Suggestion(minutes: RidgeRules.shortest, reason: habit == nil ? .start : .beforeCall)
    }
}
