import Foundation
import SwiftData

/// Computes the user's current "goal streak" — number of consecutive days
/// hitting the day's goal (`FocusGoal.minutes(on:)`), walking back from yesterday.
///
/// Why yesterday and not today? Today isn't done yet — counting it would make
/// the streak flicker (3 → 4 → 4 → 3 if user falls behind by evening). We
/// surface today's progress separately via the goal bar.
///
/// Weekend grace: by default Sat/Sun are skipped during the walk-back so a
/// weekend off doesn't reset a weekday streak. User can opt out in Settings.
struct StreakCalculator {
    let context: ModelContext

    static let lookbackDays = 60

    func currentStreak(now: Date = .now, calendar: Calendar = .current) -> Int {
        // Pull last 60 days of daily totals at most. ReportBuilder handles
        // the per-day bucketing including events that span midnight.
        let lookbackStart = calendar.date(byAdding: .day, value: -Self.lookbackDays, to: calendar.startOfDay(for: now)) ?? now
        let endOfYesterday = calendar.startOfDay(for: now)
        let totals = ReportBuilder(context: context).dailyTotals(
            from: lookbackStart,
            to: endOfYesterday,
            classification: .focus
        )
        return Self.streak(focusByDay: Dictionary(uniqueKeysWithValues: totals.map { ($0.date, $0.seconds) }),
                           now: now, calendar: calendar)
    }

    /// The streak from focus seconds per day-start, walking back from
    /// yesterday (StatsStore passes the days it already has).
    static func streak(focusByDay byDay: [Date: TimeInterval], now: Date = .now, calendar: Calendar = .current) -> Int {
        let lookbackStart = calendar.date(byAdding: .day, value: -lookbackDays, to: calendar.startOfDay(for: now)) ?? now

        var streak = 0
        var cursor = calendar.startOfDay(-1, from: now)

        while cursor >= lookbackStart {
            if !counts(cursor, calendar: calendar) {
                cursor = calendar.startOfDay(-1, from: cursor)
                continue
            }
            let secs = byDay[cursor] ?? 0
            if secs >= FocusGoal.seconds(on: cursor, calendar: calendar) {
                streak += 1
                cursor = calendar.startOfDay(-1, from: cursor)
            } else {
                break
            }
        }
        return streak
    }

    /// By the user's own days: finished ones in a row with the goal reached.
    /// Two weeks at a time, and only on while none of them broke it.
    /// - Returns: nil when it stopped being wanted meanwhile.
    @MainActor static func ownDays(_ stats: StatsStore, now: Date, calendar: Calendar = .current, isWanted: () -> Bool = { true }) async -> Int? {
        var worked: [Date: TimeInterval] = [:], back = 0, count = 0
        while back < lookbackDays {
            let (today, days) = await stats.ridgeWorked(back: back, now: now, runs: WaitLog.shared.runs, calendar: calendar)
            guard isWanted(), !days.isEmpty else { return nil }
            worked.merge(days) { _, new in new }
            back += days.count
            // Midday of the user's today: at 1:00 the calendar is a day ahead.
            count = streak(focusByDay: worked, now: today.addingTimeInterval(12 * 3600), calendar: calendar)
            if count < worked.keys.filter({ counts($0, calendar: calendar) }).count { break }
        }
        return count
    }

    /// Whether `day` can make or break a streak: weekends only where the user
    /// says so.
    static func counts(_ day: Date, calendar: Calendar = .current) -> Bool {
        let weekday = calendar.component(.weekday, from: day) // Sun=1, Sat=7
        return (weekday != 1 && weekday != 7) || UserDefaults.standard.bool(forKey: SettingsKeys.Goal.weekendsCount)
    }
}
