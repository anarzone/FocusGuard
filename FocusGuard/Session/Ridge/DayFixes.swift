import Foundation

/// The change to test for a finding on My day: one FocusGuard can make and take
/// back by itself, on some days and not on others. Nil where none fits.
enum DayFixes {
    /// How often a tool's answer must have sat for one site before holding it is worth a test.
    static let leastWaits = 3

    /// - Parameters:
    ///   - limited: sites and apps with a daily limit already.
    ///   - state: what's being tested, kept, or made no difference before.
    ///   - mayHold: whether a site would really be held while a tool works. A
    ///     test of a hold that never comes would run ten days for nothing.
    static func fix(for kind: RidgeFinding.Kind, known: RidgeKnown, waits: [WaitRecord], limited: Set<String>, state: AnalyzerState,
                    mayHold: (_ tool: String, _ site: String) -> Bool = { _, _ in true },
                    name: (String) -> String, isSite: (String) -> Bool) -> AnalyzerFix? {
        let done = state.kept.map(\.fix.change) + (state.withoutDifference ?? [])
        func isDone(_ change: AnalyzerChange) -> Bool { done.contains { $0.isSame(as: change) } }
        let change: AnalyzerChange?
        switch kind {
        case .leadsOff:
            // Where it leads, for less time a day. FocusGuard can't keep anyone from Slack.
            guard let lead = known.leadsOff.found, known.leadsOff.isTold,
                  !limited.contains(where: { $0 == lead.to || (isSite(lead.to) && Classifier.host(lead.to, matches: $0)) }) else { return nil }
            let perDay = RidgeMath.average(known.days) { $0.lost[lead.to] ?? 0 }
            change = AnalyzerFixes.limitMinutes(perDay: perDay).map {
                .dailyLimit(target: lead.to, isSite: isSite(lead.to), name: name(lead.to), minutes: $0)
            }
        case .sat:
            func hold(_ tool: String, _ site: String) -> AnalyzerChange { .holdInWait(tool: tool, site: site, seconds: AnalyzerTriggers.holdMinutes * 60) }
            // The worst of what's left: one that made no difference makes way for the next.
            change = pair(waits) { mayHold($0, $1) && !isDone(hold($0, $1)) }.map { hold($0.tool, $0.site) }
        case .question, .bestHours, .longest:
            change = nil
        }
        guard let change, !isDone(change) else { return nil }
        return AnalyzerFix(cause: .habit, change: change, measure: .longestStretch)
    }

    /// The tool, and the site its answers sat for the longest, of those allowed.
    static func pair(_ waits: [WaitRecord], where allowed: (_ tool: String, _ site: String) -> Bool = { _, _ in true }) -> (tool: String, site: String)? {
        var sat: [String: (tool: String, site: String, times: Int, seconds: TimeInterval)] = [:]
        for wait in waits {
            guard let site = wait.to, site.contains("."), let late = wait.late, late > 0 else { continue }
            var sum = sat["\(wait.tool)|\(site)"] ?? (wait.tool, site, 0, 0)
            sum.times += 1
            sum.seconds += late
            sat["\(wait.tool)|\(site)"] = sum
        }
        return sat.values.filter { $0.times >= leastWaits && allowed($0.tool, $0.site) }.max { ($0.seconds, $1.site) < ($1.seconds, $0.site) }.map { ($0.tool, $0.site) }
    }
}

extension AnalyzerChange {
    /// The same thing changed, whatever the minutes.
    func isSame(as other: AnalyzerChange) -> Bool {
        switch (self, other) {
        case let (.dailyLimit(a, _, _, _), .dailyLimit(b, _, _, _)):       return a == b
        case let (.holdInWait(tool, site, _), .holdInWait(tool2, site2, _)): return tool == tool2 && site == site2
        default:                                                            return self == other
        }
    }
}

extension RidgeReader {
    /// How long answers sat in `span`, by project: `sat`, taken apart. A tool
    /// that didn't say which project is under its own name.
    static func satByProject(_ waits: [WaitRecord], in span: DateInterval) -> [RidgeShare] {
        var sums: [String: TimeInterval] = [:]
        for wait in waits where wait.start >= span.start && wait.start < span.end {
            guard let late = wait.late, late > 0 else { continue }
            sums[wait.project ?? wait.tool, default: 0] += late
        }
        return sums.map { RidgeShare(key: $0.key, seconds: $0.value) }.sorted { a, b in a.seconds == b.seconds ? a.key < b.key : a.seconds > b.seconds }
    }
}
