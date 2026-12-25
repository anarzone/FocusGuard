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
        let ends = days.flatMap(\.stretches).filter { $0.held >= RidgeRules.endedAfter }.compactMap(\.endedBy)
        let neutral = Dictionary(grouping: ends.filter { $0.kind == .neutral && !leftAlone.contains($0.key) }, by: \.key)
        guard let top = neutral.max(by: { ($0.value.count, $1.key) < ($1.value.count, $0.key) }),
              top.value.count >= RidgeRules.askTimes,
              Double(top.value.count) / Double(ends.count) >= RidgeRules.askShare,
              let back = RidgeMath.median(top.value.map(\.seconds)) else { return nil }
        return Question(key: top.key, ended: top.value.count, of: ends.count, back: back)
    }

    /// Whether there are enough days to say what's usual.
    var knowsUsual: Bool { days.count >= RidgeRules.namingDays }

    /// The usual time at work by `seconds` into the day.
    func usual(by seconds: TimeInterval) -> TimeInterval? {
        guard knowsUsual else { return nil }
        return days.reduce(0) { $0 + $1.worked(until: seconds) } / Double(days.count)
    }

    var usualDay: TimeInterval? {
        knowsUsual ? days.reduce(0) { $0 + $1.worked } / Double(days.count) : nil
    }

    /// How long answers sit on a usual day.
    var usualSat: TimeInterval {
        days.isEmpty ? 0 : days.reduce(0) { $0 + $1.sat } / Double(days.count)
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
            /// Nothing fits before it.
            case afterCall
        }

        let minutes: Int
        let reason: Reason
    }

    /// - Parameter untilCall: how long until the next call, when there is one.
    func suggestion(untilCall: TimeInterval? = nil) -> Suggestion {
        let habit = lengths.filter { $0.started >= RidgeRules.tries && $0.share >= RidgeRules.finished }
            .max { ($0.started, $1.minutes) < ($1.started, $0.minutes) }
        let free = untilCall.map { $0 / 60 } ?? .infinity
        if free < Double(RidgeRules.shortest) { return Suggestion(minutes: RidgeRules.shortest, reason: .afterCall) }
        guard let habit else { return Suggestion(minutes: RidgeRules.shortest, reason: .start) }
        return free < Double(habit.minutes) ? Suggestion(minutes: RidgeRules.shortest, reason: .beforeCall)
            : Suggestion(minutes: habit.minutes, reason: .habit)
    }
}
