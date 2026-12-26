import Foundation

/// The evening notification: "Today: 3h 40m focused. 20 minutes short of
/// your 4h goal. Best stretch: Comeback Run, 14:05–14:55. Best time to start
/// tomorrow: 10:00." With a tip for tomorrow it reads "Day done: goal met",
/// "3h 12m focused at 86%." and the tip, and gets a button that plans it.
struct EveningWrapUp: Equatable {
    struct Stretch: Equatable {
        /// The session's name.
        let name: String
        let start: Date
        let end: Date
    }

    let focusedMinutes: Int
    let goalMinutes: Int
    /// Days in a row the goal was met, today included; 0 when today missed it.
    let streak: Int
    /// Today's session with the most focused time.
    let best: Stretch?
    /// When to start tomorrow, if there's enough history to say.
    let tomorrowStart: Date?
    /// Today's focus rate, in percent, when there was anything to rate.
    var focusPercent: Int?
    /// One thing to set up for tomorrow.
    var tip: EveningTip?
    /// The longest focus without a break. Set, it's the short line: the day, and nothing to plan.
    var longest: TimeInterval?
    /// A day that needn't reach the goal: nothing is said of what's left to it.
    var isDayOff = false

    var goalHit: Bool { focusedMinutes >= goalMinutes }

    /// "Goal hit: 4h 25m focused", "Today: 3h 40m focused"; with a tip,
    /// "Day done: goal met", "Day done: 1h 40m of 4h".
    var title: String {
        let focused = FocusGoal.format(minutes: focusedMinutes)
        if tip != nil {
            return goalHit
                ? String(localized: "Day done: goal met")
                : String(localized: "Day done: \(focused) of \(FocusGoal.format(minutes: goalMinutes))")
        }
        return goalHit ? String(localized: "Goal hit: \(focused) focused") : String(localized: "Today: \(focused) focused")
    }

    func body(locale: Locale = .current, calendar: Calendar = .current) -> String {
        if let longest { return short(longest) }
        func time(_ date: Date) -> String { HabitFormat.time(date, locale: locale, calendar: calendar) }
        let bestStretch = best.map { String(localized: "Best stretch: \($0.name), \(time($0.start))–\(time($0.end)).") }
        if let tip {
            if goalHit {
                let focused = FocusGoal.format(minutes: focusedMinutes)
                var sentences = [focusPercent.map { String(localized: "\(focused) focused at \($0)%.") }
                    ?? String(localized: "\(focused) focused.")]
                if streak >= 2 { sentences.append(String(localized: "That's \(streak) days in a row.", comment: "streak is 2 or more")) }
                return (sentences + [tip.text]).joined(separator: " ")
            }
            // The title has the numbers; a plain "best time" tip gets the best stretch beside it.
            return ((tip.kind == .bestStart ? [bestStretch].compactMap { $0 } : []) + [tip.text]).joined(separator: " ")
        }

        let goal = FocusGoal.format(minutes: goalMinutes)
        var sentences: [String] = []
        let difference = abs(focusedMinutes - goalMinutes)
        if difference == 0 {
            sentences.append(String(localized: "Right on your \(goal) goal."))
        } else {
            let amount = HabitFormat.amount(minutes: difference)
            sentences.append(goalHit
                ? String(localized: "\(amount) over your \(goal) goal.")
                : String(localized: "\(amount) short of your \(goal) goal."))
        }
        if goalHit, streak >= 2 {
            sentences.append(String(localized: "That's \(streak) days in a row.", comment: "streak is 2 or more"))
        } else if let bestStretch {
            sentences.append(bestStretch)
        }
        if let tomorrowStart {
            sentences.append(String(localized: "Best time to start tomorrow: \(time(tomorrowStart))."))
        }
        return sentences.joined(separator: " ")
    }

    /// "Goal reached, 5 days in a row. Longest without a break: 58m."
    private func short(_ longest: TimeInterval) -> String {
        let day: String
        if goalHit {
            day = streak >= 2 ? String(localized: "Goal reached, \(streak) days in a row.", comment: "streak is 2 or more") : String(localized: "Goal reached.")
        } else {
            // The day may go on for a while.
            day = isDayOff ? "" : String(localized: "\(FocusGoal.format(minutes: goalMinutes - focusedMinutes)) to your goal.", comment: "A duration: 44m to your goal.")
        }
        let best = longest >= RidgeRules.endedAfter ? String(localized: "Longest without a break: \(DayPanelWords.duration(longest)).", comment: "A duration") : ""
        return [day, best].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Tomorrow's free slot nearest the hour this Mac usually focuses best,
    /// or that hour itself when the calendar can't be read.
    /// - Parameters:
    ///   - peakHour: the hour with the most focused time lately; nil without history.
    ///   - tomorrowBusy: tomorrow's calendar events; nil when the calendar can't be read.
    static func bestStart(peakHour: Int?, tomorrowBusy: [DateInterval]?, sessionMinutes: Int,
                          now: Date, calendar: Calendar = .current) -> Date? {
        guard let peakHour,
              let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)),
              let peak = calendar.date(bySettingHour: peakHour, minute: 0, second: 0, of: tomorrow) else { return nil }
        guard let busy = tomorrowBusy else { return peak }
        guard let from = calendar.date(bySettingHour: 7, minute: 0, second: 0, of: tomorrow),
              let to = calendar.date(bySettingHour: HabitSchedule.dayEndHour, minute: 0, second: 0, of: tomorrow),
              to > from else { return peak }
        let starts = FreeSlots.candidates(busy: busy, in: DateInterval(start: from, end: to),
                                          length: TimeInterval(sessionMinutes * 60),
                                          grid: HabitSchedule.slotGrid, calendar: calendar)
        // Nearest the peak; on a tie, the earlier one.
        return starts.min { abs($0.timeIntervalSince(peak)) < abs($1.timeIntervalSince(peak)) }
    }
}

/// The wrap-up's one thing for tomorrow, found by fixed rules over tracked
/// time (the weekly coach's, where they fit a single day), with the
/// session its button plans.
struct EveningTip: Equatable {
    enum Kind: Equatable {
        /// Most of today's drift came from one hour on: hold that hour tomorrow.
        case driftHour
        /// Days that start early focus more (the coach's late starts).
        case startEarlier
        /// Just the best time to start tomorrow.
        case bestStart
    }

    let kind: Kind
    /// "Tomorrow, start before 10:00: your early days focused 1h 10m more."
    let text: String
    /// The session the button plans, tomorrow.
    let slot: Date
    /// "Plan it for 15:00", "Plan tomorrow".
    let button: String
    /// What it's about, to not say the same thing again evening after evening.
    var topic = ""

    /// Evenings a tip on the same topic stays away after being shown.
    static let quietEvenings = 3

    /// The first rule that has something to say. A missed goal looks at
    /// today's drift first; a met one at how the day started. Nothing for a
    /// day that isn't counted (a weekend, unless it counts), and nothing on a
    /// topic in `shown`, what the last evenings said.
    /// - Parameters:
    ///   - today: today so far.
    ///   - recent: the last two weeks, today included.
    ///   - gapMinutes: how far short of today's goal; 0 or less when met.
    ///   - tomorrowStart: the wrap-up's best time to start tomorrow.
    ///   - sessionMinutes: the length a session starts at.
    ///   - morningHour: when the morning plan starts going out; a first
    ///     session an hour after it counts as late.
    static func choose(today: CoachData, recent: CoachData, gapMinutes: Int, tomorrowStart: Date?,
                       sessionMinutes: Int, morningHour: Int, now: Date, weekendsCount: Bool = false, shown: Set<String> = [],
                       locale: Locale = .current, calendar: Calendar = .current) -> EveningTip? {
        if !weekendsCount, let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDateInWeekend(tomorrow) {
            return nil
        }
        let goalMet = gapMinutes <= 0
        if !goalMet, let tip = driftHour(today: today, gapMinutes: gapMinutes, sessionMinutes: sessionMinutes,
                                         now: now, locale: locale, calendar: calendar), !shown.contains(tip.topic) {
            return tip
        }
        if let tip = startEarlier(today: today, recent: recent, goalMet: goalMet, morningHour: morningHour,
                                  tomorrowStart: tomorrowStart, now: now, locale: locale, calendar: calendar), !shown.contains(tip.topic) {
            return tip
        }
        guard let tomorrowStart else { return nil }
        let clock = HabitFormat.time(tomorrowStart, locale: locale, calendar: calendar)
        let topic = "start|\(calendar.component(.hour, from: tomorrowStart))"
        guard !shown.contains(topic) else { return nil }
        return EveningTip(kind: .bestStart, text: String(localized: "Best time to start tomorrow: \(clock)."),
                          slot: tomorrowStart, button: String(localized: "Plan it for \(clock)"), topic: topic)
    }

    /// The two hours (from 07:00, up to 19:00) today's drift peaked in, when
    /// one distraction took 20 minutes or more of them: a session then is
    /// what would have stopped it. Not drift long after work ended.
    static func driftHour(today: CoachData, gapMinutes: Int, sessionMinutes: Int, now: Date,
                          locale: Locale = .current, calendar: Calendar = .current) -> EveningTip? {
        let drift = today.events.filter { $0.kind == .distraction }
        var byHour = [TimeInterval](repeating: 0, count: 24)
        for event in drift { byHour[calendar.component(.hour, from: event.start)] += event.duration }
        func twoHours(_ hour: Int) -> TimeInterval { byHour[hour] + byHour[hour + 1] }
        // On a tie, the window that starts with the drift, not the hour before it.
        guard let hour = (7..<HabitSchedule.dayEndHour).max(by: { (twoHours($0), byHour[$0], $1) < (twoHours($1), byHour[$1], $0) }),
              twoHours(hour) >= 10 * 60 else { return nil }
        // Work over for the day: tomorrow's session then would be a new habit, not a fix.
        let lastSession = today.sessions.map { calendar.component(.hour, from: $0.end) }.max() ?? 17
        guard hour < max(17, lastSession + 2) else { return nil }
        let inWindow = drift.filter { (hour...(hour + 1)).contains(calendar.component(.hour, from: $0.start)) }
        let after = inWindow
        let byTarget = Dictionary(grouping: after, by: \.target).mapValues { $0.reduce(0) { $0 + $1.duration } }
        guard let top = byTarget.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }), top.value >= 20 * 60,
              let name = after.first(where: { $0.target == top.key })?.name,
              let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)),
              let slot = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: tomorrow) else { return nil }
        let clock = HabitFormat.time(slot, locale: locale, calendar: calendar)
        let lead = top.value * 2 > TimeInterval(gapMinutes * 60)
            ? String(localized: "Most of the gap was \(name) after \(clock).")
            : String(localized: "\(name) took \(HabitFormat.amount(minutes: Int(top.value / 60))) after \(clock).")
        let plan = String(localized: "Tomorrow, a \(sessionMinutes)-minute session at \(clock) holds that hour.")
        return EveningTip(kind: .driftHour,
                          text: "\(lead) \(plan)",
                          slot: slot, button: String(localized: "Plan it for \(clock)"), topic: "drift|\(top.key)|\(hour)")
    }

    /// The coach's late starts over `recent`. On a missed day only when
    /// today started late too.
    static func startEarlier(today: CoachData, recent: CoachData, goalMet: Bool, morningHour: Int,
                             tomorrowStart: Date?, now: Date,
                             locale: Locale = .current, calendar: Calendar = .current) -> EveningTip? {
        let cutoff = (morningHour + 1) * 60
        func minutes(_ date: Date) -> Int {
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
        guard case .lateStarts(let f)? = CoachPatternFinder.lateStarts(recent, cutoff: cutoff, calendar: calendar) else {
            return nil
        }
        if !goalMet, let first = today.sessions.map(\.start).min(), minutes(first) < cutoff { return nil }
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)),
              let morning = calendar.date(bySettingHour: morningHour, minute: 0, second: 0, of: tomorrow) else { return nil }
        // The best time to start, when it's early enough; else the morning plan's hour.
        let slot = tomorrowStart.flatMap { minutes($0) < cutoff && minutes($0) >= 7 * 60 ? $0 : nil } ?? morning
        let before = CoachDraft.clock(minutes: cutoff, locale: locale, calendar: calendar)
        return EveningTip(kind: .startEarlier,
                          text: String(localized: "Tomorrow, start before \(before): your early days focused \(CoachDraft.duration(f.earlyFocus - f.lateFocus)) more."),
                          slot: slot,
                          button: goalMet
                            ? String(localized: "Plan tomorrow")
                            : String(localized: "Plan it for \(HabitFormat.time(slot, locale: locale, calendar: calendar))"),
                         topic: "earlier")
    }
}

/// What the wrap-up's tip said lately, so it isn't the same every evening.
enum EveningTipMemory {
    static let key = "habits.eveningTipsShown"

    /// Topics shown in the last `EveningTip.quietEvenings` evenings.
    static func recent(_ defaults: UserDefaults = .standard, now: Date = .now) -> Set<String> {
        let shown = defaults.dictionary(forKey: key) as? [String: Double] ?? [:]
        let since = now.timeIntervalSinceReferenceDate - TimeInterval(EveningTip.quietEvenings) * 86_400
        return Set(shown.filter { $0.value > since }.keys)
    }

    static func remember(_ tip: EveningTip, _ defaults: UserDefaults = .standard, now: Date = .now) {
        guard !tip.topic.isEmpty else { return }
        var shown = defaults.dictionary(forKey: key) as? [String: Double] ?? [:]
        let since = now.timeIntervalSinceReferenceDate - TimeInterval(EveningTip.quietEvenings) * 86_400
        shown = shown.filter { $0.value > since }
        shown[tip.topic] = now.timeIntervalSinceReferenceDate
        defaults.set(shown, forKey: key)
    }
}
