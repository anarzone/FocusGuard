import Foundation

/// The one thing said about a day, chosen by what costs most in a week. The
/// words come with the screens that show it.
struct RidgeFinding: Equatable, Sendable, Identifiable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        /// The one question.
        case question
        /// Answers that sat waiting that day.
        case sat
        case leadsOff
        case bestHours
        /// The day's longest stretch: when there's nothing else.
        case longest
    }

    let kind: Kind
    /// What rides on it in a week. The question has none: it goes first.
    let weekly: TimeInterval
    /// It was said on one of the last few days.
    var saidLately = false

    var id: Kind { kind }

    fileprivate var weight: Double {
        kind == .question ? .infinity : weekly * (saidLately ? RidgeRules.saidAgain : 1)
    }

    /// Everything that may be said about `day`, the one to say first.
    ///
    /// - Parameter saidLately: what was said on the last few days.
    static func all(on day: RidgeDay, known: RidgeKnown, saidLately: Set<Kind> = []) -> [RidgeFinding] {
        /// Working weeks of 5 days in what's known.
        let weeks = Double(known.days.count) / 5
        func aWeek(_ seconds: TimeInterval) -> TimeInterval { weeks > 0 ? seconds / weeks : 0 }
        var found: [RidgeFinding] = []
        if known.question != nil { found.append(RidgeFinding(kind: .question, weekly: 0)) }
        if day.sat >= RidgeRules.satWorthSaying { found.append(RidgeFinding(kind: .sat, weekly: aWeek(RidgeMath.total(known.days) { $0.sat }))) }
        if known.leadsOff.isTold, let lead = known.leadsOff.found {
            found.append(RidgeFinding(kind: .leadsOff, weekly: aWeek(lead.seconds)))
        }
        if known.bestHours.isTold, let best = known.bestHours.found {
            found.append(RidgeFinding(kind: .bestHours, weekly: (best.rate - best.overall) * 3600 * 5))
        }
        if day.longest != nil { found.append(RidgeFinding(kind: .longest, weekly: RidgeRules.longestWorth)) }
        return found.map { finding in
            var finding = finding
            finding.saidLately = saidLately.contains(finding.kind)
            return finding
        }.sorted { $0.weight > $1.weight }
    }
}
