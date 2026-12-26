import SwiftUI

/// The window's first page: the day as mountains, what it says about the
/// user, and the next session. The week is the same picture seven times.
struct DayWindow: View {
    @Bindable var appState: AppState
    let model: DayWindowModel
    /// Opens one of the other places.
    let open: (MainTab) -> Void

    @State private var tickedAt = Date.now
    private var now: Date { max(tickedAt, OnScreen.shared.windowShownAt) }
    /// Where the pointer is, and where the sun was dragged to: seconds from the day's start.
    @State private var pointer: TimeInterval?
    @State private var sun: TimeInterval?
    @State private var dragStart: TimeInterval?
    @State private var lit: String?
    @State private var picked: String?
    @State private var chosen: RidgeFinding.Kind?
    @State private var showsWhy = false
    @State private var risen = 1.0
    /// How far the headline reaches: the sun keeps out of its way.
    @State private var headlineEnd: CGFloat = 0
    var analyzer: FocusAnalyzer = .shared
    @Environment(\.openWindowSheet) private var openSheet
    @Environment(\.isOnScreen) private var isOnScreen
    @Environment(\.colorScheme) private var scheme
    @ReduceMotion private var reduceMotion

    private var report: RidgeReport? { appState.day }
    private var known: RidgeKnown { report?.known ?? RidgeKnown() }
    private var session: Session? { appState.sessionManager.currentSession }
    private var page: RidgePage? { model.page.map { page in sun.map { page.cut(at: $0) } ?? page } }
    private var isToday: Bool { page?.isToday ?? true }
    /// One day, rather than a week or a month.
    private var isDay: Bool { model.range == .day }
    private var clock: (TimeInterval) -> String {
        let start = model.page?.start ?? report?.start ?? now
        return { menuClock(start.addingTimeInterval($0)) }
    }

    var body: some View {
        GeometryReader { room in
            VStack(spacing: 0) {
                scene
                    .frame(height: min(470, max(310, room.size.height * 0.5)))
                WindowScrollless {
                    details
                        .padding(.horizontal, 32)
                        .padding(.top, 18)
                        .padding(.bottom, 12)
                }
                DayWindowFooter(appState: appState, now: now, known: known)
            }
        }
        .background(Theme.windowBackground)
        .overlay(alignment: .bottom) { toast }
        .task(id: isOnScreen) { if isOnScreen { await model.load(appState) } }
        .onAppear {
            // `-FocusGuardUITestView week|month`: a test copy opens on it.
            guard UITestMode.isOn, let asked = UserDefaults.standard.string(forKey: "FocusGuardUITestView") else { return }
            if asked == "week" { model.show(.week, appState) } else if asked == "month" { model.show(.month, appState) }
        }
        .onAppear(perform: rise)
        .task { await appState.permissions.refresh() }
        .onChange(of: session?.id, initial: true) {
            sun = nil
            // The countdown and the climb are the day's.
            if session != nil, model.date != nil || !isDay { model.go(to: nil, appState) }
            Task { await model.load(appState) }
        }
        .onChange(of: model.date) { sun = nil }
        .onReceive(NotificationCenter.default.publisher(for: .activityTotalsChanged)) { _ in Task { await model.load(appState) } }
        .repeating(every: .seconds(1), while: isOnScreen, id: 0) {
            tickedAt = .now
            appState.refreshMenuStats()
            if appState.music.selected != nil { appState.music.player.refresh() }
        }
        .repeating(every: .seconds(15), while: isOnScreen, id: 1) { await model.load(appState) }
    }

    // MARK: - The picture

    private var sky: RidgeSky {
        guard isDay, isToday else { return scheme == .dark ? .night : .day }
        let at = sun.map { (model.page?.start ?? now).addingTimeInterval($0) } ?? now
        return RidgeSky.at(hour: Calendar.current.component(.hour, from: at), dark: scheme == .dark)
    }

    private var shown: ClosedRange<TimeInterval> {
        let base = report?.shown() ?? 4 * 3600...14 * 3600
        return model.page?.shown(base) ?? base
    }

    private var worked: TimeInterval { isDay ? page?.day.worked ?? 0 : model.week?.worked ?? 0 }
    private var goal: TimeInterval { FocusGoal.seconds(on: page?.day.day ?? now) }

    private var scene: some View {
        GeometryReader { room in
            let size = room.size, horizon = 0.76
            ZStack(alignment: .topLeading) {
                if !isDay, let week = model.week {
                    Group {
                        if week.dates.count > 7 {
                            DayMonthPicture(month: week, sky: sky, risen: risen, horizon: horizon) { model.go(to: $0, appState) }
                        } else {
                            DayWeekPicture(week: week, usual: report?.usual ?? [], window: week.shown(shown), sky: sky, risen: risen, horizon: horizon) { model.go(to: $0, appState) }
                        }
                    }
                    // Still the one before the one that was asked for.
                    .opacity(model.isWaiting ? 0.5 : 1)
                    .allowsHitTesting(!model.isWaiting)
                } else if isDay {
                    RidgePicture(day: page?.day ?? RidgeDay(day: now), usual: report?.usual ?? [], window: shown, risen: risen,
                                 goalReached: worked >= goal, sky: sky, lights: lights, projects: projects, horizon: horizon, peak: 0.56, softness: 2)
                    marks(size, horizon: size.height * horizon)
                    look(size)
                    sessions(size)
                    if isToday, session == nil, known.knowsUsual { orb(size) }
                    unbroken(size, horizon: size.height * horizon)
                }
                headline
            }
            .coordinateSpace(.named("scene"))
            .foregroundStyle(sky.ink)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(LinearGradient(colors: [sky.top, sky.bottom], startPoint: .top, endPoint: .bottom))
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: model.range)
    }

    private var projects: [String] { RidgeShare.tools(page.map { [$0.day] } ?? []).map(\.key) }

    /// The app under the pointer in the list, or what the finding is about.
    private var lights: [RidgeTrace.Span] {
        guard sun == nil, session == nil, let page else { return [] }
        if let lit { return page.spans(of: lit) }
        guard showsWhy || current?.kind == .question, let said else { return [] }
        return said.marks
    }

    private func x(_ seconds: TimeInterval, _ width: CGFloat) -> CGFloat {
        CGFloat((seconds - shown.lowerBound) / max(1, shown.upperBound - shown.lowerBound)) * width
    }

    /// Hours along the bottom, and names for what the picture shows.
    @ViewBuilder private func marks(_ size: CGSize, horizon: CGFloat) -> some View {
        let first = (shown.lowerBound / 7200).rounded(.up) * 7200
        ForEach(Array(stride(from: first, to: shown.upperBound - 900, by: 7200)), id: \.self) { hour in
            label(clock(hour)).position(x: max(26, x(hour, size.width)), y: size.height - 14)
        }
        if let page, !page.day.trace.tools.isEmpty { label(String(localized: "your tools", comment: "Label in the picture: the water shows what the user's tools did")).position(x: 52, y: horizon + 14) }
        // Not over a mountain: it couldn't be read there.
        if let report, !report.usual.isEmpty, sun == nil, isClear(from: size.width - 130, size) {
            label(String(localized: "your usual day", comment: "Label in the picture: the pale hills behind")).opacity(0.75)
                .position(x: size.width - 66, y: horizon - 12)
        }
    }

    /// Over the longest stretch, and over the sun where they meet.
    @ViewBuilder private func unbroken(_ size: CGSize, horizon: CGFloat) -> some View {
        if let longest = page?.day.longest, longest.held >= RidgeRules.deep, sun == nil {
            label(String(localized: "\(DayPanelWords.duration(longest.held)) unbroken", comment: "A duration: 28m unbroken, focus without a break"))
                .position(x: min(size.width - 60, max(60, x(longest.end, size.width))), y: horizon - horizon * 0.56 * top(longest) - 14)
                .allowsHitTesting(false)
        }
    }

    /// The day's sessions where they were, between the water and the hours.
    @ViewBuilder private func sessions(_ size: CGSize) -> some View {
        if sun == nil, let day = model.day {
            let bars = day.sessions.compactMap { summary -> (summary: SessionSummary, span: ClosedRange<CGFloat>)? in
                let from = max(shown.lowerBound, summary.start.timeIntervalSince(day.page.start))
                let to = min(shown.upperBound, (summary.end ?? now).timeIntervalSince(day.page.start))
                return to > from ? (summary, x(from, size.width)...x(to, size.width)) : nil
            }
            ForEach(Array(zip(bars, DaySessionBar.places(bars.map(\.span)))), id: \.0.summary.id) { bar, place in
                DaySessionBar(summary: bar.summary, width: place.upperBound - place.lowerBound, sky: sky, onRename: { model.rename(bar.summary, to: $0, appState) },
                              onDelete: { model.delete(bar.summary, appState) })
                    .position(x: (place.lowerBound + place.upperBound) / 2, y: size.height - 36)
            }
            if let first = bars.map(\.span.lowerBound).min(), first > 130 {
                label(String(localized: "your sessions", comment: "Label in the picture: the bars are the day's sessions")).position(x: 62, y: size.height - 36)
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 12, weight: .semibold).monospacedDigit()).fixedSize().accessibilityHidden(true)
    }

    /// Whether nothing rises right of `from`.
    private func isClear(from: CGFloat, _ size: CGSize) -> Bool {
        let heights = page?.day.trace.heights ?? [], span = shown.upperBound - shown.lowerBound
        let first = Int((shown.lowerBound + Double(from / max(1, size.width)) * span) / 60)
        return !heights.dropFirst(max(0, first)).contains { $0 > 0.08 }
    }

    /// How high the picture is around the end of a stretch, 0 to 1.
    private func top(_ stretch: RidgeStretch) -> CGFloat {
        let heights = page?.day.trace.heights ?? [], from = Int(stretch.start / 60), to = min(heights.count, Int(stretch.end / 60) + 2)
        guard from < to else { return 0 }
        return CGFloat(heights[from..<to].max() ?? 0)
    }

    /// Where the big number and its lines end.
    static let underHeadline: CGFloat = 126

    private func look(_ size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear.contentShape(Rectangle())
                .onContinuousHover { phase in
                    guard case .active(let point) = phase, point.y > max(size.height * 0.34, Self.underHeadline) else { return pointer = nil }
                    pointer = shown.lowerBound + Double(point.x / max(1, size.width)) * (shown.upperBound - shown.lowerBound)
                }
            if sun == nil, let pointer, let look = page?.look(at: pointer) {
                let left = x(pointer, size.width)
                Rectangle().fill(sky.ink.opacity(0.5)).frame(width: 1.5, height: size.height * 0.86 - Self.underHeadline - 26).offset(x: left, y: Self.underHeadline + 26)
                DayTag(text: DayWindowWords.look(look, at: clock(pointer), name: model.name), sky: sky)
                    .alignmentGuide(.leading) { left > size.width * 0.7 ? $0.width - left : -left }
                    .offset(y: Self.underHeadline)
            }
        }
        .allowsHitTesting(sun == nil)
    }

    /// The sun stands over now. Dragged back, the day unwinds with it.
    private func orb(_ size: CGSize) -> some View {
        let end = (model.page?.end ?? now).timeIntervalSince(model.page?.start ?? now), at = sun ?? end
        let across = min(1, max(0, (at - shown.lowerBound) / max(1, shown.upperBound - shown.lowerBound)))
        let left = min(size.width - 48, max(48, x(at, size.width)))
        let arc = size.height * (0.2 + 0.32 * pow(2 * across - 1, 2) * (sky == .night ? 0.4 : 1))
        let height = left - 34 < headlineEnd ? max(arc, 158) : arc
        return HStack(spacing: 8) {
            Circle().fill(sky == .night ? Color(red: 0.96, green: 0.92, blue: 0.82) : sky == .gold ? .white : RidgeSky.sun)
                .frame(width: 54, height: 54)
                .overlay {
                    SidewaysDrag(onDrag: { moved in
                        let from = dragStart ?? at, span = shown.upperBound - shown.lowerBound
                        dragStart = from
                        sun = min(end, max(shown.lowerBound, from + Double(moved / max(1, size.width)) * span))
                    }, onEnd: {
                        dragStart = nil
                        withAnimation(reduceMotion ? nil : .spring(duration: 0.5)) { sun = nil }
                    })
                    .clipShape(Circle())
                }
                .help("Drag it back to see how the day went")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Look back through the day")
                .accessibilityValue(clock(at))
                .accessibilityAdjustableAction { direction in
                    let next = at + (direction == .increment ? 1800 : -1800)
                    sun = next >= end ? nil : max(shown.lowerBound, next)
                }
            if sun != nil { label(clock(at)) }
        }
        .position(x: left + (sun == nil ? 0 : 26), y: height)
    }

    // MARK: - Over it

    private var headline: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                Color.clear.frame(width: 74, height: 1)
                if session != nil, isToday {
                    Text(title).font(.system(size: 14, weight: .semibold))
                } else {
                    step("chevron.left", before, -1).disabled(!canGoBack)
                    Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    step("chevron.right", after, 1).disabled(!model.canGoOn)
                    if model.canGoOn {
                        Button(latest) { if isDay { model.go(to: nil, appState) } else { model.show(model.range, appState) } }
                            .buttonStyle(.plain).font(.system(size: 13, weight: .semibold)).underline().lineLimit(1).fixedSize()
                    }
                }
                Spacer(minLength: 0)
                views
                DayMore(open: open, export: model.shown().map { shown in { export($0, shown) } }, shareWeek: shareWeek)
            }
            .frame(height: 44)
            HStack(alignment: .center, spacing: 22) {
                Text(big)
                    .font(.system(size: 64, weight: .heavy).monospacedDigit())
                    .kerning(-1.5)
                    .contentTransition(.numericText())
                    .lineLimit(1)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(under, id: \.self) { Text($0) }
                }
                .font(.system(size: 15, weight: .medium))
            }
            .padding(.leading, 14)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("scene")).maxX } action: { headlineEnd = $0 }
            .opacity(model.page == nil || (!isDay && model.span == nil) ? 0 : model.isWaiting ? 0.5 : 1)
            .accessibilityElement(children: .combine)
        }
        .padding(.horizontal, 18)
        .padding(.top, 4)
    }

    private var views: some View {
        HStack(spacing: 2) {
            choice(String(localized: "Day", comment: "One day, beside Week"), .day)
            choice(String(localized: "Week"), .week)
            choice(String(localized: "Month"), .month)
        }
        .padding(3)
        .background(Capsule().fill(.white.opacity(sky == .night ? 0.12 : 0.38)))
        .opacity(session == nil ? 1 : 0)
        .allowsHitTesting(session == nil)
    }

    private func choice(_ title: String, _ range: DayWindowModel.Range) -> some View {
        let on = model.range == range
        return Button {
            sun = nil
            model.show(range, appState)
            if !on, range != .day { rise() }
        } label: {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(on ? sky.bottom : sky.ink)
                .padding(.horizontal, 16).frame(height: 28)
                .background(Capsule().fill(on ? sky.ink : .clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func step(_ symbol: String, _ label: String, _ days: Int) -> some View {
        Button {
            model.step(days, appState)
            chosen = nil
            showsWhy = false
        } label: {
            Image(systemName: symbol).font(.system(size: 13, weight: .bold)).frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var canGoBack: Bool { model.canGoBack(historyStart: Entitlements.shared.historyStart()) }

    private var before: String {
        switch model.range {
        case .day:   return String(localized: "Day before")
        case .week:  return String(localized: "Previous week")
        case .month: return String(localized: "Previous month")
        }
    }
    private var after: String {
        switch model.range {
        case .day:   return String(localized: "Day after")
        case .week:  return String(localized: "Next week")
        case .month: return String(localized: "Next month")
        }
    }
    private var latest: String {
        switch model.range {
        case .day:   return String(localized: "Today")
        case .week:  return String(localized: "This week")
        case .month: return String(localized: "This month")
        }
    }

    private var title: String {
        if !isDay { return DayWindowWords.title(model.range, back: model.back, today: report?.today.day ?? now) }
        if let sun { return clock(sun) }
        if session != nil, isToday { return session?.pausedAt == nil ? String(localized: "Focusing") : String(localized: "Paused") }
        return DayWindowWords.title(page?.day.day ?? now, isToday: isToday)
    }

    private var big: String {
        if let session, isDay, isToday {
            let ran = appState.sessionManager.runningSeconds(for: session, now: now)
            return SessionClock.format(session.plannedDurationMinutes.map { Double($0 * 60) - ran } ?? ran)
        }
        return DayPanelWords.duration(worked)
    }

    private var under: [String] {
        let elapsed = now.timeIntervalSince(report?.start ?? now)
        if !isDay {
            guard let span = model.span else { return [] }
            let (first, second) = DayWindowWords.week(span.week, known: known, now: elapsed) { FocusGoal.seconds(on: $0) }
            let rate = DayWindowWords.rate(worked: span.week.worked, away: span.lost)
            // Only its last days are there: it says so, rather than comparing them.
            if let start = Entitlements.shared.historyStart(), let from = span.week.dates.first, from < start {
                return [second.isEmpty ? first : second, rate,
                        String(localized: "Free keeps \(Plan.freeHistoryDays) days, from \(start.formatted(.dateTime.day().month(.wide))). Earlier days are part of Pro.")].filter { !$0.isEmpty }
            }
            // A month is held against the one before it, a week against usual days.
            // With nothing to hold it against there's one line, and it's the first.
            if second.isEmpty { return [model.range == .month ? DayWindowWords.month(span) : "", first, rate].filter { !$0.isEmpty } }
            return [model.range == .month ? DayWindowWords.month(span) : first, second, rate].filter { !$0.isEmpty }
        }
        let toGoal = DayWindowWords.goal(worked: worked, goal: goal, isToday: isToday)
        if session != nil, isToday { return [String(localized: "\(DayPanelWords.duration(worked)) today.", comment: "A duration: focused today"), toGoal] }
        let usual = isToday ? known.usual(by: sun ?? elapsed) : known.usualDay
        return [toGoal, DayWindowWords.versus(worked: worked, usual: usual, isToday: isToday, knownDays: known.days.count),
                DayWindowWords.rate(worked: worked, away: page?.day.away ?? 0)].filter { !$0.isEmpty }
    }

    private func export(_ format: DataExporter.Format, _ shown: DateInterval) {
        DataExporter.export(format, container: appState.container, from: shown.start, to: shown.end)
    }

    /// The week that's shown, or this one.
    private func shareWeek() {
        let week = model.range == .week ? model.week?.dates.first : nil
        NotificationCenter.default.post(name: .openShareComposer, object: week ?? Calendar.current.dateInterval(of: .weekOfYear, for: report?.today.day ?? now)?.start)
    }

    private func rise() {
        guard !reduceMotion else { return risen = 1 }
        risen = 0
        withAnimation(.spring(response: 0.8, dampingFraction: 0.8)) { risen = 1 }
    }

    // MARK: - Under it

    private var days: [RidgeDay] { isDay ? page.map { [$0.day] } ?? [] : model.week?.read ?? [] }
    private var isRead: Bool { isDay ? model.page != nil : model.span != nil }
    private var sharesTitle: String {
        switch model.range {
        case .day:   return String(localized: "Where it went")
        case .week:  return String(localized: "Where the week went")
        case .month: return String(localized: "Where the month went")
        }
    }

    private var details: some View {
        HStack(alignment: .top, spacing: 48) {
            VStack(alignment: .leading, spacing: 0) {
                if !appState.permissions.allGranted { DayPermission() }
                if isRead { DayShares(title: sharesTitle, days: days, name: model.name, picked: $picked, lit: $lit, waited: waited, canCopy: !isDay) { key, kind in
                    picked = nil
                    model.sort(key, as: kind, appState)
                } }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 16) {
                if let session, isToday, isDay {
                    DayLive(appState: appState, session: session, report: report, now: now)
                } else if report == nil {
                    // Not read yet: nothing rather than "0 of 7 days".
                    Color.clear.frame(height: 1)
                } else if model.range == .month {
                    if let weeks = model.weeks { DayWeeks(weeks: weeks) { model.go(toWeek: $0, appState) } }
                } else if !isDay || !known.knowsUsual {
                    DayKnows(isNew: !known.knowsUsual, rows: DayWindowWords.known(known, name: model.name, clock: clock))
                } else {
                    finding
                }
                // Whatever is known yet: what's on can always be stopped.
                if isDay, isToday, session == nil, report != nil, FeatureFlags.analyzer, !DayTest.isEmpty(analyzer.state) {
                    DayTest(analyzer: analyzer, now: now, showResult: { openSheet(.fairTestResult) }, say: model.say)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    /// How long the tools' answers waited in what's shown, by project.
    private var waited: [RidgeShare] {
        let span = isDay ? page.map { DateInterval(start: $0.start, end: max($0.start, $0.end)) } : model.span?.span
        return span.map { RidgeReader.satByProject(WaitLog.shared.records, in: $0) } ?? []
    }

    /// Tests what goes with a finding, when nothing else is being tested.
    private func test(_ kind: RidgeFinding.Kind) -> (() -> Void)? {
        guard FeatureFlags.analyzer, isToday, analyzer.state.experiment == nil, analyzer.state.finished == nil, !analyzer.coachIsRunning,
              // What held for the last four weeks, as the findings themselves.
              let from = Calendar.current.date(byAdding: .day, value: -28, to: now),
              let fix = DayFixes.fix(for: kind, known: known, waits: WaitLog.shared.records(from: from, to: now), limited: Set(appState.limits.statuses.map(\.target)),
                                     state: analyzer.state, mayHold: { appState.mayHold(tool: $0, site: $1) }, name: model.name, isSite: model.isSite) else { return nil }
        // Free has its trial for this; after that the sheet says what Pro is.
        return { openSheet(analyzer.isUnlocked() || Entitlements.shared.canStartTrial ? .fairTest(fix) : .upgrade(.analyzer)) }
    }

    private var findings: [RidgeFinding] { model.findings(known) }
    /// The one picked, or the first there are words for.
    private var current: RidgeFinding? { findings.first { $0.kind == chosen && say($0) != nil } ?? findings.first { say($0) != nil } }
    private var said: DayWindowWords.Said? { current.flatMap(say) }
    private func say(_ finding: RidgeFinding) -> DayWindowWords.Said? {
        guard let page = model.page else { return nil }
        return DayWindowWords.say(finding.kind, page: page, known: known, name: model.name, clock: clock)
    }

    @ViewBuilder private var finding: some View {
        if let current, let said {
            DayFinding(finding: current, said: said, others: findings.filter { $0.kind != current.kind }, showsWhy: $showsWhy,
                       pick: { kind in
                           chosen = kind
                           showsWhy = false
                       }, test: test(current.kind), answer: { kind in
                           guard let key = known.question?.key else { return }
                           if let kind { model.sort(key, as: kind, answering: true, appState) } else { model.leaveAlone(key, appState) }
                       })
                .onAppear { model.noteSaid(current.kind) }
                .onChange(of: current.kind) { model.noteSaid(current.kind) }
        }
    }

    @ViewBuilder private var toast: some View {
        if let toast = model.toast {
            WindowToast(text: toast.text, undo: model.canUndo ? { model.takeBack(appState) } : nil)
                .padding(.bottom, 92)
        }
    }
}

/// Scrolls only when it has to: a window at its smallest still shows it all.
struct WindowScrollless<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView(.vertical) { content().frame(maxWidth: .infinity, alignment: .topLeading) }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: .infinity)
    }
}
