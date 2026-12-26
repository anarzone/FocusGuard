import SwiftUI

/// The fair test under the day's finding: the one running, a result that waits
/// to be seen, or what was kept on after one, each with its way out. Nothing
/// when there's none.
struct DayTest: View {
    let analyzer: FocusAnalyzer
    let now: Date
    let showResult: () -> Void
    /// Says something about what was done.
    let say: (String) -> Void
    /// A test takes ten days: one click doesn't throw them away.
    @State private var asksToStop = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let experiment = analyzer.state.experiment { running(experiment) }
            if let finished = analyzer.state.finished {
                row(Self.verdict(finished.outcome.verdict), finished.experiment.plan) {
                    DayPill(title: String(localized: "See the result"), strong: true, action: showResult)
                }
            }
            ForEach(analyzer.state.kept) { kept in
                row(String(localized: "Kept on after its test"), kept.plan) {
                    DayPill(title: String(localized: "Stop", comment: "Button: turns off a change that was kept on")) {
                        Task { stopped(await analyzer.stopKept(kept)) }
                    }
                }
            }
        }
    }

    static func isEmpty(_ state: AnalyzerState) -> Bool { state.experiment == nil && state.finished == nil && state.kept.isEmpty }

    private func running(_ experiment: AnalyzerExperiment) -> some View {
        let today = Calendar.current.startOfDay(for: now)
        return VStack(alignment: .leading, spacing: 7) {
            if asksToStop {
                row(String(localized: "Stop the test?"), String(localized: "The days counted so far won't give a result.")) {
                    HStack(spacing: 8) {
                        DayPill(title: String(localized: "Stop it"), strong: true, action: stop)
                        DayPill(title: String(localized: "Keep testing"), quiet: true) { asksToStop = false }
                    }
                }
            } else {
                row(Self.status(experiment, today: today, isUnlocked: analyzer.isUnlocked()), experiment.plan) {
                    DayPill(title: String(localized: "Stop the test")) { if experiment.countedDays > 0 { asksToStop = true } else { stop() } }
                }
            }
            HStack(spacing: 4) {
                ForEach(experiment.visibleSlots) { slot in
                    let isOn = slot.arm == .on, isDone = slot.state == .counted
                    RoundedRectangle(cornerRadius: 3).fill(isOn ? RidgeSky.sun.opacity(isDone || slot.day <= today ? 1 : 0.35) : Theme.control)
                        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(slot.day == today ? Theme.primaryText : .clear, lineWidth: 1.5))
                        .frame(width: 22, height: 10)
                }
            }
            .accessibilityHidden(true)
        }
    }

    private func stop() {
        asksToStop = false
        Task { stopped(await analyzer.stop()) }
    }

    private func stopped(_ staysToday: Bool) {
        say(staysToday ? String(localized: "Stopped. Its limit stays until tomorrow, because of Strict.") : String(localized: "Stopped. Everything is as it was before."))
    }

    private func row(_ title: String, _ plan: String, @ViewBuilder button: () -> some View) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.primaryText)
                Text(plan).font(.system(size: 13)).foregroundStyle(Theme.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            button()
        }
    }

    /// "Day 3 of 10, with the change today".
    static func status(_ experiment: AnalyzerExperiment, today: Date, isUnlocked: Bool = true) -> String {
        if let first = experiment.slots.first, first.day > today {
            return String(localized: "Your test starts on \(first.day.formatted(.dateTime.weekday(.wide)))", comment: "A weekday")
        }
        let day = min(AnalyzerRules.experimentDays, experiment.countedDays + 1)
        switch experiment.slot(on: today)?.arm {
        // Without Pro the change isn't on.
        case .on where !isUnlocked: return String(localized: "Today doesn't count for your test")
        case .on:  return String(localized: "Test day \(day) of \(AnalyzerRules.experimentDays), with the change", comment: "Two counts: a day of the user's fair test on which the change is on")
        case .off: return String(localized: "Test day \(day) of \(AnalyzerRules.experimentDays), without the change", comment: "Two counts: a day of the user's fair test on which the change is off")
        case nil:  return String(localized: "Today doesn't count for your test")
        }
    }

    static func verdict(_ verdict: AnalyzerOutcome.Verdict) -> String {
        switch verdict {
        case .worked:        return String(localized: "Your test is done: it worked")
        case .noDifference:  return String(localized: "Your test is done: no clear difference")
        case .notEnoughDays: return String(localized: "Your test is done: too few days counted")
        }
    }
}
