import Foundation

/// What the rules read about one day: times, kinds, and a key for each app or
/// site. No window titles and no addresses. Times are seconds from
/// the day's start, which is the hour nothing ever happens at, not midnight.
struct RidgeInput: Equatable, Sendable {
    enum Kind: Int, Sendable {
        case work, neutral, distraction, call
    }

    /// Time in one app or site.
    struct Piece: Equatable, Sendable {
        var start: TimeInterval
        var end: TimeInterval
        var kind: Kind
        /// "x.com", or an app's bundle id.
        var key: String

        var seconds: TimeInterval { end - start }
    }

    /// A tool's run, both ends by its own word.
    struct Run: Equatable, Sendable {
        var start: TimeInterval
        var seconds: TimeInterval
        /// The folder it ran in, by name. Empty: the tool didn't say.
        var project = ""

        var end: TimeInterval { start + seconds }
    }

    /// A session with a planned length, and whether it ran that long.
    struct Try: Equatable, Sendable {
        var minutes: Int
        var finished: Bool
    }

    let day: Date
    /// In order, none overlapping.
    var pieces: [Piece]
    var runs: [Run] = []
    var tries: [Try] = []
    /// Now, for a day that isn't over.
    var until: TimeInterval?
    /// How long answers sat that day, where that's already known (the waits,
    /// which the Analyzer shows too). Nil: worked out from the pieces.
    var sat: TimeInterval?
}

/// Work with no more than a minute away in it. Waiting for a tool is left out.
struct RidgeStretch: Equatable, Sendable {
    /// What ended it, when something on the Mac did.
    struct End: Equatable, Sendable {
        let key: String
        let kind: RidgeInput.Kind
        let seconds: TimeInterval
    }

    var start: TimeInterval
    var end: TimeInterval
    /// Time spent waiting for a tool inside it.
    var waited: TimeInterval = 0
    /// Time at work in it.
    var worked: TimeInterval
    var endedBy: End?

    /// How long it was held: short looks elsewhere count, waiting doesn't.
    var held: TimeInterval { end - start - waited }
}

/// One day, read once and kept as sums, so that weeks of them add up without
/// going back to the events.
struct RidgeDay: Equatable, Sendable {
    struct Hour: Equatable, Sendable {
        var worked: TimeInterval = 0
        var tracked: TimeInterval = 0
        var rate: Double { tracked > 0 ? worked / tracked : 0 }

        static func + (a: Hour, b: Hour) -> Hour {
            Hour(worked: a.worked + b.worked, tracked: a.tracked + b.tracked)
        }
    }

    /// Distractions that began right after one app or site, itself no
    /// distraction: going from one to the next is still the first one's doing.
    struct Lead: Equatable, Sendable {
        var times = 0
        var seconds: TimeInterval = 0
        /// Where they went, and how often.
        var to: [String: Int] = [:]
    }

    /// Hours kept, from the day's start. A day the clocks go back has 25.
    static let hourCount = 25
    /// Quarter hours kept, for "by now".
    static let quarterCount = hourCount * 4

    let day: Date
    var tracked: TimeInterval = 0
    var worked: TimeInterval = 0
    var hours = [Hour](repeating: Hour(), count: hourCount)
    /// Time at work in each quarter hour.
    var quarters = [TimeInterval](repeating: 0, count: quarterCount)
    var stretches: [RidgeStretch] = []
    /// Time at work in each app and site, and time on each distraction.
    var apps: [String: TimeInterval] = [:]
    var lost: [String: TimeInterval] = [:]
    /// How often each app and site was opened, distractions left out.
    var opened: [String: Int] = [:]
    var leads: [String: Lead] = [:]
    /// Those `leads` count, together.
    var distractions = 0
    /// How long tools' answers sat while the user was on a distraction.
    var sat: TimeInterval = 0
    var runs = 0
    var tries: [RidgeInput.Try] = []
    /// Long runs of distractions, as the push goes by them.
    var drifts: [PushDrift] = []
    /// For the picture.
    var trace = RidgeTrace()

    var isWorking: Bool { tracked >= RidgeRules.workingDayTracked && worked >= RidgeRules.workingDayFocus }
    var longest: RidgeStretch? { stretches.max { $0.held < $1.held } }

    /// Time at work up to `seconds` into the day, to the quarter hour below
    /// and a share of the one it's in.
    func worked(until seconds: TimeInterval) -> TimeInterval {
        let quarter = max(0, seconds / 900)
        let whole = min(Int(quarter), Self.quarterCount)
        let before = quarters.prefix(whole).reduce(0, +)
        return whole < Self.quarterCount ? before + quarters[whole] * (quarter - Double(whole)) : before
    }

    /// Two hours from `hour` on.
    func window(_ hour: Int) -> Hour { hours[hour] + hours[hour + 1] }
}

extension RidgeDay {
    /// Reads one day.
    static func read(_ input: RidgeInput) -> RidgeDay {
        var day = RidgeDay(day: input.day)
        for (index, piece) in input.pieces.enumerated() where piece.kind != .call {
            day.tracked += piece.seconds
            day.split(piece)
            if piece.kind == .work { day.apps[piece.key, default: 0] += piece.seconds }
            if piece.kind == .distraction { day.lost[piece.key, default: 0] += piece.seconds }
            if piece.kind != .distraction { day.opened[piece.key, default: 0] += 1 }
            guard piece.kind == .distraction, piece.seconds > RidgeRules.distraction, index > 0 else { continue }
            let before = input.pieces[index - 1]
            guard before.kind == .work || before.kind == .neutral, piece.start - before.end <= RidgeRules.grace else { continue }
            var lead = day.leads[before.key] ?? Lead()
            lead.times += 1
            lead.seconds += piece.seconds
            lead.to[piece.key, default: 0] += 1
            day.leads[before.key] = lead
            day.distractions += 1
        }
        day.worked = RidgeMath.total(day.hours) { $0.worked }
        let priced = Priced.make(input.pieces, runs: input.runs)
        day.stretches = stretches(priced)
        let sat = priced.filter { $0.kind == .away(.distraction) && $0.afterAnswer && $0.seconds > RidgeRules.shortestSat }
        day.sat = input.sat ?? RidgeMath.total(sat) { $0.seconds }
        // One still going from the day before is that day's.
        day.runs = input.runs.filter { $0.start >= 0 }.count
        day.tries = input.tries
        day.drifts = PushDrift.read(input.pieces, runs: input.runs)
        day.trace = .make(priced, runs: input.runs, until: input.until)
        return day
    }

    /// Adds a piece to the hours and quarters it touches.
    private mutating func split(_ piece: RidgeInput.Piece) {
        var cursor = max(0, piece.start)
        while cursor < piece.end {
            let quarter = Int(cursor / 900)
            guard quarter < Self.quarterCount else { return }
            let end = min(piece.end, Double(quarter + 1) * 900)
            hours[quarter / 4].tracked += end - cursor
            if piece.kind == .work {
                hours[quarter / 4].worked += end - cursor
                quarters[quarter] += end - cursor
            }
            cursor = end
        }
    }

    /// A piece once it's known what the time away cost: while a tool that
    /// says when it's done was still working, nothing; from its answer on,
    /// all of it.
    struct Priced: Equatable {
        enum Kind: Equatable {
            case work, waiting
            case away(RidgeInput.Kind)
        }

        var start: TimeInterval
        var end: TimeInterval
        var kind: Kind
        var key: String
        /// It went on after the tool was done.
        var afterAnswer = false

        var seconds: TimeInterval { end - start }

        static func make(_ pieces: [RidgeInput.Piece], runs: [RidgeInput.Run]) -> [Priced] {
            pieces.flatMap { piece -> [Priced] in
                let plain = Priced(start: piece.start, end: piece.end, kind: piece.kind == .work ? .work : .away(piece.kind), key: piece.key)
                guard piece.kind == .neutral || piece.kind == .distraction else { return [plain] }
                // Leaving within the second it started or finished isn't leaving during it.
                let left = piece.start + 0.6
                let done = runs.filter { $0.start <= left && $0.end > left }.map(\.end).max()
                guard let done else { return [plain] }
                let free = Priced(start: piece.start, end: min(piece.end, done), kind: .waiting, key: piece.key)
                guard done < piece.end else { return [free] }
                return [free, Priced(start: done, end: piece.end, kind: plain.kind, key: piece.key, afterAnswer: true)]
            }
        }
    }

    static func stretches(_ pieces: [Priced]) -> [RidgeStretch] {
        var out: [RidgeStretch] = []
        /// Time away and waiting since the last work.
        var gap: TimeInterval = 0, waited: TimeInterval = 0, last: TimeInterval = 0
        /// The open stretch is over: what comes next didn't end it.
        var isOver = false
        for piece in pieces {
            // Nothing tracked is time away too.
            if !out.isEmpty { gap += max(0, piece.start - last) }
            if gap > RidgeRules.grace { isOver = true }
            last = max(last, piece.end)
            switch piece.kind {
            case .work:
                if let open = out.indices.last, gap <= RidgeRules.grace {
                    out[open].end = piece.end
                    out[open].waited += waited
                    out[open].worked += piece.seconds
                } else {
                    out.append(RidgeStretch(start: piece.start, end: piece.end, worked: piece.seconds))
                }
                gap = 0
                waited = 0
                isOver = false
            case .waiting:
                waited += piece.seconds
            case .away(let kind):
                gap += piece.seconds
                if let open = out.indices.last, gap > RidgeRules.grace, !isOver {
                    out[open].endedBy = RidgeStretch.End(key: piece.key, kind: kind, seconds: piece.seconds)
                    isOver = true
                }
            }
        }
        return out.filter { $0.held >= RidgeRules.solid }
    }
}
