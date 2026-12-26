import Foundation

/// The day in one line, near the end of the user's own day.
///
/// It used to wait for half an hour of quiet after 21:00 and to be gone at
/// midnight. For someone who works until half past twelve that's never: it
/// showed once in 17 days. They're at the Mac in the last 45 minutes before
/// their usual end on 62 of 68 days. The day isn't over then, so it says what's left, not what was missed.
@MainActor
final class EveningCoordinator {
    /// This long before the day usually ends.
    static let before: TimeInterval = 45 * 60
    static let days = 14
    /// A day with less work than this has nothing to sum up.
    static let leastWork: TimeInterval = 25 * 60
    static let lastDayKey = "habits.evening.lastDay"

    /// The numbers are of the moment: a card that couldn't show by then makes way for a fresh one.
    static let fresh: TimeInterval = 5 * 60
    static let retry: TimeInterval = 10 * 60
    /// The push and this line both speak of the goal: never within an hour of each other.
    static let apart: TimeInterval = 3600

    var readDay: (Date) async -> RidgeReport? = { _ in nil }
    /// Finished days in a row with the goal reached.
    var readStreak: (Date) async -> Int = { _ in 0 }
    var goal: (Date) -> TimeInterval = { FocusGoal.seconds(on: $0) }
    var isDayOff: (Date) -> Bool = { !StreakCalculator.counts($0) }
    var lastPush: () -> Date? = { nil }
    var present: (EveningWrapUp, _ until: Date) -> PushCoordinator.Outcome = { _, _ in .notAllowed }
    var withdraw: () -> Void = {}

    private let defaults: UserDefaults
    /// Nothing to look at before this: reading the day each minute would be for nothing.
    private var nextLook: Date = .distantPast
    private var isLooking = false
    /// The day it was offered for, not on screen yet.
    private var offered: String?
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
        if offered != nil, !isFree {
            offered = nil
            withdraw()
        }
        guard HabitSettings.isOn(HabitSettings.eveningWrapUp, defaults), !EarlierWindow.isOn(defaults), isFree, now >= nextLook, !isLooking else { return }
        isLooking = true
        looking = Task {
            await look(now)
            isLooking = false
        }
    }

    private func look(_ now: Date) async {
        nextLook = now.addingTimeInterval(Self.retry)
        guard let report = await readDay(now) else { return }
        let date = report.today.day, day = HabitFormat.dayKey(date), nextDay = report.start.addingTimeInterval(25 * 3600)
        guard defaults.string(forKey: Self.lastDayKey) != day else { return nextLook = nextDay }
        guard let due = Self.due(report) else { return nextLook = now.addingTimeInterval(3600) }
        guard now >= due else { return nextLook = due }
        if let push = lastPush(), now < push.addingTimeInterval(Self.apart) { return nextLook = push.addingTimeInterval(Self.apart) }
        // It may still come, if they get going late.
        guard report.today.worked >= Self.leastWork else { return }
        let goal = goal(date), isOff = isDayOff(date), isReached = goal > 0 && report.today.worked >= goal
        let streak = isReached && !isOff ? await readStreak(now) + 1 : 0
        offered = day
        switch present(EveningWrapUp(focusedMinutes: Int(report.today.worked / 60), goalMinutes: Int(goal / 60), streak: streak, best: nil, tomorrowStart: nil,
                                     longest: report.today.longest?.held ?? 0, isDayOff: isOff), now.addingTimeInterval(Self.fresh)) {
        case .shown:      shown()
        case .waiting:    break
        case .tooSoon:    offered = nil
        case .notAllowed: (offered, nextLook) = (nil, nextDay)
        }
    }

    /// It's on screen: that's it for this day.
    func shown() {
        guard let offered else { return }
        self.offered = nil
        defaults.set(offered, forKey: Self.lastDayKey)
    }
}
