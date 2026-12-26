import Foundation

/// What a push says: one true thing about this day. Never a slogan, and never
/// the same thing twice in a row while there's another.
struct PushLine: Equatable {
    enum Kind: String, Codable, CaseIterable {
        /// "1h 10m and today's goal is done."
        case nearGoal
        /// It's in the two hours they focus best.
        case bestHours
        /// "You did 52m in one go today."
        case longest
        /// "2h 50m done, 1h 10m to go."
        case soFar
    }

    let kind: Kind
    let title: String
    let body: String

    /// - Parameters:
    ///   - drift: how long, and where when it was one place.
    ///   - last: the kind said last time.
    ///   - clock: a date as a time of day.
    static func choose(_ report: RidgeReport, goal: TimeInterval, drift: PushWatcher.Drift, last: Kind?, now: Date, clock: (Date) -> String = { menuClock($0) }) -> PushLine {
        let lines = Kind.allCases.compactMap { make($0, report, goal: goal, drift: drift, now: now, clock: clock) }
        return lines.first { $0.kind != last } ?? lines[0]
    }

    /// Nil when it isn't true today. `soFar` always is.
    private static func make(_ kind: Kind, _ report: RidgeReport, goal: TimeInterval, drift: PushWatcher.Drift, now: Date, clock: (Date) -> String) -> PushLine? {
        let worked = report.today.worked, left = max(60, ((goal - worked) / 60).rounded(.up) * 60), minutes = drift.minutes
        let been = drift.place.map { String(localized: "You've been on \($0) for \(minutes) minutes.", comment: "A site or an app, then minutes, 10 or more") }
            ?? String(localized: "You've been on distractions for \(minutes) minutes.", comment: "Minutes, 10 or more")
        let toGo = DayPanelWords.duration(left)
        switch kind {
        case .nearGoal:
            guard left <= PushRules.nearGoal else { return nil }
            return PushLine(kind: kind, title: String(localized: "\(toGo) and today's goal is done.", comment: "A duration: 1h 10m"), body: been)
        case .bestHours:
            // Only the hours that beat chance, and while there's still an hour of them.
            guard report.known.bestHours.isTold, let best = report.known.bestHours.found else { return nil }
            let from = report.start.addingTimeInterval(Double(best.hour) * 3600), to = from.addingTimeInterval(2 * 3600)
            guard now >= from, now <= to.addingTimeInterval(-3600) else { return nil }
            return PushLine(kind: kind, title: String(localized: "These are your best two hours."),
                            body: String(localized: "You focus most from \(clock(from)) to \(clock(to)).", comment: "Two times of day") + " " + been)
        case .longest:
            guard let longest = report.today.longest, longest.held >= RidgeRules.deep else { return nil }
            return PushLine(kind: kind, title: String(localized: "You did \(DayPanelWords.duration(longest.held)) in one go today.", comment: "A duration: 52m of focus without a break"),
                            body: String(localized: "\(toGo) to your goal.", comment: "A duration: 44m to your goal.") + " " + been)
        case .soFar:
            guard worked >= 60 else { return PushLine(kind: kind, title: String(localized: "\(toGo) to your goal.", comment: "A duration: 44m to your goal."), body: been) }
            return PushLine(kind: kind, title: String(localized: "\(DayPanelWords.duration(worked)) done, \(toGo) to go.", comment: "Two durations: 2h 50m done, 1h 10m to go"), body: been)
        }
    }
}
