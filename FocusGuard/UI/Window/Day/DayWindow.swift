import SwiftUI

/// The window's first page: the day as mountains, what it says about the
/// user, and the next session. The week is the same picture seven times.
struct DayWindow: View {
    @Bindable var appState: AppState
    let model: DayWindowModel
    /// Opens one of the detailed pages.
    let open: (DayWindowPage) -> Void

    @State private var showsWeek = UITestMode.isOn && UserDefaults.standard.string(forKey: "FocusGuardUITestView") == "week"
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
    @Environment(\.isOnScreen) private var isOnScreen
    @Environment(\.colorScheme) private var scheme
    @ReduceMotion private var reduceMotion

    private var report: RidgeReport? { appState.day }
    private var known: RidgeKnown { report?.known ?? RidgeKnown() }
    private var session: Session? { appState.sessionManager.currentSession }
    private var page: RidgePage? { model.page.map { page in sun.map { page.cut(at: $0) } ?? page } }
    private var isToday: Bool { page?.isToday ?? true }
    private var clock: (TimeInterval) -> String {
        let start = model.page?.start ?? report?.start ?? now
        return { menuClock(start.addingTimeInterval($0)) }
    }

    var body: some View {
        GeometryReader { room in
            VStack(spacing: 0) {
                scene
                    .frame(height: min(470, max(310, room.size.height * 0.53)))
                WindowScrollless {
                    details
                        .padding(.horizontal, 32)
                        .padding(.top, 18)
                        .padding(.bottom, 12)
                }
                DayWindowFooter(appState: appState, now: now, known: known)
            }
        }
        .background(scheme == .dark ? Color(red: 0x0F / 255, green: 0x1A / 255, blue: 0x2C / 255) : .white)
        .overlay(alignment: .bottom) { toast }
        .task(id: isOnScreen) { if isOnScreen { await model.load(appState, week: showsWeek) } }
        .onAppear(perform: rise)
        .task { await appState.permissions.refresh() }
        .onChange(of: session?.id, initial: true) {
            sun = nil
            // The countdown and the climb are the day's.
            if session != nil {
                showsWeek = false
                if model.date != nil { model.go(to: nil, appState) }
            }
            Task { await model.load(appState) }
        }
        .onChange(of: model.date) { sun = nil }
        .onReceive(NotificationCenter.default.publisher(for: .activityTotalsChanged)) { _ in Task { await model.load(appState, week: true) } }
        .repeating(every: .seconds(1), while: isOnScreen, id: 0) {
            tickedAt = .now
            appState.refreshMenuStats()
            if appState.music.selected != nil { appState.music.player.refresh() }
        }
        .repeating(every: .seconds(15), while: isOnScreen, id: 1) { await model.load(appState, week: showsWeek) }
    }

    // MARK: - The picture

    private var sky: RidgeSky {
        guard !showsWeek, isToday else { return scheme == .dark ? .night : .day }
        let at = sun.map { (model.page?.start ?? now).addingTimeInterval($0) } ?? now
        return RidgeSky.at(hour: Calendar.current.component(.hour, from: at), dark: scheme == .dark)
    }

    private var shown: ClosedRange<TimeInterval> {
        let base = report?.shown() ?? 4 * 3600...14 * 3600
        guard let whole = model.page else { return base }
        let last = whole.pieces.last?.end ?? 0, first = whole.day.stretches.first?.start ?? base.lowerBound
        return min(base.lowerBound, max(0, first - 1800))...max(base.upperBound, last + 1800)
    }

    private var worked: TimeInterval { showsWeek ? model.week?.worked ?? 0 : page?.day.worked ?? 0 }
    private var goal: TimeInterval { FocusGoal.seconds(on: page?.day.day ?? now) }

    private var scene: some View {
        GeometryReader { room in
            let size = room.size, horizon = 0.76
            ZStack(alignment: .topLeading) {
                if showsWeek, let week = model.week {
                    DayWeekPicture(week: week, usual: report?.usual ?? [], window: shown, sky: sky, risen: risen, horizon: horizon) { day in
                        showsWeek = false
                        model.go(to: day, appState)
                    }
                } else {
                    RidgePicture(day: page?.day ?? RidgeDay(day: now), usual: report?.usual ?? [], window: shown, risen: risen,
                                 goalReached: worked >= goal, sky: sky, lights: lights, projects: projects, horizon: horizon, peak: 0.56, softness: 2)
                    marks(size, horizon: size.height * horizon)
                    look(size)
                    if isToday, session == nil, known.knowsUsual { orb(size) }
                }
                headline
            }
            .foregroundStyle(sky.ink)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: showsWeek)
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
        if let report, !report.usual.isEmpty, sun == nil {
            label(String(localized: "your usual day", comment: "Label in the picture: the pale hills behind")).opacity(0.75)
                .position(x: size.width - 66, y: horizon - 12)
        }
        if let longest = page?.day.longest, longest.held >= RidgeRules.deep, sun == nil {
            label(String(localized: "\(DayPanelWords.duration(longest.held)) unbroken", comment: "A duration: 28m unbroken, focus without a break"))
                .position(x: min(size.width - 60, max(60, x(longest.end, size.width))), y: horizon - horizon * 0.56 * top(longest) - 14)
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 12, weight: .semibold).monospacedDigit()).fixedSize().accessibilityHidden(true)
    }

    /// How high the picture is around the end of a stretch, 0 to 1.
    private func top(_ stretch: RidgeStretch) -> CGFloat {
        let heights = page?.day.trace.heights ?? [], from = Int(stretch.start / 60), to = min(heights.count, Int(stretch.end / 60) + 2)
        guard from < to else { return 0 }
        return CGFloat(heights[from..<to].max() ?? 0)
    }

    private func look(_ size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear.contentShape(Rectangle())
                .onContinuousHover { phase in
                    guard case .active(let point) = phase, point.y > size.height * 0.34 else { return pointer = nil }
                    pointer = shown.lowerBound + Double(point.x / max(1, size.width)) * (shown.upperBound - shown.lowerBound)
                }
            if sun == nil, let pointer, let look = page?.look(at: pointer) {
                let left = x(pointer, size.width)
                Rectangle().fill(sky.ink.opacity(0.5)).frame(width: 1.5, height: size.height * 0.5).offset(x: left, y: size.height * 0.36)
                Text(DayWindowWords.look(look, at: clock(pointer), name: model.name))
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(sky.bottom)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(sky.ink))
                    .fixedSize()
                    .alignmentGuide(.leading) { left > size.width * 0.7 ? $0.width - left : -left }
                    .offset(y: size.height * 0.29)
            }
        }
        .allowsHitTesting(sun == nil)
    }

    /// The sun stands over now. Dragged back, the day unwinds with it.
    private func orb(_ size: CGSize) -> some View {
        let end = (model.page?.end ?? now).timeIntervalSince(model.page?.start ?? now), at = sun ?? end
        let across = min(1, max(0, (at - shown.lowerBound) / max(1, shown.upperBound - shown.lowerBound)))
        let height = size.height * (0.2 + 0.32 * pow(2 * across - 1, 2) * (sky == .night ? 0.4 : 1))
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
        .position(x: min(size.width - 48, max(48, x(at, size.width))) + (sun == nil ? 0 : 26), y: height)
    }

    // MARK: - Over it

    private var headline: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                Color.clear.frame(width: 74, height: 1)
                if session != nil, isToday {
                    Text(title).font(.system(size: 14, weight: .semibold))
                } else if !showsWeek {
                    step("chevron.left", String(localized: "Day before"), -1).disabled(!canGoBack)
                    Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    step("chevron.right", String(localized: "Day after"), 1).disabled(isToday)
                } else {
                    Text("This week, so far").font(.system(size: 14, weight: .semibold))
                }
                Spacer(minLength: 0)
                views
                DayMore(appState: appState, open: open)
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
            .opacity(model.page == nil ? 0 : 1)
            .accessibilityElement(children: .combine)
        }
        .padding(.horizontal, 18)
        .padding(.top, 4)
    }

    private var views: some View {
        HStack(spacing: 2) {
            choice(String(localized: "Day", comment: "One day, beside Week"), on: !showsWeek) { showsWeek = false }
            choice(String(localized: "Week"), on: showsWeek) {
                showsWeek = true
                sun = nil
                Task { await model.load(appState, week: true) }
                rise()
            }
        }
        .padding(3)
        .background(Capsule().fill(.white.opacity(sky == .night ? 0.12 : 0.38)))
        .opacity(session == nil ? 1 : 0)
        .allowsHitTesting(session == nil)
    }

    private func choice(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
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

    /// Free keeps 30 days; the arrow stops there.
    private var canGoBack: Bool {
        guard let start = Entitlements.shared.historyStart(), let day = model.page?.day.day else { return true }
        return day > Calendar.current.startOfDay(for: start)
    }

    private var title: String {
        if let sun { return clock(sun) }
        if session != nil, isToday { return session?.pausedAt == nil ? String(localized: "Focusing") : String(localized: "Paused") }
        return DayWindowWords.title(page?.day.day ?? now, isToday: isToday)
    }

    private var big: String {
        if let session, !showsWeek, isToday {
            let ran = appState.sessionManager.runningSeconds(for: session, now: now)
            return SessionClock.format(session.plannedDurationMinutes.map { Double($0 * 60) - ran } ?? ran)
        }
        return DayPanelWords.duration(worked)
    }

    private var under: [String] {
        let elapsed = now.timeIntervalSince(report?.start ?? now)
        if showsWeek, let week = model.week {
            let (first, second) = DayWindowWords.week(week, known: known, now: elapsed) { FocusGoal.seconds(on: $0) }
            return [first, second].filter { !$0.isEmpty }
        }
        let toGoal = DayWindowWords.goal(worked: worked, goal: goal, isToday: isToday)
        if session != nil, isToday { return [String(localized: "\(DayPanelWords.duration(worked)) today.", comment: "A duration: focused today"), toGoal] }
        let usual = isToday ? known.usual(by: sun ?? elapsed) : known.usualDay
        return [toGoal, DayWindowWords.versus(worked: worked, usual: usual, isToday: isToday, knownDays: known.days.count)]
    }

    private func rise() {
        guard !reduceMotion else { return risen = 1 }
        risen = 0
        withAnimation(.spring(response: 0.8, dampingFraction: 0.8)) { risen = 1 }
    }

    // MARK: - Under it

    private var days: [RidgeDay] { showsWeek ? model.week?.read ?? [] : page.map { [$0.day] } ?? [] }

    private var details: some View {
        HStack(alignment: .top, spacing: 48) {
            VStack(alignment: .leading, spacing: 0) {
                if !appState.permissions.allGranted { DayPermission() }
                DayShares(title: showsWeek ? String(localized: "Where the week went") : String(localized: "Where it went"), days: days,
                          name: model.name, picked: $picked, lit: $lit, canCopy: showsWeek) { key, kind in
                    picked = nil
                    model.sort(key, as: kind, appState)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            Group {
                if let session, isToday, !showsWeek {
                    DayLive(appState: appState, session: session, report: report, now: now)
                } else if report == nil {
                    // Not read yet: nothing rather than "0 of 7 days".
                    Color.clear.frame(height: 1)
                } else if showsWeek || !known.knowsUsual {
                    DayKnows(isNew: !known.knowsUsual, rows: DayWindowWords.known(known, name: model.name, clock: clock))
                } else {
                    finding
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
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
                       }, answer: { kind in
                           guard let key = known.question?.key else { return }
                           if let kind { model.sort(key, as: kind, answering: true, appState) } else { model.leaveAlone(key, appState) }
                       })
                .onAppear { model.noteSaid(current.kind) }
                .onChange(of: current.kind) { model.noteSaid(current.kind) }
        }
    }

    @ViewBuilder private var toast: some View {
        if let toast = model.toast {
            HStack(spacing: 14) {
                Text(toast.text).font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                if model.canUndo {
                    Button("Undo") { model.takeBack(appState) }
                        .buttonStyle(.plain)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(DayButton.ink)
                        .padding(.horizontal, 14).frame(height: 28)
                        .background(Capsule().fill(.white))
                }
            }
            .padding(.leading, 18).padding(.trailing, 10).frame(height: 44)
            .background(Capsule().fill(DayButton.dark).shadow(color: .black.opacity(0.25), radius: 12, y: 4))
            .padding(.bottom, 92)
            .transition(.move(edge: .bottom).combined(with: .opacity))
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
