import Foundation

/// One day for the menu's Insights. Everything in it comes from the pieces the
/// mountains are drawn from, so the numbers and the picture say the same.
struct InsightsDay: Equatable {
    let page: RidgePage
    /// Started that day, or still going from the one before; newest first.
    let sessions: [SessionSummary]
    /// The day's time in sessions and between them. Together they're all of it.
    let inSessions: BreakdownSnapshot
    let between: BreakdownSnapshot

    var all: BreakdownSnapshot {
        BreakdownSnapshot(focus: inSessions.focus + between.focus, neutral: inSessions.neutral + between.neutral,
                          distraction: inSessions.distraction + between.distraction)
    }

    /// - Parameter sessions: when a session was running, pauses left out, in seconds from the day's start.
    static func split(_ pieces: [RidgeInput.Piece], sessions: [RidgeTrace.Span]) -> (inSessions: BreakdownSnapshot, between: BreakdownSnapshot) {
        let spans = RidgeTrace.Span.merged(sessions, gap: 0, least: 0)
        var inside = ClassificationTally(), outside = ClassificationTally()
        for piece in pieces {
            let kind: Classification = switch piece.kind {
            case .work:           .focus
            case .distraction:    .distraction
            case .neutral, .call: .neutral
            }
            let within = spans.reduce(0) { $0 + max(0, min(piece.end, $1.end) - max(piece.start, $1.start)) }
            inside.add(within, kind)
            outside.add(max(0, piece.seconds - within), kind)
        }
        func snapshot(_ tally: ClassificationTally) -> BreakdownSnapshot {
            BreakdownSnapshot(focus: tally.focus, neutral: tally.neutral, distraction: tally.distraction)
        }
        return (snapshot(inside), snapshot(outside))
    }

    /// The day's apps and sites, most time first. One that counted as more than
    /// one thing is what most of its time was.
    static func usage(_ page: RidgePage, inSessions: [RidgeTrace.Span] = []) -> [UsageRow] {
        var kinds: [String: [Classification: TimeInterval]] = [:]
        for piece in page.pieces {
            let kind: Classification = piece.kind == .work ? .focus : piece.kind == .distraction ? .distraction : .neutral
            kinds[piece.key, default: [:]][kind, default: 0] += piece.seconds
        }
        return kinds.map { key, times in
            let isSite = page.names[key]?.isSite == true
            return UsageRow(id: key, name: page.name(key), bundleId: isSite ? "" : key, host: isSite ? key : nil, seconds: times.values.reduce(0, +),
                            classification: times.max { ($0.value, $0.key.rawValue) < ($1.value, $1.key.rawValue) }?.key ?? .neutral)
        }
        .filter { $0.seconds >= 60 && ($0.isSite || $0.bundleId != ActivityTracker.selfBundleId) }
        .sorted { ($0.seconds, $1.name) > ($1.seconds, $0.name) }
    }
}

/// A week, or a month, by the user's own days.
struct InsightsWeek: Equatable, Sendable {
    let week: RidgeWeek
    /// From its first day's start to its last one's end, or up to now: by the
    /// user's own hours, like the days in it.
    let span: DateInterval
    /// Time at work in the week before, up to the same moment while this one
    /// is still going. Nil when nothing was tracked then.
    let before: TimeInterval?

    var isCurrent: Bool { week.dates.contains(week.today) }
    /// The day with the most work, once there are two to compare.
    var best: RidgeDay? {
        let worked = week.read.filter { $0.worked >= 60 }
        return worked.count < 2 ? nil : worked.max { $0.worked < $1.worked }
    }
    var lost: TimeInterval { RidgeMath.total(week.read) { $0.away } }

    /// Without the days before `start`, and without a comparison that needs them.
    func clipped(from start: Date) -> InsightsWeek {
        guard let first = week.dates.first else { return self }
        // The one before has to be there from its own first day.
        let calendar = Calendar.current, last = calendar.startOfDay(-1, from: first)
        let from = calendar.dateInterval(of: week.isMonth ? .month : .weekOfYear, for: last)?.start ?? last
        return InsightsWeek(week: week.clipped(from: start), span: DateInterval(start: max(span.start, min(start, span.end)), end: span.end),
                            before: from < start ? nil : before)
    }
}

extension RidgeDay {
    /// Time on distractions.
    var away: TimeInterval { lost.values.reduce(0, +) }
    /// Work as a share of work and distractions, 0 to 1. Nil with neither.
    var focusRate: Double? { worked + away > 0 ? FocusRate.of(focused: worked, drifted: away) : nil }
}
