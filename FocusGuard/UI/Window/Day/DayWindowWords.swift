import Foundation

/// What the window says, worked out apart from the view so tests can pin it.
enum DayWindowWords {
    typealias Panel = DayPanelWords

    // MARK: Over the picture

    static func title(_ day: Date, isToday: Bool, calendar: Calendar = .current) -> String {
        var style = Date.FormatStyle.dateTime
        style.timeZone = calendar.timeZone
        let name = day.formatted(style.weekday(.wide))
        return isToday ? String(localized: "Today, \(name)", comment: "The weekday: Today, Thursday")
            : day.formatted(style.weekday(.wide).day().month(.wide))
    }

    static func goal(worked: TimeInterval, goal: TimeInterval, isToday: Bool) -> String {
        if worked >= goal { return String(localized: "Goal reached.") }
        let left = Panel.duration(((goal - worked) / 60).rounded(.up) * 60)
        return isToday ? String(localized: "\(left) to your goal.", comment: "A duration: 44m to your goal.")
            : String(localized: "\(left) under your goal.", comment: "A duration, about an earlier day")
    }

    /// "This week, so far", "14–20 Dec", "November 2026".
    static func title(_ range: DayWindowModel.Range, back: Int, today: Date, calendar: Calendar = .current) -> String {
        if back == 0 { return range == .month ? String(localized: "This month, so far") : String(localized: "This week, so far") }
        let at = calendar.date(byAdding: range.unit, value: -back, to: today) ?? today
        if range == .month {
            var style = Date.FormatStyle.dateTime
            style.timeZone = calendar.timeZone
            return at.formatted(style.month(.wide).year())
        }
        let start = calendar.dateInterval(of: .weekOfYear, for: at)?.start ?? at
        var style = Date.IntervalFormatStyle.interval
        style.timeZone = calendar.timeZone
        return (start..<calendar.startOfDay(6, from: start).addingTimeInterval(1)).formatted(style.day().month(.wide))
    }

    /// A month against the one before, up to the same day while it's going.
    static func month(_ month: InsightsWeek) -> String {
        guard let before = month.before else { return "" }
        let more = month.week.worked - before, by = Panel.duration(abs(more))
        if abs(more) < 3600 { return month.isCurrent ? String(localized: "As much as by this day last month.") : String(localized: "As much as the month before.") }
        if month.isCurrent {
            return more > 0 ? String(localized: "\(by) more than by this day last month.", comment: "A duration") : String(localized: "\(by) less than by this day last month.", comment: "A duration")
        }
        return more > 0 ? String(localized: "\(by) more than the month before.", comment: "A duration") : String(localized: "\(by) less than the month before.", comment: "A duration")
    }

    /// "89% focus rate, 21m on distractions."
    static func rate(worked: TimeInterval, away: TimeInterval) -> String {
        guard worked + away >= 60 else { return "" }
        let rate = percent(FocusRate.of(focused: worked, drifted: away))
        guard away >= 60 else { return String(localized: "\(rate) focus rate.", comment: "A percentage") }
        return String(localized: "\(rate) focus rate, \(Panel.duration(away)) on distractions.", comment: "A percentage, then a duration")
    }

    /// Against a usual day: by the same time for today, whole for another.
    static func versus(worked: TimeInterval, usual: TimeInterval?, isToday: Bool, knownDays: Int) -> String {
        guard let usual else {
            if knownDays == 0 { return String(localized: "It gets to know your days as you work.") }
            return String(localized: "It has seen \(knownDays) working days, so it says little yet.",
                          comment: "Plural on days: 1 working day / 2 working days")
        }
        if !isToday, worked < RidgeRules.workingDayFocus { return String(localized: "A day off, so there's nothing to compare.") }
        let more = worked - usual
        if abs(more) < 6 * 60 { return isToday ? String(localized: "About your usual by now.") : String(localized: "About your usual day.") }
        let by = Panel.duration(abs(more))
        if isToday {
            return more > 0 ? String(localized: "\(by) more than usual by now.", comment: "A duration") : String(localized: "\(by) less than usual by now.", comment: "A duration")
        }
        return more > 0 ? String(localized: "\(by) more than your usual day.", comment: "A duration") : String(localized: "\(by) less than your usual day.", comment: "A duration")
    }

    /// The week against as many usual days as were worked in it: a day off
    /// isn't time missing.
    static func week(_ week: RidgeWeek, known: RidgeKnown, now: TimeInterval, goal: (Date) -> TimeInterval) -> (String, String) {
        let worked = week.read.filter { $0.isWorking || ($0.day == week.today && $0.worked > 0) }
        guard !worked.isEmpty else {
            let isCurrent = week.dates.contains(week.today)
            if week.isMonth { return (isCurrent ? String(localized: "No working day yet this month.") : String(localized: "No working day that month."), "") }
            return (isCurrent ? String(localized: "No working day yet this week.") : String(localized: "No working day that week."), "")
        }
        let reached = worked.filter { $0.worked >= goal($0.day) }.count
        let goals = String(localized: "Goal reached on \(reached) of \(worked.count) days.", comment: "Plural on the second number")
        guard let usualDay = known.usualDay, let byNow = known.usual(by: now), !worked.isEmpty else {
            return (goals, "")
        }
        let usual = RidgeMath.total(worked) { $0.day == week.today ? byNow : usualDay }
        let more = week.worked - usual, by = Panel.duration(abs(more))
        if abs(more) < 15 * 60 { return (String(localized: "About as much as usual."), goals) }
        return (more > 0 ? String(localized: "\(by) more than usual for these days.", comment: "A duration, about this week so far")
                    : String(localized: "\(by) less than usual for these days.", comment: "A duration, about this week so far"), goals)
    }

    // MARK: What's said

    struct Said: Equatable {
        struct Bar: Equatable {
            enum Tone: Equatable { case plain, bad, good }
            let name: String
            /// As written beside it.
            let value: String
            let share: Double
            var tone = Tone.plain
        }

        var title: String
        var text: String
        /// How it knows.
        var proof: String
        var bars: [Bar] = []
        var checks: [RidgeCheck] = []
        /// What to light up in the picture.
        var marks: [RidgeTrace.Span] = []
    }

    /// - Parameter clock: seconds from the day's start as a time of day.
    static func say(_ kind: RidgeFinding.Kind, page: RidgePage, known: RidgeKnown, name: (String) -> String,
                    clock: (TimeInterval) -> String) -> Said? {
        switch kind {
        case .question:
            guard let question = known.question else { return nil }
            let app = name(question.key), share = tenths(Double(question.ended) / Double(question.of))
            let marks = page.pieces.filter { $0.key == question.key && $0.seconds > RidgeRules.grace }
            return Said(title: String(localized: "Is \(app) work?", comment: "An app or a site"),
                        text: String(localized: "It ends \(share) in 10 of your stretches and counts as neither work nor a distraction. You're usually back in \(Panel.duration(max(60, question.back))).",
                                     comment: "A number out of 10, then a duration"),
                        proof: String(localized: "\(question.ended) of \(question.of) stretches ended there. No other answer would change your picture as much, so it asks only this."),
                        marks: marks.map { .init(start: $0.start, end: $0.end) })
        case .sat:
            let ran = RidgeMath.total(RidgeShare.tools([page.day])) { $0.seconds }, sat = page.day.sat
            guard sat >= 60 else { return nil }
            return Said(title: String(localized: "Your tools waited \(Panel.duration(sat)) for you", comment: "A duration"),
                        text: String(localized: "Their answer was ready and you were still on a distraction."),
                        proof: String(localized: "Nothing is guessed here: the tools say when they start and finish."),
                        bars: ran > 0 ? [.init(name: String(localized: "They worked", comment: "Label of a bar: how long the user's tools ran"), value: Panel.duration(ran), share: 1),
                                         .init(name: String(localized: "Their answers sat", comment: "Label of a bar: how long answers waited"), value: Panel.duration(sat), share: min(1, sat / ran), tone: .bad)] : [],
                        marks: page.day.trace.sat)
        case .leadsOff:
            guard let lead = known.leadsOff.found else { return nil }
            let chance = max(1, Int((lead.chance * Double(lead.of)).rounded())), share = Double(lead.times) / Double(lead.of)
            let marks = zip(page.pieces, page.pieces.dropFirst()).filter { $0.key == lead.from && $1.kind == .distraction }
            return Said(title: String(localized: "\(name(lead.from)) leads you to \(name(lead.to))", comment: "Two apps or sites"),
                        text: String(localized: "\(lead.times) of \(lead.of) distractions began right after \(name(lead.from)). By chance it would be \(chance).",
                                     comment: "How often distractions began after one app"),
                        proof: proof(known.leadsOff.held, known.leadsOff.checks, known.leadsOff.byChance),
                        bars: [.init(name: String(localized: "Began there", comment: "Label of a bar: distractions that began after one app"), value: percent(share), share: 1, tone: .bad),
                               .init(name: String(localized: "By chance", comment: "Label of a bar"), value: percent(lead.chance), share: min(1, lead.chance / share))],
                        checks: known.leadsOff.checks, marks: marks.map { .init(start: $0.start, end: $1.start + 480) })
        case .bestHours:
            guard let best = known.bestHours.found else { return nil }
            let from = Double(best.hour) * 3600
            return Said(title: String(localized: "\(clock(from)) to \(clock(from + 7200)) is your clearest time", comment: "Two times of day"),
                        text: String(localized: "\(percent(best.rate)) of it is work. Across the day it's \(percent(best.overall)).", comment: "Two percentages"),
                        proof: proof(known.bestHours.held, known.bestHours.checks, known.bestHours.byChance),
                        bars: hours(known, best: best, clock: clock), checks: known.bestHours.checks, marks: [.init(start: from, end: from + 7200)])
        case .longest:
            guard let longest = page.day.longest else { return nil }
            return Said(title: String(localized: "\(Panel.duration(longest.held)) without a break", comment: "A duration: the day's longest stretch"),
                        text: String(localized: "\(clock(longest.start)) to \(clock(longest.end)), your longest that day.", comment: "Two times of day"),
                        proof: String(localized: "A look away under a minute doesn't end a stretch."),
                        marks: [.init(start: longest.start, end: longest.end)])
        }
    }

    /// How much of each hour is work, the best two marked.
    private static func hours(_ known: RidgeKnown, best: RidgeBestHours, clock: (TimeInterval) -> String) -> [Said.Bar] {
        var hours = [RidgeDay.Hour](repeating: RidgeDay.Hour(), count: RidgeDay.hourCount)
        for day in known.days {
            for (hour, time) in day.hours.enumerated() { hours[hour] = hours[hour] + time }
        }
        let enough = RidgeRules.hourTracked * Double(known.days.count)
        guard let first = hours.firstIndex(where: { $0.tracked >= enough }), let last = hours.lastIndex(where: { $0.tracked >= enough }) else { return [] }
        return (first...last).map { hour in
            Said.Bar(name: clock(Double(hour) * 3600), value: percent(hours[hour].rate), share: hours[hour].tracked >= enough ? hours[hour].rate : 0,
                     tone: hour == best.hour || hour == best.hour + 1 ? .good : .plain)
        }
    }

    static func short(_ kind: RidgeFinding.Kind) -> String {
        switch kind {
        case .question:  return String(localized: "A question")
        case .sat:       return String(localized: "Answers that sat waiting")
        case .leadsOff:  return String(localized: "What leads you off")
        case .bestHours: return String(localized: "Your best hours")
        case .longest:   return String(localized: "Your longest stretch")
        }
    }

    private static func proof(_ held: Int, _ checks: [RidgeCheck], _ chance: Double) -> String {
        String(localized: "This was so on \(held) of the last \(checks.count) days. Chance would manage \(Int(chance.rounded())).")
    }

    static func percent(_ share: Double) -> String { String(localized: "\(Int((share * 100).rounded()))%", comment: "Percentage") }
    static func tenths(_ share: Double) -> Int { min(9, max(1, Int((share * 10).rounded()))) }

    // MARK: What it knows

    struct Known: Equatable, Identifiable {
        let title: String
        let proof: String
        var checks: [RidgeCheck] = []
        /// Until it knows: how far along it is.
        var progress: (Int, Int)?
        var id: String { title }

        static func == (a: Known, b: Known) -> Bool { a.title == b.title && a.proof == b.proof && a.checks == b.checks }
    }

    static func known(_ known: RidgeKnown, name: (String) -> String, clock: (TimeInterval) -> String) -> [Known] {
        guard known.knowsUsual else {
            let days = known.days.count, need = RidgeRules.namingDays
            let ofDays = String(localized: "\(days) of \(need) working days")
            let tries = min(RidgeRules.tries, known.lengths.map(\.started).max() ?? 0)
            return [
                Known(title: String(localized: "Your usual day"), proof: ofDays, progress: (days, need)),
                Known(title: String(localized: "The length you finish"), proof: String(localized: "\(tries) of \(RidgeRules.tries) sessions of one length"), progress: (tries, RidgeRules.tries)),
                Known(title: short(.bestHours), proof: ofDays, progress: (days, need)),
                Known(title: short(.leadsOff), proof: ofDays, progress: (days, need)),
            ]
        }
        var out: [Known] = []
        if known.leadsOff.isTold, let lead = known.leadsOff.found {
            out.append(Known(title: String(localized: "\(name(lead.from)) leads you to \(name(lead.to))", comment: "Two apps or sites"),
                             proof: proof(known.leadsOff.held, known.leadsOff.checks, known.leadsOff.byChance), checks: known.leadsOff.checks))
        } else {
            out.append(Known(title: short(.leadsOff), proof: String(localized: "Nothing stands out from chance.")))
        }
        if known.bestHours.isTold, let best = known.bestHours.found {
            let from = Double(best.hour) * 3600
            out.append(Known(title: String(localized: "\(clock(from)) to \(clock(from + 7200)) is your clearest time", comment: "Two times of day"),
                             proof: proof(known.bestHours.held, known.bestHours.checks, known.bestHours.byChance), checks: known.bestHours.checks))
        } else {
            out.append(Known(title: short(.bestHours), proof: String(localized: "Nothing stands out from chance.")))
        }
        let habit = known.suggestion()
        if habit.reason == .habit, let length = known.lengths.first(where: { $0.minutes == habit.minutes }) {
            out.append(Known(title: String(localized: "You finish \(length.minutes) minutes \(Panel.tenths(length)) times in 10"),
                             proof: String(localized: "\(length.finished) of \(length.started) of your own sessions")))
        }
        if known.usualSat >= 60 {
            out.append(Known(title: String(localized: "Answers sit about \(Panel.duration(known.usualSat)) a day", comment: "A duration: how long tools' answers wait"),
                             proof: String(localized: "Timed by the tools themselves")))
        }
        return out
    }

    // MARK: The pointer

    static func look(_ look: RidgePage.Look, at time: String, name: (String) -> String) -> String {
        switch look {
        case .held(let held, let app):
            let into = Panel.duration(max(60, held))
            guard let app else { return String(localized: "\(time), \(into) in, a short look away", comment: "A time of day, then how long the user had been focused") }
            return String(localized: "\(time), \(into) in, \(name(app))", comment: "A time of day, how long the user had been focused, and the app")
        case .waited(let key, let seconds):
            return String(localized: "\(time), \(name(key)) while a tool worked, \(Panel.duration(seconds))", comment: "A time of day, an app or site, a duration: time away that cost nothing")
        case .away(let key, let kind, let seconds):
            let long = Panel.duration(seconds)
            switch kind {
            case .call:        return String(localized: "\(time), in a call, \(long)", comment: "A time of day, then a duration")
            case .distraction: return String(localized: "\(time), away on \(name(key)), \(long)", comment: "A time of day, a distraction, a duration")
            default:           return String(localized: "\(time), in \(name(key)), \(long)", comment: "A time of day, an app that's neither work nor a distraction, a duration")
            }
        }
    }
}
