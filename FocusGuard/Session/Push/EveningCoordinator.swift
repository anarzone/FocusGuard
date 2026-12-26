import Foundation

/// The day in one line, near the end of the user's own day.
///
/// It used to wait for half an hour of quiet after 21:00 and to be gone at
/// midnight. For someone who works until half past twelve that's never: it
/// showed once in 17 days. They're at the Mac in the last 45 minutes before
/// their usual end on 62 of 68 days.
@MainActor
final class EveningCoordinator {
    /// This long before the day usually ends.
    static let before: TimeInterval = 45 * 60
    static let days = 14
    /// A day with less work than this has nothing to sum up.
    static let leastWork: TimeInterval = 25 * 60
    static let lastDayKey = "habits.evening.lastDay"

    var readDay: (Date) async -> RidgeReport? = { _ in nil }
    /// Finished days in a row with the goal reached.
    var readStreak: (Date) async -> Int = { _ in 0 }
    var goal: (Date) -> TimeInterval = { FocusGoal.seconds(on: $0) }
    var present: (EveningWrapUp, _ until: Date) -> Void = { _, _ in }

    private let defaults: UserDefaults
    /// Nothing to look at before this: reading the day each minute would be for nothing.
    private var nextLook: Date = .distantPast
    private var isLooking = false
    /// The look under way, for tests to wait on.
    private(set) var looking: Task<Void, Never>?

    init(defaults: UserDefaults) { self.defaults = defaults }

    /// When the line is due on the day in `report`. Nil until their days are known.
    static func due(_ report: RidgeReport) -> Date? {
        guard report.known.knowsUsual, let end = RidgeMath.median(report.known.days.suffix(days).compactMap(\.stretches.last?.end)) else { return nil }
        return report.start.addingTimeInterval(max(0, end - before))
    }

    /// - Parameter isFree: someone's there, and not in a session, on a break or in a call.
    func tick(now: Date, isFree: Bool) {
        guard HabitSettings.isOn(HabitSettings.eveningWrapUp, defaults), !EarlierWindow.isOn(defaults), isFree, now >= nextLook, !isLooking else { return }
        isLooking = true
        looking = Task {
            await look(now)
            isLooking = false
        }
    }

    private func look(_ now: Date) async {
        guard let report = await readDay(now) else { return nextLook = now.addingTimeInterval(600) }
        let day = HabitFormat.dayKey(report.today.day), nextDay = report.start.addingTimeInterval(25 * 3600)
        guard defaults.string(forKey: Self.lastDayKey) != day else { return nextLook = nextDay }
        guard let due = Self.due(report) else { return nextLook = now.addingTimeInterval(3600) }
        guard now >= due else { return nextLook = due }
        // It may still come, if they get going late.
        guard report.today.worked >= Self.leastWork else { return nextLook = now.addingTimeInterval(1800) }
        defaults.set(day, forKey: Self.lastDayKey)
        nextLook = nextDay
        let goal = goal(report.today.day), isReached = goal > 0 && report.today.worked >= goal
        let streak = isReached ? await readStreak(now) + 1 : 0
        present(EveningWrapUp(focusedMinutes: Int(report.today.worked / 60), goalMinutes: Int(goal / 60), streak: streak, best: nil, tomorrowStart: nil,
                              longest: report.today.longest?.held ?? 0), report.start.addingTimeInterval(24 * 3600))
    }
}
