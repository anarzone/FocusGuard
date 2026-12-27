import Foundation

/// Turns what the app tracked into what the rules read. Pieces are cut and
/// put together the way the Analyzer does it, so both count the same time.
enum RidgeReader {
    /// - Parameters:
    ///   - span: the day, from its start to the next one's, or up to now.
    ///   - isOver: false for today, which is drawn up to `span`'s end.
    static func input(day: Date, span: DateInterval, data: CoachData, runs: [RunRecord], isOver: Bool = true) -> RidgeInput {
        func offset(_ date: Date) -> TimeInterval { date.timeIntervalSince(span.start) }
        let events = data.events.filter { $0.end > span.start && $0.start < span.end }
        let pieces = AnalyzerDayBuilder.segments(events, in: span).map { segment in
            RidgeInput.Piece(start: offset(segment.start), end: offset(segment.end),
                             kind: segment.isCall ? .call : kind(segment.kind), key: segment.target)
        }
        let own = runs.filter { $0.start < span.end && $0.start.addingTimeInterval($0.seconds) > span.start }
            .map { RidgeInput.Run(start: offset($0.start), seconds: $0.seconds, project: $0.project ?? "") }
        return RidgeInput(day: day, pieces: pieces, runs: own, tries: data.sessions.compactMap { attempt($0, in: span) },
                          until: isOver ? nil : span.duration)
    }

    /// What the day's apps and sites are called.
    static func names(_ events: [CoachEvent]) -> [String: RidgeName] {
        var names: [String: RidgeName] = [:]
        for event in events { names[event.target] = RidgeName(name: event.name, isSite: event.isSite) }
        return names
    }

    private static func kind(_ classification: Classification) -> RidgeInput.Kind {
        switch classification {
        case .focus:       return .work
        case .neutral:     return .neutral
        case .distraction: return .distraction
        }
    }

    /// It counts for the day it started on. Finished means it ran its planned
    /// length, pauses left out: one stopped by the clock can be a moment short.
    private static func attempt(_ session: CoachSession, in span: DateInterval) -> RidgeInput.Try? {
        guard let planned = session.plannedMinutes, planned > 0, session.start >= span.start, session.start < span.end else { return nil }
        let ran = session.end.timeIntervalSince(session.start) - session.paused
        return RidgeInput.Try(minutes: planned, finished: ran >= Double(planned * 60) - 60)
    }

    /// How long tools' answers sat in `span`: the waits' own number, the one
    /// the Analyzer shows.
    static func sat(_ waits: [WaitRecord], in span: DateInterval) -> TimeInterval {
        RidgeMath.total(waits.filter { $0.start >= span.start && $0.start < span.end }) { $0.late ?? 0 }
    }
}

extension RidgeInput {
    /// One session's own events, as pieces from its start, none overlapping.
    static func pieces(_ events: [ActivityEvent], from start: Date) -> [Piece] {
        var last: TimeInterval = 0
        return events.map { (from: $0.startedAt.timeIntervalSince(start), to: $0.endedAt.timeIntervalSince(start), kind: $0.classification ?? .neutral) }
            .sorted { $0.from < $1.from }
            .compactMap { event in
                let from = max(last, event.from)
                guard event.to > from else { return nil }
                last = event.to
                return Piece(start: from, end: event.to, kind: event.kind == .focus ? .work : event.kind == .distraction ? .distraction : .neutral, key: "")
            }
    }
}

/// Everything the day's screens go by.
struct RidgeReport: Equatable, Sendable {
    let known: RidgeKnown
    /// The height of an average day, a value a minute.
    let usual: [Float]
    /// When it was read, and when today started.
    let at: Date
    let start: Date
    /// So far.
    let today: RidgeDay
    /// The hour the user's day starts over at.
    let startHour: Int
    /// The part of the day that holds their work, in seconds from its start.
    let window: ClosedRange<TimeInterval>?

    /// The part of the day a picture shows: where the work usually is, or an
    /// ordinary working day until that's known, and always all of today with
    /// `more` seconds after now.
    func shown(more: TimeInterval = 0) -> ClosedRange<TimeInterval> {
        let now = max(0, at.timeIntervalSince(start)), hour: TimeInterval = 3600
        let usual = window ?? max(0, 8 - Double(startHour)) * hour...max(1, 18 - Double(startHour)) * hour
        let first = today.stretches.first?.start ?? now
        let from = max(0, min(usual.lowerBound, first - hour / 2)), to = max(usual.upperBound, now + more + hour / 4)
        return from...max(to, from + 4 * hour)
    }

    /// How long the user has been at it without a break, if they still are.
    var unbroken: TimeInterval? { open(at: at)?.held }

    /// The stretch that was going at `date`.
    private func open(at date: Date) -> RidgeStretch? {
        guard let last = today.stretches.last, date.timeIntervalSince(start) - last.end <= RidgeRules.grace else { return nil }
        return last
    }

    /// Off on a distraction since `left`: what was held until then, and how
    /// long the user has been away from it. By the rules' own count: from the
    /// end of the work, or from when a tool they'd left working was done.
    func away(since left: Date, now: Date, runs: [RunRecord]) -> (seconds: TimeInterval, held: TimeInterval?) {
        let stretch = open(at: left)
        var from = left
        // Read since they left, so it knows when the work really ended.
        if let stretch, at >= left { from = min(left, start.addingTimeInterval(stretch.end)) }
        for run in runs.suffix(50) where run.start <= left {
            let done = run.start.addingTimeInterval(run.seconds)
            if done > left, done <= now { from = max(from, done) }
        }
        return (max(0, now.timeIntervalSince(from)), stretch?.held)
    }

    /// For the decision log: how the rules do on the real days. Counts only,
    /// never an app or a site.
    var logLine: String {
        func habit<Found>(_ habit: RidgeHabit<Found>) -> String {
            habit.found == nil ? "-" : "\(habit.held)/\(habit.checks.count)\(habit.isTold ? "+" : "")"
        }
        let stretches = known.days.flatMap(\.stretches)
        let lengths = known.lengths.map { "\($0.minutes)=\($0.finished)/\($0.started)" }.joined(separator: ",")
        return [
            "days:\(known.days.count)",
            "stretches:\(stretches.count)",
            "middle:\(Int((known.middleStretch ?? 0) / 60))",
            "best:\(habit(known.bestHours))",
            "leads:\(habit(known.leadsOff))",
            "ask:\(known.question.map { "\($0.ended)/\($0.of)" } ?? "-")",
            "sat:\(Int(known.usualSat / 60))",
            "lengths:\(lengths.isEmpty ? "-" : lengths)",
            "start:\(startHour)",
            "window:\(window.map { "\(Int($0.lowerBound / 60))-\(Int($0.upperBound / 60))" } ?? "-")",
        ].joined(separator: " ")
    }
}
