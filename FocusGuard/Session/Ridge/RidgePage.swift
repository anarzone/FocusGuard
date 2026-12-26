import Foundation

/// What to call an app or a site, and which it is.
struct RidgeName: Equatable, Sendable {
    let name: String
    let isSite: Bool
}

/// One day as the window shows it: the picture, and what was in front at any
/// moment of it.
struct RidgePage: Equatable, Sendable {
    let day: RidgeDay
    /// When it started, and when it ended: now, for today.
    let start: Date
    let end: Date
    let isToday: Bool
    let pieces: [RidgeInput.Piece]
    var runs: [RidgeInput.Run] = []
    let names: [String: RidgeName]

    /// What the pointer is over, at a moment of the day.
    enum Look: Equatable, Sendable {
        /// This long into a stretch, in this app. Nil: a short look elsewhere.
        case held(TimeInterval, app: String?)
        /// Elsewhere for this long while a tool worked: it cost nothing.
        case waited(key: String, TimeInterval)
        /// Elsewhere, for this long in all.
        case away(key: String, kind: RidgeInput.Kind, TimeInterval)
    }

    /// - Parameter seconds: from the day's start.
    func look(at seconds: TimeInterval) -> Look? {
        let piece = pieces.first { $0.start <= seconds && $0.end > seconds }
        if day.stretches.contains(where: { $0.start <= seconds && $0.end >= seconds }) {
            if let piece, piece.kind != .work, piece.seconds > RidgeRules.grace { return .waited(key: piece.key, piece.seconds) }
            // As the rules had it by then: waiting for a tool isn't time held.
            let held = cut(at: seconds).day.stretches.last?.held ?? 0
            return .held(held, app: piece?.kind == .work ? piece?.key : nil)
        }
        guard let piece, piece.kind != .work, piece.seconds > RidgeRules.grace else { return nil }
        return .away(key: piece.key, kind: piece.kind, piece.seconds)
    }

    /// The day as it stood at a moment of it, for looking back through it.
    func cut(at seconds: TimeInterval) -> RidgePage {
        let until = min(max(0, seconds), end.timeIntervalSince(start))
        let before = pieces.filter { $0.start < until }.map { piece in
            RidgeInput.Piece(start: piece.start, end: min(piece.end, until), kind: piece.kind, key: piece.key)
        }
        var input = RidgeInput(day: day.day, pieces: before, runs: runs.filter { $0.start < until })
        input.until = until
        return RidgePage(day: .read(input), start: start, end: start.addingTimeInterval(until), isToday: isToday, pieces: before, runs: runs,
                         names: names)
    }

    /// When an app was worked in, for lighting it up in the picture.
    func spans(of key: String) -> [RidgeTrace.Span] {
        pieces.filter { $0.key == key && $0.kind == .work }.map { RidgeTrace.Span(start: $0.start, end: $0.end) }
    }

    func name(_ key: String) -> String { names[key]?.name ?? key }

    /// When an app or a site was in front, whatever it counts as, for lighting
    /// it up. `spans(of:)` has only the work in it.
    func moments(of key: String) -> [RidgeTrace.Span] {
        RidgeTrace.Span.merged(pieces.filter { $0.key == key }.map { .init(start: $0.start, end: $0.end) }, gap: 5 * 60, least: 20)
    }

    /// The part of the day to draw: `base`, and always all of this one.
    func shown(_ base: ClosedRange<TimeInterval>) -> ClosedRange<TimeInterval> {
        let last = pieces.last?.end ?? 0, first = day.stretches.first?.start ?? base.lowerBound
        return min(base.lowerBound, max(0, first - 1800))...max(base.upperBound, last + 1800)
    }
}

/// A week or a month of days, the ones to come left out.
struct RidgeWeek: Equatable, Sendable {
    /// All of them, first to last.
    let dates: [Date]
    /// By date. Days off are here too, with nothing in them.
    let days: [Date: RidgeDay]
    let today: Date
    let names: [String: RidgeName]

    var isMonth: Bool { dates.count > 7 }
    var read: [RidgeDay] { dates.compactMap { days[$0] } }
    var worked: TimeInterval { RidgeMath.total(read) { $0.worked } }

    /// The part of the day to draw for all of them: `base`, and always the
    /// earliest and the latest work.
    func shown(_ base: ClosedRange<TimeInterval>) -> ClosedRange<TimeInterval> {
        let first = read.compactMap(\.stretches.first?.start).min() ?? base.lowerBound, last = read.compactMap(\.stretches.last?.end).max() ?? base.upperBound
        return max(0, min(base.lowerBound, first - 900))...max(base.upperBound, last + 900)
    }

    /// Without the days before `start`, which the plan doesn't keep.
    func clipped(from start: Date) -> RidgeWeek {
        RidgeWeek(dates: dates, days: days.filter { $0.key >= start }, today: today, names: names)
    }

    /// The longest stretch of them all, and its day.
    var longest: (day: Date, stretch: RidgeStretch)? {
        var best: (day: Date, stretch: RidgeStretch)?
        for day in read {
            guard let longest = day.longest, longest.held > (best?.stretch.held ?? 0) else { continue }
            best = (day.day, longest)
        }
        return best
    }
}

/// Where the time went, over one day or several, the most first.
struct RidgeShare: Equatable, Sendable, Identifiable {
    let key: String
    let seconds: TimeInterval
    var id: String { key }

    static func work(_ days: [RidgeDay]) -> [RidgeShare] { list(days.map(\.apps)) }
    static func away(_ days: [RidgeDay]) -> [RidgeShare] { list(days.map(\.lost)) }

    /// How long tools worked, by project: two at once count twice.
    static func tools(_ days: [RidgeDay]) -> [RidgeShare] {
        list(days.map { day in
            day.trace.tools.mapValues { steps in
                var sum: Float = 0
                for step in steps { sum += step }
                return TimeInterval(sum) * RidgeTrace.toolStep
            }
        })
    }

    private static func list(_ parts: [[String: TimeInterval]]) -> [RidgeShare] {
        var sums: [String: TimeInterval] = [:]
        for part in parts { sums.merge(part, uniquingKeysWith: +) }
        let shares = sums.filter { $0.value >= 60 }.map { RidgeShare(key: $0.key, seconds: $0.value) }
        return shares.sorted { a, b in a.seconds == b.seconds ? a.key < b.key : a.seconds > b.seconds }
    }
}
