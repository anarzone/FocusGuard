import Foundation

/// Two hours in a row that are clearly more work than the rest of the day.
struct RidgeBestHours: Equatable, Sendable {
    /// Hours from the day's start.
    let hour: Int
    let rate: Double
    /// Across the whole day.
    let overall: Double

    static func find(_ days: ArraySlice<RidgeDay>) -> RidgeBestHours? {
        guard !days.isEmpty else { return nil }
        let hours = (0..<RidgeDay.hourCount).map { hour in days.reduce(RidgeDay.Hour()) { $0 + $1.hours[hour] } }
        let overall = hours.reduce(RidgeDay.Hour(), +).rate
        let enough = RidgeRules.hourTracked * Double(days.count)
        var best: RidgeBestHours?
        for hour in hours.indices.dropLast() where hours[hour].tracked >= enough && hours[hour + 1].tracked >= enough {
            let rate = (hours[hour].rate + hours[hour + 1].rate) / 2
            if rate > best?.rate ?? -1 { best = RidgeBestHours(hour: hour, rate: rate, overall: overall) }
        }
        guard let best, best.rate - overall >= RidgeRules.hoursLead else { return nil }
        return best
    }

    /// Against the middle one of the day's other two-hour windows. Not against
    /// the rest of the day added up: lost time comes in lumps, so most windows
    /// beat that, and shuffled days did too.
    func held(on day: RidgeDay) -> RidgeCheck? {
        let windows = (0..<RidgeDay.hourCount - 1).filter { day.window($0).tracked >= RidgeRules.windowTracked }
        let others = windows.filter { abs($0 - hour) >= 2 }.map { day.window($0).rate }
        guard windows.contains(hour), others.count >= RidgeRules.otherWindows, let middle = RidgeMath.median(others),
              day.window(hour).rate != middle else { return nil }
        return RidgeCheck(day: day.day, held: day.window(hour).rate > middle, chance: 0.5)
    }
}

/// One app or site that distractions begin after far more often than it's opened.
struct RidgeLeadsOff: Equatable, Sendable {
    let from: String
    /// Where it most often goes.
    let to: String
    let times: Int
    let of: Int
    let seconds: TimeInterval
    /// Its share of everything opened: how often it would lead by chance.
    let chance: Double

    static func find(_ days: ArraySlice<RidgeDay>) -> RidgeLeadsOff? {
        var leads: [String: RidgeDay.Lead] = [:]
        var opened: [String: Int] = [:]
        for day in days {
            opened.merge(day.opened, uniquingKeysWith: +)
            for (key, lead) in day.leads {
                leads[key, default: RidgeDay.Lead()].times += lead.times
                leads[key, default: RidgeDay.Lead()].seconds += lead.seconds
                leads[key, default: RidgeDay.Lead()].to.merge(lead.to, uniquingKeysWith: +)
            }
        }
        let of = days.reduce(0) { $0 + $1.distractions }, all = opened.values.reduce(0, +)
        guard of > 0, all > 0 else { return nil }
        func chance(_ key: String) -> Double { Double(opened[key] ?? 0) / Double(all) }
        let top = leads.filter { key, lead in
            lead.times >= RidgeRules.leadTimes && Double(lead.times) / Double(of) >= RidgeRules.leadLift * chance(key)
        }.max { ($0.value.times, $1.key) < ($1.value.times, $0.key) }
        guard let top, let to = top.value.to.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key else { return nil }
        return RidgeLeadsOff(from: top.key, to: to, times: top.value.times, of: of, seconds: top.value.seconds, chance: chance(top.key))
    }

    /// At least one of the day's distractions began there.
    func held(on day: RidgeDay) -> RidgeCheck? {
        guard day.distractions > 0 else { return nil }
        return RidgeCheck(day: day.day, held: (day.leads[from]?.times ?? 0) > 0,
                          chance: 1 - pow(1 - chance, Double(day.distractions)))
    }
}

/// Whether a habit was so on one day, and how likely that was by chance.
struct RidgeCheck: Equatable, Sendable {
    let day: Date
    let held: Bool
    let chance: Double
}

/// A habit and its record: each of the last days judged with only the days
/// before it. It's told only when that beats chance.
struct RidgeHabit<Found: Equatable & Sendable>: Equatable, Sendable {
    let found: Found?
    let checks: [RidgeCheck]

    var held: Int { checks.filter(\.held).count }
    /// How many of those days chance would have been right on.
    var byChance: Double { checks.reduce(0) { $0 + $1.chance } }
    var isTold: Bool {
        found != nil && checks.count >= RidgeRules.enoughChecked && RidgeMath.luck(checks) <= RidgeRules.luck
    }

    static func make(_ days: [RidgeDay], find: (ArraySlice<RidgeDay>) -> Found?, held: (Found, RidgeDay) -> RidgeCheck?) -> RidgeHabit {
        guard days.count >= RidgeRules.namingDays, let found = find(days[...]) else { return RidgeHabit(found: nil, checks: []) }
        let first = max(RidgeRules.namingDays, days.count - RidgeRules.checkedDays)
        let checks = first < days.count ? (first..<days.count).compactMap { index in
            find(days[..<index]).flatMap { held($0, days[index]) }
        } : []
        return RidgeHabit(found: found, checks: checks)
    }
}

enum RidgeMath {
    /// How likely chance alone is right at least as often as `checks` were.
    static func luck(_ checks: [RidgeCheck]) -> Double {
        var odds = [1.0]
        for check in checks {
            var next = [Double](repeating: 0, count: odds.count + 1)
            for (right, share) in odds.enumerated() {
                next[right] += share * (1 - check.chance)
                next[right + 1] += share * check.chance
            }
            odds = next
        }
        return odds.dropFirst(checks.filter(\.held).count).reduce(0, +)
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted(), middle = sorted.count / 2
        return sorted.count % 2 == 0 ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }
}
