import Foundation

/// One day as the picture draws it. The height is how long the user has held:
/// it climbs while they stay with their work, slides when they leave, and
/// waits while a tool works for them.
struct RidgeTrace: Equatable, Sendable {
    struct Span: Equatable, Sendable {
        var start: TimeInterval
        var end: TimeInterval

        /// Looks close together as one, and none shorter than `least`: drawn
        /// apart, each would look longer than it was.
        static func merged(_ spans: [Span], gap: TimeInterval, least: TimeInterval) -> [Span] {
            var merged: [Span] = []
            for span in spans.sorted(by: { $0.start < $1.start }) {
                if let last = merged.last, span.start - last.end <= gap { merged[merged.count - 1].end = max(last.end, span.end) } else { merged.append(span) }
            }
            return merged.filter { $0.end - $0.start >= least }
        }
    }

    /// How fast it climbs: 25 minutes is halfway up, 50 three quarters.
    static let climb: TimeInterval = 36 * 60
    /// How fast it slides: 4 minutes away costs half.
    static let slide: TimeInterval = 6 * 60
    /// The tools' work is kept by stretches of this long.
    static let toolStep: TimeInterval = 10 * 60
    /// After the last thing tracked, for the slope down.
    static let tail: TimeInterval = 30 * 60

    /// One value a minute from the day's start, 0 to 1.
    var heights: [Float] = []
    /// On a distraction, once that costs something.
    var away: [Span] = []
    var calls: [Span] = []
    /// A tool's answer was ready and the user was still on a distraction.
    var sat: [Span] = []
    /// For each project, how many tools worked on it in each ten minutes:
    /// more than one when several ran at once. Empty for no project.
    var tools: [String: [Float]] = [:]

    /// The way up and down through `pieces`, one value each `step` until `end`.
    static func heights(_ pieces: [RidgeDay.Priced], until end: TimeInterval, step: TimeInterval = 60) -> [Float] {
        var height = 0.0, index = 0
        return (0..<max(0, Int((end / step).rounded(.up)))).map { count in
            let middle = (Double(count) + 0.5) * step
            while index < pieces.count, pieces[index].end <= middle { index += 1 }
            let piece = index < pieces.count && pieces[index].start <= middle ? pieces[index] : nil
            switch piece?.kind {
            case .work:    height = 1 - (1 - height) * exp(-step / climb)
            case .waiting: break
            default:       height *= exp(-min(step, piece?.seconds ?? step) / slide)
            }
            return Float(height)
        }
    }

    /// - Parameter until: now, for a day that isn't over.
    static func make(_ pieces: [RidgeDay.Priced], runs: [RidgeInput.Run], until: TimeInterval?) -> RidgeTrace {
        var trace = RidgeTrace()
        let end = until ?? (pieces.last.map { $0.end + tail } ?? 0)
        trace.heights = heights(pieces, until: end)
        for piece in pieces where piece.seconds > RidgeRules.grace * 0.9 {
            if piece.kind == .away(.distraction) { trace.away.append(Span(start: piece.start, end: piece.end)) }
            if piece.kind == .away(.call) { trace.calls.append(Span(start: piece.start, end: piece.end)) }
        }
        trace.sat = pieces.filter { $0.kind == .away(.distraction) && $0.afterAnswer && $0.seconds > RidgeRules.shortestSat }
            .map { Span(start: $0.start, end: $0.end) }
        let steps = Int((end / toolStep).rounded(.up))
        for run in runs where run.end > 0 && run.start < end {
            var work = trace.tools[run.project] ?? [Float](repeating: 0, count: steps)
            var cursor = max(0, run.start)
            while cursor < min(run.end, end) {
                let step = Int(cursor / toolStep), stop = min(run.end, end, Double(step + 1) * toolStep)
                work[step] += Float((stop - cursor) / toolStep)
                cursor = stop
            }
            trace.tools[run.project] = work
        }
        return trace
    }

    /// The average of `heights` over `days`, a value a minute: a usual day.
    static func usual(_ days: [RidgeTrace]) -> [Float] {
        guard !days.isEmpty else { return [] }
        var sums = [Float](repeating: 0, count: days.map(\.heights.count).max() ?? 0)
        for day in days {
            for (minute, height) in day.heights.enumerated() { sums[minute] += height }
        }
        let count = Float(days.count)
        return sums.map { $0 / count }
    }

    /// What starting now would add: a climb of `minutes`, then the slope down.
    static func preview(from height: Float, minutes: Int) -> [Float] {
        ahead(from: height, length: TimeInterval(minutes * 60))
    }

    /// A climb of `length` from `height`, then the slope down, one value each `step`.
    static func ahead(from height: Float, length: TimeInterval, step: TimeInterval = 60) -> [Float] {
        var height = Double(height)
        let climbing = Int((length / step).rounded())
        return (0..<climbing + Int(tail / step)).map { count in
            height = count < climbing ? 1 - (1 - height) * exp(-step / climb) : height * exp(-step / slide)
            return Float(height)
        }
    }

    static func smoothed(_ values: [Float], by reach: Int) -> [Float] {
        guard reach > 0, !values.isEmpty else { return values }
        var sums = [Float(0)]
        for value in values { sums.append(sums[sums.count - 1] + value) }
        return values.indices.map { index in
            let from = max(0, index - reach), to = min(values.count - 1, index + reach)
            return (sums[to + 1] - sums[from]) / Float(to - from + 1)
        }
    }
}
