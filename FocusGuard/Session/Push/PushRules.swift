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
    /// One place names the run when most of it was there.
    static let mostly = 0.6
    /// Pushes to judge it by, and long drifts without one to judge against.
    static let enough = 8
    static let enoughWithout = 5
    /// No better than saying nothing: how long it then says nothing.
    static let restDays = 30
    /// Close enough to the goal for that to be the thing to say.
    static let nearGoal: TimeInterval = 90 * 60

    /// Why it stays quiet, for the log.
    enum Silence: String {
        case off, resting, alreadyToday, goalReached, dayOff, late, toolWorks
    }

    static func silence(_ report: RidgeReport, goal: TimeInterval, memory: PushMemory, toolWorks: Bool, isDayOff: Bool, now: Date) -> Silence? {
        if let until = memory.restsUntil, now < until { return .resting }
        if memory.records.contains(where: { $0.day == report.today.day }) { return .alreadyToday }
        if toolWorks { return .toolWorks }
        if isDayOff { return .dayOff }
        if goal <= 0 || report.today.worked >= goal { return .goalReached }
        // Past the hours they ever work at, the day is over, goal or not.
        if let window = report.window, now.timeIntervalSince(report.start) > window.upperBound { return .late }
        return nil
    }
}

/// Follows a run of distractions as it happens, and says once when it's long.
struct PushWatcher {
    struct Drift: Equatable {
        let since: Date
        /// "x.com", when most of it was there.
        let place: String?
    }

    private var since: Date?
    private var last: Date?
    private var places: [String: TimeInterval] = [:]
    private var isTold = false

    /// - Parameter place: the distraction in front, "" for one that isn't to be named. Nil: something else is.
    mutating func observe(_ place: String?, at now: Date) -> Drift? {
        if let last, now.timeIntervalSince(last) > PushRules.gap { reset() }
        guard let place else { return nil }
        places[place, default: 0] += last.map { now.timeIntervalSince($0) } ?? 0
        last = now
        let start = since ?? now
        since = start
        guard !isTold, now.timeIntervalSince(start) >= PushRules.after else { return nil }
        isTold = true
        let top = places.max { $0.value < $1.value }, all = places.values.reduce(0, +)
        return Drift(since: start, place: top.flatMap { $0.value >= all * PushRules.mostly && !$0.key.isEmpty ? $0.key : nil })
    }

    mutating func reset() { self = PushWatcher() }
}

/// Long drifts on a day, and how many of them ended in work by themselves:
/// what a push has to beat.
struct PushHistory: Equatable, Sendable {
    var times = 0
    var back = 0

    static func + (a: PushHistory, b: PushHistory) -> PushHistory { PushHistory(times: a.times + b.times, back: a.back + b.back) }

    static func read(_ pieces: [RidgeInput.Piece]) -> PushHistory {
        var history = PushHistory(), run: (start: TimeInterval, end: TimeInterval)?, isCounted = false
        for piece in pieces where piece.kind == .distraction {
            if let going = run, piece.start - going.end <= PushRules.gap { run = (going.start, piece.end) } else { (run, isCounted) = ((piece.start, piece.end), false) }
            guard let run, !isCounted, run.end - run.start >= PushRules.after else { continue }
            isCounted = true
            let from = run.start + PushRules.after, to = from + PushRules.backWithin
            let worked = RidgeMath.total(pieces.filter { $0.kind == .work }) { max(0, min($0.end, to) - max($0.start, from)) }
            history.times += 1
            if worked >= PushRules.backWork { history.back += 1 }
        }
        return history
    }
}

/// The pushes so far and what came of them.
struct PushMemory: Codable, Equatable {
    struct Record: Codable, Equatable {
        /// The user's own day.
        let day: Date
        let at: Date
        let line: PushLine.Kind
        /// They pressed Start.
        var used = false
        /// At work within ten minutes. Nil: not known yet, or the app was quit.
        var back: Bool?
    }

    var records: [Record] = []
    var restsUntil: Date?
    /// After a rest it's judged afresh.
    var countsFrom: Date?

    var judged: [Record] { records.filter { $0.back != nil && $0.at >= countsFrom ?? .distantPast } }
    var wentBack: Int { judged.filter { $0.back == true }.count }

    /// Whether it does better than saying nothing. True until there's enough to tell.
    func helps(without: PushHistory) -> Bool {
        guard judged.count >= PushRules.enough, without.times >= PushRules.enoughWithout else { return true }
        return Double(wentBack) / Double(judged.count) > Double(without.back) / Double(without.times)
    }

    /// Long drifts on days nothing was said.
    func without(_ days: [RidgeDay]) -> PushHistory {
        let said = Set(records.map(\.day))
        return days.filter { !said.contains($0.day) }.reduce(PushHistory()) { $0 + $1.drifts }
    }

    mutating func rest(from now: Date, calendar: Calendar = .current) {
        restsUntil = calendar.startOfDay(PushRules.restDays, from: now)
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
