import Foundation
import SwiftData

/// The menu's numbers (today's focus, the day strip, the streak, the best
/// run, Insights, apps by time), computed off the main thread.
///
/// Each call reads through its own fresh `ModelContext` on this actor, so
/// SwiftData's per-object work (hundreds of milliseconds for a week of
/// events) never runs on the main thread, where it froze pane animations
/// and the 1 s tick. Results are plain values. A background context sees
/// what the main context has saved; the tracker saves every few seconds.
actor StatsStore {
    private let container: ModelContainer
    /// Summaries of finished days, which don't change unless events are
    /// reclassified or erased (`.activityTotalsChanged` clears them). The
    /// menu's streak fills the last 60 at launch; Reports and Apps & Sites
    /// then add these up instead of reading every event again.
    private var pastDays: [Date: DaySummary] = [:]
    /// Days kept at most, oldest dropped first (a few KB each).
    private let keptDays = 400
    /// The Analyzer's reading of finished days, kept the same way.
    private var analyzed: [Date: AnalyzerDay] = [:]
    /// Finished days as the day's rules read them, days off too, by the hour
    /// they start at (`RidgeClock`).
    private var ridged: [Date: RidgeDay] = [:]
    private var ridgeHour: Int?
    /// When that was worked out. It takes weeks of days, and sorting an app
    /// hardly moves it: kept as long as what those days say, also then.
    private var ridgeHourAt: Date?
    /// What the apps and sites in `ridged` are called.
    private var ridgeNames: [String: RidgeName] = [:]
    /// What those days say, kept for a while: the menu asks every few seconds,
    /// and only today changes that fast.
    private var ridgeKnown: (day: Date, at: Date, leftAlone: Set<String>, mayAsk: Bool, known: RidgeKnown, usual: [Float])?

    init(container: ModelContainer) {
        self.container = container
    }

    func forgetPastDays() {
        pastDays = [:]
        analyzed = [:]
        ridged = [:]
        ridgeKnown = nil
    }

    /// Summaries of finished `days`, making only the ones not kept yet, from
    /// one read of their events.
    private func pastSummaries(_ context: ModelContext, days: [Date], calendar: Calendar = .current) -> [DaySummary] {
        let missing = days.filter { pastDays[$0] == nil }
        if !missing.isEmpty {
            for summary in DaySummary.make(days: missing, context: context, calendar: calendar) {
                pastDays[summary.day] = summary
            }
            if pastDays.count > keptDays {
                for day in pastDays.keys.sorted().prefix(pastDays.count - keptDays) where !days.contains(day) {
                    pastDays[day] = nil
                }
            }
        }
        return days.compactMap { pastDays[$0] }
    }

    /// Breakdowns of finished days in `[from, before)`.
    private func pastBreakdowns(_ context: ModelContext, from: Date, before: Date,
                                calendar: Calendar = .current) -> [DailyBreakdown] {
        let days = days(context, now: before, calendar: calendar).days(from: from, to: calendar.startOfDay(for: before))
        return pastSummaries(context, days: days, calendar: calendar).map(\.dailyBreakdown)
    }

    /// Whole days for a report to add up: kept summaries for finished days,
    /// today's read fresh.
    private func days(_ context: ModelContext, now: Date, calendar: Calendar = .current) -> DaySummaries {
        DaySummaries(context: context, now: now, calendar: calendar) { self.pastSummaries(context, days: $0, calendar: calendar) }
    }

    private func streak(_ context: ModelContext, now: Date) -> Int {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let from = calendar.date(byAdding: .day, value: -StreakCalculator.lookbackDays, to: today) ?? today
        let totals = Dictionary(uniqueKeysWithValues: pastBreakdowns(context, from: from, before: today).map { ($0.date, $0.focus) })
        return StreakCalculator.streak(focusByDay: totals, now: now, calendar: calendar)
    }

    private func read<T>(_ body: (ModelContext) -> T) -> T {
        body(ModelContext(container))
    }

    /// Activity for "Pick up where you left off", newest first.
    func pickUpEvents(from: Date, before: Date, focusOnly: Bool) -> [PickUpEvent] {
        read { context in
            let focus = Classification.focus.rawValue
            var descriptor = FetchDescriptor<ActivityEvent>(
                predicate: focusOnly
                    ? #Predicate { $0.endedAt >= from && $0.startedAt < before && $0.classificationRaw == focus }
                    : #Predicate { $0.endedAt >= from && $0.startedAt < before },
                sortBy: [SortDescriptor(\.endedAt, order: .reverse)]
            )
            descriptor.fetchLimit = 1000
            return Persistence.fetch(context, descriptor).map {
                PickUpEvent(bundleId: $0.bundleIdentifier, appName: $0.appName, title: $0.windowTitle, url: $0.url,
                            startedAt: $0.startedAt, endedAt: $0.endedAt, classification: $0.classification,
                            sessionGoal: $0.session?.goal)
            }
        }
    }

    func menuStats(now: Date, includeStreak: Bool) -> MenuStats.Update {
        read { context in
            let dayStart = Calendar.current.startOfDay(for: now)
            let descriptor = FetchDescriptor<ActivityEvent>(
                predicate: #Predicate { $0.endedAt >= dayStart },
                sortBy: [SortDescriptor(\.startedAt)]
            )
            let events = Persistence.fetch(context, descriptor)
            var focus: TimeInterval = 0, neutral: TimeInterval = 0, distraction: TimeInterval = 0
            var sessionEvents: [ActivityEvent] = []
            for event in events {
                let duration = max(0, event.endedAt.timeIntervalSince(max(event.startedAt, dayStart)))
                switch event.classification ?? .neutral {
                case .focus:       focus += duration
                case .neutral:     neutral += duration
                case .distraction: distraction += duration
                }
                if event.session != nil { sessionEvents.append(event) }
            }
            return MenuStats.Update(
                today: BreakdownSnapshot(focus: focus, neutral: neutral, distraction: distraction),
                spans: MenuInsightsBuilder.mergedSpans(events, from: dayStart),
                bestZone: FocusRuns.compute(FocusRuns.spans(from: sessionEvents), now: now).longest,
                streak: includeStreak ? streak(context, now: now) : nil
            )
        }
    }

    func today(now: Date) -> TodayInsights {
        read { context in
            let dayStart = Calendar.current.startOfDay(for: now)
            let priorStart = Calendar.current.date(byAdding: .day, value: -7, to: dayStart) ?? dayStart
            let prior = pastBreakdowns(context, from: priorStart, before: dayStart)
            return MenuInsightsBuilder.day(now, context: context, now: now, prior: prior)
        }
    }

    func week(streak: Int, now: Date) -> WeekInsights {
        read { MenuInsightsBuilder.week(context: $0, streak: streak, now: now) }
    }

    /// An earlier week, whole, or this one so far.
    func week(streak: Int, containing date: Date, now: Date) -> WeekInsights {
        read { MenuInsightsBuilder.week(context: $0, streak: streak, containing: date, now: now) }
    }

    /// Apps and sites by time. Whole days up to now add up their summaries.
    func usageRows(from: Date, to: Date, limit: Int) -> [UsageRow] {
        read { context in
            // Today's summary runs to the latest event, so only a range up
            // to now can use it.
            guard abs(to.timeIntervalSinceNow) < 300,
                  let summaries = days(context, now: to).summaries(from: from, to: to) else {
                return MenuInsightsBuilder.usageRows(context: context, from: from, to: to, limit: limit)
            }
            var apps: [String: ReportBuilder.AppGroup] = [:]
            for day in summaries {
                for (key, group) in day.apps {
                    if apps[key] == nil { apps[key] = group } else { apps[key]?.add(group) }
                }
            }
            return MenuInsightsBuilder.usageRows(ReportBuilder.topApps(apps, limit: 40), limit: limit)
        }
    }

    /// Apps and sites with the time inside sessions split out.
    func appUsage(from: Date, to: Date, limit: Int) -> [UsageRow] {
        read { MenuInsightsBuilder.appUsage(context: $0, from: from, to: to, limit: limit) }
    }

    // MARK: - Window pages

    func todayPage(day: Date, now: Date) -> TodayPageData {
        read { context in
            TodayPageData(model: TodayModelBuilder.build(day: day, context: context, now: now),
                          hasSessions: Persistence.fetchCount(context, FetchDescriptor<Session>()) > 0,
                          streak: streak(context, now: now))
        }
    }

    /// A week or month report, added up from day summaries: finished days
    /// kept here, today's read fresh.
    func reports(period: ReportPeriod, offset: Int, now: Date, historyStart: Date?,
                 weekendsCount: Bool) -> ReportsModel {
        read { context in
            ReportsModelBuilder.build(period: period, offset: offset, context: context, now: now,
                                      historyStart: historyStart, weekendsCount: weekendsCount,
                                      summaries: days(context, now: now))
        }
    }

    // MARK: - Ask

    /// The facts behind an answer on the Ask page, added up from day
    /// summaries, plus the sessions for "how long should my sessions be".
    /// The coach's question, and ones it can't answer, don't need the
    /// store (`AskEngine`).
    func askFacts(_ question: AskQuestion, settings: AskContext, now: Date,
                  calendar: Calendar = .current, locale: Locale = .current) -> AskFacts {
        read { context in
            var builder = AskFactsBuilder(now: now, calendar: calendar, locale: locale, context: settings)
            let summaries = days(context, now: now, calendar: calendar)
            let today = calendar.startOfDay(for: now)
            let monthStart = calendar.date(byAdding: .day, value: 1 - AskFactsBuilder.lookbackDays, to: today) ?? today
            let weekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? today
            let month = summaries.summaries(from: monthStart, to: now) ?? []
            let (narrowed, scope) = builder.narrowed(month, to: question)
            builder.scope = scope
            switch question.intent {
            case .bestHours:
                let count = sessionCount(context, from: monthStart, to: now)
                if question.weekdays.count >= 2 {
                    return builder.weekdayCompare(month, first: question.weekdays[0], second: question.weekdays[1])
                }
                if question.asksWhichDay { return builder.bestDay(month, sessionCount: count) }
                return builder.saysItCantNarrow(question, builder.bestHours(narrowed, sessionCount: count, within: question.hours, narrowed: scope != nil))
            case .pullsAway:
                return builder.saysItCantNarrow(question, builder.pullsAway(narrowed, hours: question.hours,
                                                                            sessionCount: sessionCount(context, from: monthStart, to: now),
                                                                            phrase: scope?.phrase))
            case .weekCompare:
                let lastStart = calendar.date(byAdding: .weekOfYear, value: -1, to: weekStart) ?? weekStart
                let sameEnd = min(weekStart, lastStart.addingTimeInterval(now.timeIntervalSince(weekStart)))
                return builder.weekCompare(thisWeek: summaries.breakdown(from: weekStart, to: now),
                                           sameDaysLast: summaries.breakdown(from: lastStart, to: sameEnd),
                                           lastWeek: summaries.breakdown(from: lastStart, to: weekStart),
                                           sessionsThisWeek: sessionCount(context, from: weekStart, to: now),
                                           sessionsLastWeek: sessionCount(context, from: lastStart, to: weekStart))
            case .driftDay:
                // Finished days only: today's part-day would look light.
                let from = calendar.date(byAdding: .day, value: -AskFactsBuilder.lookbackDays, to: today) ?? today
                return builder.driftDay(summaries.summaries(from: from, to: today) ?? [],
                                        sessionCount: sessionCount(context, from: from, to: today))
            case .sessionLength:
                let sessions = builder.narrowed(askSessions(context, from: monthStart, to: now), to: question)
                return builder.saysItCantNarrow(question, builder.sessionLength(sessions, named: question.minutes))
            case .appTime:
                let from = min(monthStart, calendar.date(byAdding: .weekOfYear, value: -3, to: weekStart) ?? monthStart)
                return builder.appTime(summaries.summaries(from: from, to: now) ?? [], question: question.text,
                                       period: question.period)
            case .coachExperiment, .unknown:
                return builder.cantAnswer(suggestion: nil)
            }
        }
    }

    // MARK: - Analyzer

    /// The Analyzer's reading of finished `days` (each a start of day, in
    /// order), for those with enough tracked to be working days. The day
    /// summaries say which, so a day off never reads an event.
    private func analyzerDays(_ context: ModelContext, days: [Date], busy: [DateInterval], calendar: Calendar) -> [AnalyzerDay] {
        let tracked = pastSummaries(context, days: days, calendar: calendar).filter {
            $0.breakdown.focus + $0.breakdown.neutral + $0.breakdown.distraction >= AnalyzerRules.workingDayTracked
                && $0.breakdown.focus >= AnalyzerRules.workingDayFocus
        }.map(\.day)
        let missing = tracked.filter { analyzed[$0] == nil }
        if let first = missing.first, let last = missing.last {
            let data = CoachDataReader.read(context, interval: DateInterval(start: first, end: calendar.startOfDay(1, from: last)))
            for day in missing {
                let end = calendar.startOfDay(1, from: day)
                analyzed[day] = AnalyzerDayBuilder.make(day: day, events: data.events.filter { $0.end >= day && $0.start < end },
                                                        sessions: data.sessions, busy: busy, calendar: calendar)
            }
            if analyzed.count > keptDays {
                for day in analyzed.keys.sorted().prefix(analyzed.count - keptDays) where !tracked.contains(day) {
                    analyzed[day] = nil
                }
            }
        }
        return tracked.compactMap { analyzed[$0] }
    }

    /// For settling an experiment's finished days.
    func analyzerDays(_ days: [Date], busy: [DateInterval], calendar: Calendar = .current) -> [AnalyzerDay] {
        read { analyzerDays($0, days: days.sorted(), busy: busy, calendar: calendar) }
    }

    /// The Analyzer page: the last 4 weeks of finished days against the 4 before.
    func analyzerReport(now: Date, weekendsCount: Bool, muted: Set<AnalyzerCause>, busy: [DateInterval],
                        waits: [WaitRecord] = [], ruledOut: Set<String> = [], lessons: AnalyzerLessons = AnalyzerLessons(),
                        calendar: Calendar = .current) -> AnalyzerReport {
        read { context in
            let today = calendar.startOfDay(for: now)
            let from = calendar.startOfDay(-AnalyzerRules.periodDays, from: today)
            let earlier = calendar.startOfDay(-2 * AnalyzerRules.periodDays, from: today)
            let summaries = self.days(context, now: now, calendar: calendar)
            // Days with time tracked and too little focus, for the days that got away.
            let quiet = pastSummaries(context, days: summaries.days(from: from, to: today), calendar: calendar).filter {
                $0.breakdown.total >= AnalyzerRules.workingDayTracked && $0.breakdown.focus < AnalyzerRules.workingDayFocus
            }.map { AnalyzerQuietDay(day: $0.day, tracked: $0.breakdown.total, distraction: $0.breakdown.distraction) }
            return AnalyzerReport.make(period: DateInterval(start: from, end: today),
                                       days: analyzerDays(context, days: summaries.days(from: from, to: today), busy: busy, calendar: calendar),
                                       before: analyzerDays(context, days: summaries.days(from: earlier, to: from), busy: busy, calendar: calendar),
                                       muted: muted, weekendsCount: weekendsCount, waits: waits, ruledOut: ruledOut,
                                       lessons: lessons, quiet: quiet, calendar: calendar)
        }
    }

    // MARK: - The day's rules

    /// What the last working days say, and today so far. The user's day
    /// starts at the hour nothing ever happens, so work past midnight belongs
    /// to the day it began on. The menu's "today" still turns at midnight.
    ///
    /// - Parameters:
    ///   - runs: every run the tools timed.
    ///   - waits: the waits, for how long answers sat.
    func ridge(now: Date, runs: [RunRecord], waits: [WaitRecord], leftAlone: Set<String> = [], mayAsk: Bool = true,
               calendar: Calendar = .current) -> RidgeReport {
        read { context in
            let (hour, today) = ridgeToday(context, now: now, calendar: calendar)
            func span(_ day: Date) -> DateInterval { RidgeClock.span(of: day, startHour: hour, calendar: calendar) }
            func withSat(_ day: RidgeDay) -> RidgeDay {
                var day = day
                day.sat = RidgeReader.sat(waits, in: span(day.day))
                return day
            }

            // Back in steps, until there are enough working days.
            func learn() -> RidgeKnown {
                var working: [RidgeDay] = [], back = 0
                while working.count < RidgeRules.periodDays, back < Self.ridgeLookback {
                    let days = (1...Self.ridgeStep).reversed().map { calendar.startOfDay(-(back + $0), from: today) }
                    working = ridgeDays(context, days: days, now: now, runs: runs, span: span).filter(\.isWorking) + working
                    back += Self.ridgeStep
                }
                return .make(working.map(withSat), leftAlone: leftAlone, mayAsk: mayAsk)
            }
            if ridgeKnown?.day != today || ridgeKnown?.leftAlone != leftAlone || ridgeKnown?.mayAsk != mayAsk
                || now.timeIntervalSince(ridgeKnown?.at ?? .distantPast) > Self.ridgeKept {
                let known = learn()
                ridgeKnown = (today, now, leftAlone, mayAsk, known, known.knowsUsual ? RidgeTrace.usual(known.days.map(\.trace)) : [])
            }
            let known = ridgeKnown?.known ?? RidgeKnown(), usual = ridgeKnown?.usual ?? []
            let sofar = DateInterval(start: span(today).start, end: max(span(today).start, min(now, span(today).end)))
            let data = CoachDataReader.read(context, interval: sofar)
            let sums = RidgeDay.read(RidgeReader.input(day: today, span: sofar, data: data, runs: runs, isOver: false))
            return RidgeReport(known: known, usual: usual, at: now, start: span(today).start, today: withSat(sums),
                               startHour: hour, window: RidgeClock.window(known.days))
        }
    }

    /// The hour the user's day starts over at, and the day it is now.
    private func ridgeToday(_ context: ModelContext, now: Date, calendar: Calendar) -> (hour: Int, today: Date) {
        if let ridgeHour, let ridgeHourAt, abs(now.timeIntervalSince(ridgeHourAt)) < Self.ridgeKept {
            return (ridgeHour, RidgeClock.day(of: now, startHour: ridgeHour, calendar: calendar))
        }
        let hour = ridgeStartHour(context, now: now, calendar: calendar)
        ridgeHourAt = now
        if hour != ridgeHour {
            ridged = [:]
            ridgeKnown = nil
            ridgeHour = hour
        }
        return (hour, RidgeClock.day(of: now, startHour: hour, calendar: calendar))
    }

    /// One day for the window, days off too: today up to `now`, an earlier
    /// one whole.
    ///
    /// - Parameter date: any calendar day; nil or one still to come is today.
    func ridgePage(_ date: Date?, now: Date, runs: [RunRecord], waits: [WaitRecord], calendar: Calendar = .current) -> RidgePage {
        read { ridgePage($0, date, now: now, runs: runs, waits: waits, calendar: calendar).page }
    }

    /// The same with its sessions, and what was in them, for the menu's Insights.
    func insightsDay(_ date: Date?, now: Date, runs: [RunRecord], waits: [WaitRecord], calendar: Calendar = .current) -> InsightsDay {
        read { context in
            let (page, data) = ridgePage(context, date, now: now, runs: runs, waits: waits, calendar: calendar)
            let split = InsightsDay.split(page.pieces, sessions: data.events.filter { $0.session != nil }.map {
                .init(start: $0.start.timeIntervalSince(page.start), end: $0.end.timeIntervalSince(page.start))
            })
            let sessions = MenuInsightsBuilder.sessions(from: page.start, to: page.end, context: context).map { MenuInsightsBuilder.summary(for: $0, now: now) }
            return InsightsDay(page: page, sessions: sessions, inSessions: split.inSessions, between: split.between)
        }
    }

    private func ridgePage(_ context: ModelContext, _ date: Date?, now: Date, runs: [RunRecord], waits: [WaitRecord],
                           calendar: Calendar) -> (page: RidgePage, data: CoachData) {
            let (hour, today) = ridgeToday(context, now: now, calendar: calendar)
            let day = min(date.map { calendar.startOfDay(for: $0) } ?? today, today), isToday = day == today
            var span = RidgeClock.span(of: day, startHour: hour, calendar: calendar)
            if isToday { span = DateInterval(start: span.start, end: max(span.start, min(now, span.end))) }
            let data = CoachDataReader.read(context, interval: span)
            let input = RidgeReader.input(day: day, span: span, data: data, runs: runs, isOver: !isToday)
            var sums = RidgeDay.read(input)
            sums.sat = RidgeReader.sat(waits, in: span)
            return (RidgePage(day: sums, start: span.start, end: span.end, isToday: isToday, pieces: input.pieces,
                              runs: input.runs, names: RidgeReader.names(data.events)), data)
    }

    /// The last days, today with them, by the user's own days, and when every
    /// app and site was in front.
    func ridgeLately(now: Date, runs: [RunRecord], calendar: Calendar = .current) -> RidgeLately {
        read { context in
            let (hour, today) = ridgeToday(context, now: now, calendar: calendar)
            func span(_ day: Date) -> DateInterval {
                let span = RidgeClock.span(of: day, startHour: hour, calendar: calendar)
                return day == today ? DateInterval(start: span.start, end: max(span.start, min(now, span.end))) : span
            }
            let dates = (0..<RidgeLately.count).reversed().map { calendar.startOfDay(-$0, from: today) }
            let data = CoachDataReader.read(context, interval: DateInterval(start: span(dates.first ?? today).start, end: span(today).end))
            var days: [Date: RidgeDay] = [:], spans: [String: [Date: [RidgeTrace.Span]]] = [:]
            for day in dates {
                let input = RidgeReader.input(day: day, span: span(day), data: data, runs: runs, isOver: day != today)
                days[day] = .read(input)
                for piece in input.pieces { spans[piece.key, default: [:]][day, default: []].append(.init(start: piece.start, end: piece.end)) }
            }
            return RidgeLately(dates: dates, days: days, start: span(today).start, spans: spans)
        }
    }

    /// The week `now` is in, by the user's own days.
    func ridgeWeek(now: Date, runs: [RunRecord], waits: [WaitRecord], calendar: Calendar = .current) -> RidgeWeek {
        read { ridgeWeek($0, holding: now, now: now, runs: runs, waits: waits, calendar: calendar) }
    }

    /// Any week, with the time at work in the one before it: up to the same
    /// moment while this one is still going.
    func insightsWeek(_ date: Date, now: Date, runs: [RunRecord], waits: [WaitRecord], calendar: Calendar = .current) -> InsightsWeek {
        insightsSpan(.weekOfYear, date, now: now, runs: runs, waits: waits, calendar: calendar)
    }

    /// The same for a week or a month.
    func insightsSpan(_ unit: Calendar.Component, _ date: Date, now: Date, runs: [RunRecord], waits: [WaitRecord],
                      calendar: Calendar = .current) -> InsightsWeek {
        read { context in
            let week = ridgeWeek(context, holding: date, unit: unit, now: now, runs: runs, waits: waits, calendar: calendar)
            let (hour, today) = ridgeToday(context, now: now, calendar: calendar)
            func span(_ day: Date) -> DateInterval { RidgeClock.span(of: day, startHour: hour, calendar: calendar) }
            let first = week.dates.first ?? today
            let before = ridgeDays(context, days: Self.days(in: unit, holding: calendar.startOfDay(-1, from: first), calendar), now: now, runs: runs, span: span)
            // Day by day against the one before. A longer month's last days have nothing to be held against.
            let index = week.dates.firstIndex(of: today), into = now.timeIntervalSince(span(today).start)
            let worked = before.enumerated().reduce(0) { sum, day in
                guard let index else { return sum + day.element.worked }
                return day.offset < index ? sum + day.element.worked : day.offset == index ? sum + day.element.worked(until: into) : sum
            }
            let from = span(first).start, to = span(week.dates.last ?? today).end
            // One the app wasn't there for from its first day is nothing to compare with:
            // half a month would make the next one look twice as good.
            let compared = unit == .month ? before.prefix((index ?? before.count) + 1) : before[...]
            let wasThere = before.first.map { first in firstTracked(context, startHour: hour, calendar: calendar).map { $0 <= first.day } ?? false } ?? false
            return InsightsWeek(week: week, span: DateInterval(start: from, end: max(from, min(now, to))),
                                before: wasThere && compared.contains { $0.tracked >= 60 } ? worked : nil)
        }
    }

    /// The first of the user's days with anything on record.
    private func firstTracked(_ context: ModelContext, startHour: Int, calendar: Calendar) -> Date? {
        var first = FetchDescriptor<ActivityEvent>(sortBy: [SortDescriptor(\.startedAt)])
        first.fetchLimit = 1
        return (try? context.fetch(first))?.first.map { RidgeClock.day(of: $0.startedAt, startHour: startHour, calendar: calendar) }
    }

    /// The days of a week or a month, and of the one before it, that aren't
    /// kept yet. A month takes a second or two to read, with everything else
    /// the app asks for waiting: read these a few at a time first (`ridgeKeep`).
    func ridgeUnread(_ unit: Calendar.Component, _ date: Date, now: Date, calendar: Calendar = .current) -> [Date] {
        read { context in
            let (hour, today) = ridgeToday(context, now: now, calendar: calendar)
            let days = Self.days(in: unit, holding: min(today, RidgeClock.day(of: date, startHour: hour, calendar: calendar)), calendar)
            let before = days.first.map { Self.days(in: unit, holding: calendar.startOfDay(-1, from: $0), calendar) } ?? []
            return (before + days).filter {
                ridged[$0] == nil && now.timeIntervalSince(RidgeClock.span(of: $0, startHour: hour, calendar: calendar).end) >= 12 * 3600
            }
        }
    }

    func ridgeKeep(_ days: [Date], now: Date, runs: [RunRecord], calendar: Calendar = .current) {
        read { context in
            let (hour, _) = ridgeToday(context, now: now, calendar: calendar)
            _ = ridgeDays(context, days: days, now: now, runs: runs) { RidgeClock.span(of: $0, startHour: hour, calendar: calendar) }
        }
    }

    /// How many days are read at once without anything else noticing.
    static let ridgeStep = 14

    private static func days(in unit: Calendar.Component, holding day: Date, _ calendar: Calendar) -> [Date] {
        guard let interval = calendar.dateInterval(of: unit, for: day) else { return [day] }
        var days: [Date] = [], next = calendar.startOfDay(for: interval.start)
        while next < interval.end {
            days.append(next)
            next = calendar.startOfDay(1, from: next)
        }
        return days
    }

    /// Time at work on the two weeks of days that end `back` days before
    /// yesterday, for the streak. So few at a time that the menu's other
    /// numbers, which wait behind it, hardly notice.
    func ridgeWorked(back: Int, now: Date, runs: [RunRecord], calendar: Calendar = .current) -> (today: Date, days: [Date: TimeInterval]) {
        read { context in
            let (hour, today) = ridgeToday(context, now: now, calendar: calendar)
            let days = (1...Self.ridgeStep).reversed().map { calendar.startOfDay(-(back + $0), from: today) }
            let read = ridgeDays(context, days: days, now: now, runs: runs) { RidgeClock.span(of: $0, startHour: hour, calendar: calendar) }
            return (today, Dictionary(read.map { ($0.day, $0.worked) }, uniquingKeysWith: { a, _ in a }))
        }
    }

    /// The long drifts of those same two weeks, by day.
    func ridgeDrifts(back: Int, now: Date, runs: [RunRecord], calendar: Calendar = .current) -> [Date: [PushDrift]] {
        read { context in
            let (hour, today) = ridgeToday(context, now: now, calendar: calendar)
            let days = (1...Self.ridgeStep).reversed().map { calendar.startOfDay(-(back + $0), from: today) }
            let read = ridgeDays(context, days: days, now: now, runs: runs) { RidgeClock.span(of: $0, startHour: hour, calendar: calendar) }
            return Dictionary(read.map { ($0.day, $0.drifts) }, uniquingKeysWith: { a, _ in a })
        }
    }

    private func ridgeWeek(_ context: ModelContext, holding date: Date, unit: Calendar.Component = .weekOfYear, now: Date, runs: [RunRecord],
                           waits: [WaitRecord], calendar: Calendar) -> RidgeWeek {
        let (hour, today) = ridgeToday(context, now: now, calendar: calendar)
        func span(_ day: Date) -> DateInterval { RidgeClock.span(of: day, startHour: hour, calendar: calendar) }
        // At 1:00 on a Monday it's still the week that ends on Sunday.
        let dates = Self.days(in: unit, holding: min(today, RidgeClock.day(of: date, startHour: hour, calendar: calendar)), calendar)
        var days: [Date: RidgeDay] = [:]
        for day in ridgeDays(context, days: dates.filter { $0 < today }, now: now, runs: runs, span: span) { days[day.day] = day }
        var names = ridgeNames
        if dates.contains(today) {
            let sofar = DateInterval(start: span(today).start, end: max(span(today).start, min(now, span(today).end)))
            let data = CoachDataReader.read(context, interval: sofar)
            days[today] = .read(RidgeReader.input(day: today, span: sofar, data: data, runs: runs, isOver: false))
            names.merge(RidgeReader.names(data.events)) { _, new in new }
        }
        for day in days.keys { days[day]?.sat = RidgeReader.sat(waits, in: span(day)) }
        return RidgeWeek(dates: dates, days: days, today: today, names: names)
    }

    /// Calendar days read at a time, and at most: 4 weeks hold 28 working
    /// days for some and 20 for most.
    private static let ridgeLookback = 56
    /// How long what the past days say is kept.
    private static let ridgeKept: TimeInterval = 15 * 60

    /// Finished `days` in order, reading only the ones not kept yet. One is
    /// kept half a day after it ended: a session or a tool's run still going
    /// at its end is only known once it's over.
    private func ridgeDays(_ context: ModelContext, days: [Date], now: Date, runs: [RunRecord],
                           span: (Date) -> DateInterval) -> [RidgeDay] {
        var fresh: [Date: RidgeDay] = [:]
        let missing = days.filter { ridged[$0] == nil }
        if let first = missing.first, let last = missing.last {
            let data = CoachDataReader.read(context, interval: DateInterval(start: span(first).start, end: span(last).end))
            ridgeNames.merge(RidgeReader.names(data.events)) { _, new in new }
            for day in missing {
                fresh[day] = .read(RidgeReader.input(day: day, span: span(day), data: data, runs: runs))
                if now.timeIntervalSince(span(day).end) >= 12 * 3600 { ridged[day] = fresh[day] }
            }
            if ridged.count > keptDays {
                for day in ridged.keys.sorted().prefix(ridged.count - keptDays) where !days.contains(day) { ridged[day] = nil }
            }
        }
        return days.compactMap { fresh[$0] ?? ridged[$0] }
    }

    /// From the kept summaries: work and distractions in each clock hour.
    private func ridgeStartHour(_ context: ModelContext, now: Date, calendar: Calendar) -> Int {
        let today = calendar.startOfDay(for: now)
        let days = days(context, now: now, calendar: calendar).days(from: calendar.startOfDay(-Self.ridgeLookback, from: today), to: today)
        let active = pastSummaries(context, days: days, calendar: calendar).filter { $0.breakdown.total >= RidgeRules.workingDayTracked }
        var byHour = [TimeInterval](repeating: 0, count: 24)
        for day in active {
            for hour in 0..<24 {
                byHour[hour] += day.focusByHour[hour]
                byHour[hour] += day.driftByHour[hour]
            }
        }
        return RidgeClock.startHour(byHour, days: active.count, keeping: ridgeHour)
    }

    private func sessionCount(_ context: ModelContext, from: Date, to: Date) -> Int {
        Persistence.fetchCount(context, FetchDescriptor<Session>(
            predicate: #Predicate { $0.startedAt >= from && $0.startedAt < to }
        ))
    }

    /// Finished sessions started in `[from, to)`, with their focus and
    /// drift, from one read of the events inside sessions (as Reports does).
    private func askSessions(_ context: ModelContext, from: Date, to: Date) -> [AskSession] {
        let finished = Persistence.fetch(context, FetchDescriptor<Session>(
            predicate: #Predicate { $0.startedAt >= from && $0.startedAt < to && $0.endedAt != nil },
            sortBy: [SortDescriptor(\.startedAt)]
        ))
        var tallies: [PersistentIdentifier: ClassificationTally] = [:]
        for event in ReportsModelBuilder.sessionEvents(around: finished, from: from, to: to, context: context) {
            guard let id = event.session?.persistentModelID else { continue }
            tallies[id, default: ClassificationTally()].add(event.duration, event.classification ?? .neutral)
        }
        return finished.compactMap { session in
            guard let end = session.endedAt else { return nil }
            let running = max(0, end.timeIntervalSince(session.startedAt) - session.pausedSeconds)
            let tally = tallies[session.persistentModelID] ?? ClassificationTally()
            return AskSession(start: session.startedAt, minutes: Int(running / 60), focus: tally.focus, drift: tally.distraction)
        }
    }
}


/// What the menu shows from the store, kept on `AppState` and refreshed in
/// the background, so the menu only ever reads it.
struct MenuStats: Equatable {
    var today = BreakdownSnapshot(focus: 0, neutral: 0, distraction: 0)
    var spans: [DaySpan] = []
    /// Longest unbroken focus run in today's sessions.
    var bestZone: TimeInterval = 0
    var streak = 0

    struct Update: Equatable {
        let today: BreakdownSnapshot
        let spans: [DaySpan]
        let bestZone: TimeInterval
        let streak: Int?
    }
}

extension Notification.Name {
    /// Past events were reclassified or erased, so per-day totals kept
    /// anywhere are out of date.
    static let activityTotalsChanged = Notification.Name("FocusGuard.activityTotalsChanged")
}
