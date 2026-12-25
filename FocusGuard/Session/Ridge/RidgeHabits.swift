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
        var hours = [RidgeDay.Hour](repeating: RidgeDay.Hour(), count: RidgeDay.hourCount)
        var whole = RidgeDay.Hour()
        for day in days {
            for (hour, time) in day.hours.enumerated() {
                hours[hour] = hours[hour] + time
                whole = whole + time
            }
        }
        let overall = whole.rate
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
        let all: Int = opened.values.reduce(0, +)
        var of = 0
        for day in days { of += day.distractions }
        guard of > 0, all > 0 else { return nil }
        func chance(_ key: String) -> Double { Double(opened[key] ?? 0) / Double(all) }
        let often = leads.filter { (key: String, lead: RidgeDay.Lead) -> Bool in
            let share = Double(lead.times) / Double(of)
            return lead.times >= RidgeRules.leadTimes && share >= RidgeRules.leadLift * chance(key)
        }
        guard let from = RidgeMath.most(often.mapValues(\.times)), let top = often[from], let to = RidgeMath.most(top.to) else { return nil }
        return RidgeLeadsOff(from: from, to: to, times: top.times, of: of, seconds: top.seconds, chance: chance(from))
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
    var byChance: Double { RidgeMath.total(checks) { $0.chance } }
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
    /// Adds up one number of each item. Its types are spelled out, so older
    /// compilers don't have to work them out inside longer sums.
    static func total<Item>(_ items: some Sequence<Item>, _ value: (Item) -> Double) -> Double {
        var sum = 0.0
        for item in items { sum += value(item) }
        return sum
    }

    static func average<Item>(_ items: [Item], _ value: (Item) -> Double) -> Double {
        items.isEmpty ? 0 : total(items, value) / Double(items.count)
    }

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

    /// The one there's most of; of two as many, the first by name.
    static func most(_ counts: [String: Int]) -> String? {
        var best: (key: String, count: Int)?
        for (key, count) in counts {
            guard let current = best else {
                best = (key, count)
                continue
            }
            if count > current.count || (count == current.count && key < current.key) { best = (key, count) }
        }
        return best?.key
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted(), middle = sorted.count / 2
        return sorted.count % 2 == 0 ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }
}
