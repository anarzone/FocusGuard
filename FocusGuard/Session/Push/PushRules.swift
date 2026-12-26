import Foundation

/// When FocusGuard speaks up outside a session: after ten minutes in a row on
/// distractions, while the day's goal is open, at most once a day.
///
/// Measured on 75 real days, that's about 1.3 times a week, and they were back
/// at work by themselves within ten minutes in 3 of 16. After five minutes it
/// was a coin toss. Going by "not working" alone mostly caught waits on a tool.
enum PushRules {
    static let after: TimeInterval = 10 * 60
    /// Looking elsewhere for less than this doesn't end the run.
    static let gap: TimeInterval = 60
    /// Back at it: this much work within this long.
    static let backWork: TimeInterval = 60
    static let backWithin: TimeInterval = 10 * 60
    /// One place names the run when nearly all of it was there.
    static let nearlyAll = 0.9
    /// Nobody to speak to: no input for this long, and no video keeping the screen awake.
    static let present: TimeInterval = 60
    /// Something stood in the way: this long before the same drift is looked at again.
    static let retry: TimeInterval = 5 * 60
    /// Pushes to judge it by, and long drifts from before it to judge against.
    static let enough = 8
    static let enoughBefore = 5
    /// In a row with no answer and no way back to work.
    static let letGo = 4
    static let restDays = 30
    static let letGoRestDays = 14
    /// Close enough to the goal for that to be the thing to say.
    static let nearGoal: TimeInterval = 90 * 60

    /// Why it stays quiet for the rest of a drift, for the log.
    enum Silence: String {
        case resting, alreadyToday, goalReached, dayOff, late, notAllowed
    }

    static func silence(_ report: RidgeReport, goal: TimeInterval, memory: PushMemory, isDayOff: Bool, evening: Date? = nil, now: Date) -> Silence? {
        if let until = memory.restsUntil, now < until { return .resting }
        if memory.records.last?.day == HabitFormat.dayKey(report.today.day) { return .alreadyToday }
        if isDayOff { return .dayOff }
        if goal <= 0 || report.today.worked >= goal { return .goalReached }
        // The evening line speaks of the goal too.
        if let evening, now > evening.addingTimeInterval(-EveningCoordinator.apart) { return .late }
        // Past the hours they ever work at, the day is over, goal or not.
        if let window = report.window, now.timeIntervalSince(report.start) > window.upperBound { return .late }
        return nil
    }
}

/// Follows a run of distractions as it happens.
struct PushWatcher {
    struct Drift: Equatable {
        let minutes: Int
        /// "x.com", when it was nearly all there and still is.
        let place: String?
    }

    private var since: Date?
    private var last: Date?
    private var places: [String: TimeInterval] = [:]
    private var isDone = false

    /// Long enough, at every look until `finish`.
    /// - Parameter place: the distraction in front, "" for one that isn't to be named. Nil: something else is.
    mutating func observe(_ place: String?, at now: Date) -> Drift? {
        if let last, now.timeIntervalSince(last) > PushRules.gap { self = PushWatcher() }
        guard let place else { return nil }
        places[place, default: 0] += last.map { now.timeIntervalSince($0) } ?? 0
        last = now
        let start = since ?? now, length = now.timeIntervalSince(start)
        since = start
        guard !isDone, length >= PushRules.after else { return nil }
        return Drift(minutes: Int(length / 60), place: !place.isEmpty && (places[place] ?? 0) >= length * PushRules.nearlyAll ? place : nil)
    }

    /// Nothing more to say about this run.
    mutating func finish() { isDone = true }
    mutating func reset() { self = PushWatcher() }
}

/// A long drift on a past day, as the push would have met it.
struct PushDrift: Equatable, Sendable {
    /// From the day's start.
    let at: TimeInterval
    /// Time at work by then.
    let worked: TimeInterval
    let isBack: Bool

    /// Where a tool was still working, it's the moment that ended, as the push waits for it too.
    static func read(_ pieces: [RidgeInput.Piece], runs: [RidgeInput.Run]) -> [PushDrift] {
        var spans: [(start: TimeInterval, end: TimeInterval)] = []
        for piece in pieces where piece.kind == .distraction {
            if let last = spans.last, piece.start - last.end <= PushRules.gap { spans[spans.count - 1].end = piece.end } else { spans.append((piece.start, piece.end)) }
        }
        let work = pieces.filter { $0.kind == .work }
        return spans.compactMap { span in
            var at = span.start + PushRules.after
            while let run = runs.first(where: { $0.start <= at && $0.end > at }) { at = run.end }
            guard at <= span.end else { return nil }
            func worked(_ from: TimeInterval, _ to: TimeInterval) -> TimeInterval { RidgeMath.total(work) { max(0, min($0.end, to) - max($0.start, from)) } }
            return PushDrift(at: at, worked: worked(0, at), isBack: worked(at, at + PushRules.backWithin) >= PushRules.backWork)
        }
    }
}

/// How often they went back to work, of how many times.
struct PushTally: Codable, Equatable, Sendable {
    var times = 0
    var back = 0
    var share: Double { times > 0 ? Double(back) / Double(times) : 0 }

    /// One a day at most, with the goal open and within the hours they work, as the push itself.
    mutating func add(_ drifts: [PushDrift], goal: TimeInterval, until end: TimeInterval?) {
        guard let first = drifts.first(where: { $0.worked < goal && $0.at <= end ?? .infinity }) else { return }
        times += 1
        if first.isBack { back += 1 }
    }
}

/// The pushes so far and what came of them.
struct PushMemory: Codable, Equatable {
    struct Record: Codable, Equatable {
        /// The user's own day, "2026-12-26": the same one in any time zone.
        let day: String
        let at: Date
        let line: PushLine.Kind
        /// They pressed Start.
        var used = false
        /// At work within ten minutes. Nil: not known yet, or the app was quit.
        var back: Bool?
    }

    enum Rest: String, Codable { case letGo, noHelp }

    var records: [Record] = []
    var restsUntil: Date?
    var restsFor: Rest?
    /// After a rest it's judged afresh.
    var countsFrom: Date?
    /// Before there were pushes: what it has to beat. Read once, at the first
    /// one. Later days are no measure: the drifts left on them are the ones it kept quiet about.
    var before: PushTally?

    var judged: [Record] { records.filter { $0.back != nil && $0.at >= countsFrom ?? .distantPast } }
    var after: PushTally { PushTally(times: judged.count, back: judged.filter { $0.back == true }.count) }

    /// Whether it should say nothing for a while, and why.
    var needsRest: Rest? {
        let last = judged.suffix(PushRules.letGo)
        if last.count == PushRules.letGo, last.allSatisfy({ !$0.used && $0.back == false }) { return .letGo }
        guard after.times >= PushRules.enough, let before, before.times >= PushRules.enoughBefore else { return nil }
        return after.share > before.share ? nil : .noHelp
    }

    mutating func rest(_ why: Rest, from now: Date, calendar: Calendar = .current) {
        restsUntil = calendar.startOfDay(why == .letGo ? PushRules.letGoRestDays : PushRules.restDays, from: now)
        restsFor = why
        countsFrom = restsUntil
    }

    // MARK: Kept on this Mac

    static let key = "push.memory"
    static let kept = 60

    static func load(_ defaults: UserDefaults) -> PushMemory {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(PushMemory.self, from: $0) } ?? PushMemory()
    }

    func save(_ defaults: UserDefaults) {
        var memory = self
        memory.records = Array(records.suffix(Self.kept))
        if let data = try? JSONEncoder().encode(memory) { defaults.set(data, forKey: Self.key) }
    }
}
