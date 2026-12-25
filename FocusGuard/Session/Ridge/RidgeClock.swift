import Foundation

/// When the user's day starts over, and which part of it holds their work.
/// Someone who works past midnight has a day that ends at 1:00, not two
/// halves of two days.
enum RidgeClock {
    /// The middle of the user's night: of the longest run of hours in which
    /// hardly anything happens.
    ///
    /// - Parameters:
    ///   - byHour: time in each clock hour (0–23), added up over the days.
    ///   - keeping: the hour in use since launch, kept for as long as it's
    ///     still quiet, so the days don't move when a night gets shorter.
    static func startHour(_ byHour: [TimeInterval], days: Int, keeping: Int? = nil) -> Int {
        let all = byHour.reduce(0, +)
        guard days >= RidgeRules.namingDays, byHour.count == 24, all > 0 else { return RidgeRules.startHour }
        let least = all * RidgeRules.quietHour
        let quiet: [Bool] = byHour.map { $0 < least }
        if let keeping, quiet[keeping] { return keeping }
        // Runs go round midnight: start from an hour that isn't quiet.
        guard quiet.contains(true), let busy = quiet.firstIndex(of: false) else {
            return byHour.indices.min { byHour[$0] < byHour[$1] } ?? RidgeRules.startHour
        }
        var best = (start: 0, count: 0), run = (start: 0, count: 0)
        for hour in (busy..<busy + 24) {
            run = quiet[hour % 24] ? (run.count == 0 ? hour : run.start, run.count + 1) : (0, 0)
            if run.count > best.count { best = run }
        }
        let middle = best.start + best.count / 2
        // Someone up at five has their middle before midnight. Midnight is
        // quiet too, and keeps the day under its own date.
        return middle < 24 && best.start + best.count > 24 ? 0 : middle % 24
    }

    /// The day that `date` falls in: the calendar day it began on.
    static func day(of date: Date, startHour: Int, calendar: Calendar) -> Date {
        let day = calendar.startOfDay(for: date)
        guard date < start(of: day, startHour: startHour, calendar: calendar) else { return day }
        return calendar.startOfDay(-1, from: day)
    }

    /// When `day` starts. An hour the clocks skip starts right after it.
    static func start(of day: Date, startHour: Int, calendar: Calendar) -> Date {
        calendar.date(bySettingHour: startHour, minute: 0, second: 0, of: day) ?? day
    }

    static func span(of day: Date, startHour: Int, calendar: Calendar) -> DateInterval {
        let start = start(of: day, startHour: startHour, calendar: calendar)
        let next = calendar.date(byAdding: .day, value: 1, to: day) ?? start.addingTimeInterval(86_400)
        return DateInterval(start: start, end: max(start, self.start(of: next, startHour: startHour, calendar: calendar)))
    }

    /// The half hours that hold nearly all the work: 2% may fall outside at
    /// each end. Seconds from the day's start; nil until enough days.
    static func window(_ days: [RidgeDay]) -> ClosedRange<TimeInterval>? {
        guard days.count >= RidgeRules.namingDays else { return nil }
        var halves = [TimeInterval](repeating: 0, count: RidgeDay.quarterCount / 2)
        for day in days {
            for (quarter, worked) in day.quarters.enumerated() { halves[quarter / 2] += worked }
        }
        let all = halves.reduce(0, +)
        guard all > 0 else { return nil }
        var first = 0, last = halves.count, before = halves[0], after = halves[last - 1]
        while before < all * 0.02 { first += 1; before += halves[first] }
        while after < all * 0.02 { last -= 1; after += halves[last - 1] }
        return Double(first) * 1800...Double(last) * 1800
    }
}
