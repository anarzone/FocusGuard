import AppKit
import SwiftUI

/// Insights beside the menu: one day or one week. Today's picture is next to
/// it, and what's pointed at here lights up in there; other days are drawn on
/// top. Every number comes from what the mountains are drawn from.
struct InsightsMenuPane: View {
    @Bindable var appState: AppState
    @Bindable var model: InsightsMenuModel
    /// Sorting from here is the Apps panel's: same words, same undo.
    @Bindable var apps: AppsPageModel
    let pointer: InsightsPointer
    let onOpenMain: (MainTab) -> Void
    let dismiss: () -> Void
    let close: () -> Void
    var openPane: (MenuPane) -> Void = { _ in }
    var entitlements: Entitlements = .shared
    var coach: WeeklyCoach = .shared

    @State private var contentHeight: CGFloat = 0
    @Environment(\.isOnScreen) private var isOnScreen
    @Environment(\.colorScheme) private var scheme

    private var report: RidgeReport? { appState.day }
    private var known: RidgeKnown { report?.known ?? RidgeKnown() }
    private var today: Date? { report?.today.day }

    /// What fits under the menu bar with the title and the last line; past
    /// that the middle scrolls.
    private var room: CGFloat { max(300, OnScreen.shared.menuRoom - 150) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PaneTitle(title: String(localized: "Insights"), close: close) {
                PaneTabs(selection: $model.range, options: [(.day, String(localized: "Day", comment: "One day, beside Week")),
                                                            (.week, String(localized: "Week", comment: "Tab: a week's insights"))])
            }
            stepper
            ScrollView(.vertical, showsIndicators: contentHeight > room) {
                Group {
                    switch model.range {
                    case .day:  if let day = model.day { InsightsMenuDay(appState: appState, model: model, apps: apps, pointer: pointer, day: day, known: known, sky: sky, openPane: openPane) }
                    case .week: if let week = model.week { weekView(week) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // Still the day before the one the title names.
                .opacity(model.isWaiting ? 0.35 : 1)
                .allowsHitTesting(!model.isWaiting)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                // Room for what hangs out of a row under the pointer: scrolling cuts it off.
                .padding(.horizontal, 6)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: contentHeight > 0 ? min(contentHeight, room) : nil)
            .padding(.horizontal, -6)
            footer
        }
        .onAppear { model.opened() }
        .onChange(of: OnScreen.shared.menuShownAt) { model.reopened() }
        // Another day, another week, or the menu opened again.
        .repeating(every: .seconds(model.range == .day ? 10 : 30), while: isOnScreen, id: Shown(range: model.range, date: model.date, week: model.weekOffset)) {
            await model.load(appState)
        }
        // What was under the pointer doesn't stay lit in the picture.
        .onChange(of: Shown(range: model.range, date: model.date, week: model.weekOffset)) { pointer.clear() }
        .onDisappear { pointer.clear() }
        .onReceive(NotificationCenter.default.publisher(for: .activityTotalsChanged)) { _ in
            Task {
                // The store hears of it first, and forgets the days it kept.
                try? await Task.sleep(for: .milliseconds(350))
                await model.load(appState)
            }
        }
    }

    private struct Shown: Hashable {
        let range: InsightsMenuModel.Range
        let date: Date?
        let week: Int
    }

    private var sky: RidgeSky { scheme == .dark ? .night : .day }

    // MARK: Which one

    private var stepper: some View {
        let isDay = model.range == .day
        return HStack(spacing: 6) {
            RoundIconButton(systemImage: "chevron.left", label: isDay ? String(localized: "Day before") : String(localized: "Previous week")) { step(-1) }
                .disabled(!model.canGoBack(historyStart: entitlements.historyStart()))
            Text(isDay ? dayTitle : weekTitle).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.primaryText)
                .lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity).accessibilityAddTraits(.isHeader)
            if isDay ? model.date != nil : model.weekOffset < 0 {
                Button(isDay ? String(localized: "Today") : String(localized: "This week")) {
                    if isDay { model.go(to: nil, today: today) } else { model.stepWeek(-model.weekOffset) }
                }
                .buttonStyle(.textLink)
            }
            RoundIconButton(systemImage: "chevron.right", label: isDay ? String(localized: "Day after") : String(localized: "Next week")) { step(1) }
                .disabled(isDay ? model.date == nil : model.weekOffset >= 0)
        }
    }

    private func step(_ by: Int) {
        if model.range == .day { model.step(by, today: today) } else { model.stepWeek(by) }
    }

    /// The day asked for, at once; its numbers follow.
    private var dayTitle: String {
        guard let day = model.date ?? today ?? model.day?.page.day.day else { return String(localized: "Today") }
        return DayWindowWords.title(day, isToday: model.date == nil)
    }

    private var weekTitle: String {
        let calendar = Calendar.current, at = calendar.date(byAdding: .weekOfYear, value: model.weekOffset, to: today ?? .now) ?? .now
        let start = calendar.dateInterval(of: .weekOfYear, for: at)?.start ?? at, end = calendar.startOfDay(6, from: start)
        let range = (start..<end.addingTimeInterval(1)).formatted(.interval.day().month(.abbreviated))
        switch model.weekOffset {
        case 0:  return String(localized: "This week · \(range)")
        case -1: return String(localized: "Last week · \(range)")
        default: return range
        }
    }

    // MARK: The week

    private func weekView(_ week: InsightsWeek) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            InsightsMenuWeek(week: week, streak: model.streak, report: report, sky: sky) { day in
                model.go(to: day, today: today)
            }
            if week.isCurrent { habits }
            if FeatureFlags.coach, model.weekOffset >= -1 {
                if entitlements.isUnlocked(.coach) {
                    ProRow(title: String(localized: "Weekly coach"), detail: CoachWords.rowDetail(coach), systemImage: "sparkles") { openPane(.coach) }
                        .task { await coach.refresh() }
                } else if appState.sessionManager.currentSession == nil {
                    LockedProRow(feature: .coach, title: String(localized: "Weekly coach"), detail: CoachWords.pitch, systemImage: "sparkles",
                                 onTrialStarted: { openPane(.coach) })
                }
            }
        }
    }

    /// What held on most of the last weeks' days, checked against chance.
    @ViewBuilder private var habits: some View {
        let clock: (TimeInterval) -> String = { menuClock((report?.start ?? .now).addingTimeInterval($0)) }
        let rows = DayWindowWords.known(known, name: { model.week?.week.names[$0]?.name ?? DayWindowModel.appName($0) }, clock: clock).filter { !$0.checks.isEmpty }
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                InsightsHeading(String(localized: "What it knows about you"))
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.primaryText)
                        Text(row.proof).font(.system(size: 11)).foregroundStyle(Theme.secondaryText)
                        DayChecks(checks: row.checks)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    // MARK: The last line

    /// What was just sorted and the way back, or else the way on.
    private var footer: some View {
        HStack(spacing: 8) {
            if let toast = apps.toast {
                Text(toast.text).font(.system(size: 11)).foregroundStyle(Theme.primaryText).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if toast.canUndo, apps.canUndo { DayPill(title: String(localized: "Undo")) { apps.takeBack(appState) } }
            } else {
                Button("Export CSV") {
                    guard let shown = model.shown() else { return }
                    dismiss()
                    NSApp.activate(ignoringOtherApps: true)
                    DataExporter.export(.csv, container: appState.container, from: shown.from, to: shown.to)
                }
                .buttonStyle(.textLink)
                .disabled(model.isWaiting)
                Spacer(minLength: 0)
                Button("Open in the window ›") {
                    dismiss()
                    if EarlierWindow.isOn() { return onOpenMain(.reports) }
                    let target = model.target
                    onOpenMain(.home)
                    // A window just made listens a moment later.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { NotificationCenter.default.post(name: .showInDay, object: target) }
                }
                .buttonStyle(.textLink)
            }
        }
        // As tall with a button as without.
        .frame(minHeight: 32)
        .padding(.horizontal, 2)
    }
}

struct InsightsHeading: View {
    let title: String
    var note: String?
    init(_ title: String, note: String? = nil) {
        self.title = title
        self.note = note
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.primaryText).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let note { Text(note).font(.system(size: 13, weight: .bold).monospacedDigit()).foregroundStyle(Theme.primaryText) }
        }
    }
}

// MARK: - A day

private struct InsightsMenuDay: View {
    @Bindable var appState: AppState
    @Bindable var model: InsightsMenuModel
    @Bindable var apps: AppsPageModel
    let pointer: InsightsPointer
    let day: InsightsDay
    let known: RidgeKnown
    let sky: RidgeSky
    let openPane: (MenuPane) -> Void

    @State private var showsWhy = false
    @State private var showsAll = false
    @State private var picked: String?

    private var page: RidgePage { day.page }
    private var worked: TimeInterval { page.day.worked }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            total
            if let finding = model.finding(known), let said = said(finding.kind) { found(finding, said) }
            if day.all.focus + day.all.distraction >= 60 { rates }
            if !day.sessions.isEmpty { sessions }
            if !model.apps.isEmpty { used } else if page.isToday, worked < 60 {
                Text("Nothing yet. It fills in by itself as you work.").font(.system(size: 13)).foregroundStyle(Theme.secondaryText)
            }
        }
        .onChange(of: page.day.day) {
            showsWhy = false
            showsAll = false
            picked = nil
        }
    }

    private func clock(_ seconds: TimeInterval) -> String { menuClock(page.start.addingTimeInterval(seconds)) }

    // MARK: The time

    private var total: some View {
        let usual = page.isToday ? known.usual(by: page.end.timeIntervalSince(page.start)) : known.usualDay
        let goal = FocusGoal.seconds(on: page.day.day)
        return VStack(alignment: .leading, spacing: 8) {
            // Today's is beside the panel already.
            if !page.isToday { InsightsDayPicture(page: page, report: appState.day, goalReached: worked >= goal, sky: sky, pointer: pointer) }
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(DayPanelWords.duration(worked)) of work", comment: "A duration").font(.system(size: 20, weight: .heavy).monospacedDigit()).kerning(-0.4)
                        .foregroundStyle(Theme.primaryText)
                    Spacer(minLength: 0)
                    if worked >= goal { Label("Goal reached", systemImage: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.secondaryText).fixedSize() }
                }
                // With nothing to compare yet, "Nothing yet" below says it.
                if worked >= 60 || usual != nil || !page.isToday {
                    Text(InsightsWords.versus(page, usual: usual, knownDays: known.days.count, goal: goal))
                        .font(.system(size: 12)).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: The finding

    private func said(_ kind: RidgeFinding.Kind) -> DayWindowWords.Said? {
        DayWindowWords.say(kind, page: page, known: known, name: { page.names[$0]?.name ?? DayWindowModel.appName($0) }, clock: clock)
    }

    private func found(_ finding: RidgeFinding, _ said: DayWindowWords.Said) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(said.title).font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.primaryText).accessibilityAddTraits(.isHeader)
            Text(showsWhy ? said.proof : said.text).font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
            if showsWhy { DayChecks(checks: said.checks) }
            Button(showsWhy ? String(localized: "Got it") : String(localized: "How it knows")) { showsWhy.toggle() }.buttonStyle(.textLink)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.cardBackground))
        .contentShape(Rectangle())
        .onHover { $0 ? pointer.entered("finding", said.marks) : pointer.left("finding") }
        .task(id: "\(finding.kind) \(page.day.day)") { model.noteSaid(finding.kind) }
    }

    // MARK: The rate

    private var rates: some View {
        let longest = max(day.inSessions.total, day.between.total)
        return VStack(alignment: .leading, spacing: 7) {
            InsightsHeading(String(localized: "Focus rate"), note: Self.rate(day.all))
            if day.inSessions.total >= 60 { rate(String(localized: "In sessions"), day.inSessions, longest) }
            if day.between.total >= 60 { rate(String(localized: "Between", comment: "Time between sessions"), day.between, longest) }
        }
        .help("Work as a share of work and distractions. What's neither, like chat, mail and calls, is left out.")
    }

    private static func rate(_ time: BreakdownSnapshot) -> String {
        time.focus + time.distraction > 0 ? DayWindowWords.percent(Double(FocusRate.percent(focused: time.focus, drifted: time.distraction)) / 100) : "–"
    }

    private func rate(_ title: String, _ time: BreakdownSnapshot, _ longest: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 8) {
                Text(title).font(.system(size: 12)).foregroundStyle(Theme.primaryText).lineLimit(1).minimumScaleFactor(0.8).frame(width: 82, alignment: .leading)
                GeometryReader { room in
                    let parts = [(time.focus, RidgeSky.bar), (time.distraction, RidgeSky.drift), (time.neutral, Theme.other)].filter { $0.0 >= 1 }
                    HStack(spacing: 2) {
                        ForEach(parts.indices, id: \.self) { index in
                            RoundedRectangle(cornerRadius: 2.5).fill(parts[index].1).frame(width: max(2, (room.size.width - 6) * parts[index].0 / max(1, longest)))
                        }
                    }
                }
                .frame(height: 9)
                Text(Self.rate(time)).font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(Theme.primaryText).fixedSize().frame(minWidth: 32, alignment: .trailing)
            }
            .frame(minHeight: 18)
            Text(InsightsWords.time(time)).font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.secondaryText).lineLimit(1).minimumScaleFactor(0.85)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title): \(formatDuration(time.focus)) focused, \(formatDuration(time.distraction)) drifted, \(formatDuration(time.neutral)) other")
    }

    // MARK: Sessions

    private static let few = 4

    private var sessions: some View {
        // The latest ones, in the order they were in.
        let shown = Array((showsAll ? day.sessions : Array(day.sessions.prefix(Self.few))).reversed())
        return VStack(alignment: .leading, spacing: 2) {
            InsightsHeading(String(localized: "Sessions"), note: "\(day.sessions.count)")
            if day.sessions.count > Self.few {
                Button(showsAll ? String(localized: "Show fewer") : String(localized: "Show all \(day.sessions.count)", comment: "Button: every session of the day")) { showsAll.toggle() }
                    .buttonStyle(.textLink)
            }
            ForEach(shown) { summary in
                InsightsSessionRow(summary: summary, hover: { inside in
                    let start = max(0, summary.start.timeIntervalSince(page.start)), end = (summary.end ?? page.end).timeIntervalSince(page.start)
                    if inside { pointer.entered(summary.id.uuidString, [.init(start: start, end: max(start, end))]) } else { pointer.left(summary.id.uuidString) }
                }, onRename: { name in
                    if let session = appState.session(summary.modelID) { appState.sessionManager.rename(session, to: name) }
                    Task { await model.load(appState) }
                }, onDelete: {
                    // Its row goes without the pointer leaving it.
                    pointer.clear()
                    if let session = appState.session(summary.modelID) { appState.sessionManager.delete(session) }
                    Task {
                        // How often a length is finished was counted with it.
                        await appState.stats.forgetPastDays()
                        await model.load(appState)
                        appState.refreshDay(force: true)
                    }
                })
            }
        }
    }

    // MARK: Apps

    private var used: some View {
        let rows = Array(model.apps.prefix(5)), most = rows.first?.row.seconds ?? 1, width = InsightsWords.width(rows.map(\.row.seconds))
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                InsightsHeading(String(localized: "Where it went"))
                if page.isToday { Button("All apps ›") { openPane(.apps) }.buttonStyle(.textLink) }
            }
            ForEach(rows) { item in
                let c = model.classification(item)
                InsightsAppRow(item: item, classification: c, share: item.row.seconds / max(1, most), timeWidth: width, isOpen: picked == item.id,
                               isLocked: appState.isStrictLocked && c == .distraction,
                               hover: { $0 ? pointer.entered(item.id, page.moments(of: item.id)) : pointer.left(item.id) },
                               toggle: { picked = picked == item.id ? nil : item.id },
                               sort: { classification in
                                   model.sort(item, as: classification, with: apps, appState)
                                   picked = nil
                               })
            }
        }
    }

    /// As its rule says, at once after it was sorted here: the day is read
    /// again a moment later. Without a rule, or video by video, as it counted.
    private func now(_ item: AppsItem) -> Classification {
        guard !item.perVideo, let rule = appState.classifier.matchingRule(bundleId: item.isSite ? "" : item.row.bundleId, windowTitle: nil, url: item.row.host.map { "https://\($0)" })
        else { return item.row.classification }
        return rule.classification
    }
}

/// An earlier day's picture. Only this follows the pointer.
private struct InsightsDayPicture: View {
    let page: RidgePage
    let report: RidgeReport?
    let goalReached: Bool
    let sky: RidgeSky
    let pointer: InsightsPointer

    var body: some View {
        RidgePicture(day: page.day, usual: report?.usual ?? [], window: page.shown(report?.shown() ?? 4 * 3600...14 * 3600), goalReached: goalReached,
                     sky: sky, lights: pointer.spans, projects: RidgeShare.tools([page.day]).map(\.key), horizon: 0.8, peak: 0.8, softness: 4)
            .frame(height: 104)
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
    }
}

/// When it began, its name, how long and how well it went. Under the pointer:
/// rename and delete.
private struct InsightsSessionRow: View {
    let summary: SessionSummary
    let hover: (Bool) -> Void
    let onRename: (String) -> Void
    let onDelete: () -> Void

    @State private var isHovered = false
    @State private var isNaming = false
    @State private var asksToDelete = false
    @State private var draft = ""
    @FocusState private var isTyping: Bool

    var body: some View {
        HStack(spacing: 8) {
            if asksToDelete {
                Text("Delete this session? Activity stays in reports.").font(.system(size: 11)).foregroundStyle(Theme.primaryText).lineLimit(2)
                Spacer(minLength: 0)
                Button("Cancel") { asksToDelete = false }.buttonStyle(.textLink)
                Button("Delete", action: onDelete).buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.destructive)
            } else {
                Text(menuClock(summary.start)).font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.secondaryText).fixedSize().frame(minWidth: 34, alignment: .leading)
                if isNaming {
                    TextField("Session name", text: $draft).textFieldStyle(.plain).font(.system(size: 13, weight: .semibold)).focused($isTyping)
                        .onSubmit {
                            onRename(draft)
                            isNaming = false
                        }
                        .onExitCommand { isNaming = false }
                        // It can only take the keyboard once it's there.
                        .onAppear { DispatchQueue.main.async { isTyping = true } }
                } else {
                    Text(summary.label).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.primaryText).lineLimit(1).truncationMode(.tail)
                }
                Spacer(minLength: 0)
                if isHovered, !isNaming {
                    icon("pencil", String(localized: "Rename session"), action: rename)
                    if !summary.isRunning { icon("trash", String(localized: "Delete session")) { asksToDelete = true } }
                }
                if !isNaming {
                    Text(DayPanelWords.duration(Double(summary.minutes * 60))).font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.secondaryText).fixedSize()
                    Text(summary.isRunning ? String(localized: "now", comment: "In place of its rate: the session is still going")
                         : summary.hasRate ? DayWindowWords.percent(summary.focusShare) : "–")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(Theme.primaryText).fixedSize().frame(minWidth: 32, alignment: .trailing)
                }
            }
        }
        .frame(minHeight: 28)
        .padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(isHovered ? Theme.rowHover : .clear))
        .padding(.horizontal, -6)
        .contentShape(Rectangle())
        .onHover {
            isHovered = $0
            hover($0)
        }
        .help(details)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(details)
        .contextMenu {
            Button("Rename session", action: rename)
            if !summary.isRunning { Button("Delete session", role: .destructive) { asksToDelete = true } }
        }
    }

    private func rename() {
        draft = summary.label
        isNaming = true
        // The menu doesn't bring the app to the front, and typing needs that.
        NSApp.activate(ignoringOtherApps: true)
    }

    private var details: String {
        let start = menuClock(summary.start)
        guard let end = summary.end else { return "\(summary.label), \(start) –" }
        return "\(summary.label), \(start)–\(menuClock(end))"
    }

    private func icon(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.secondaryText).frame(width: 20, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
}

/// An app or site with its time; clicked, the three answers.
private struct InsightsAppRow: View {
    let item: AppsItem
    let classification: Classification
    let share: Double
    /// As wide as the longest of them, so the bars line up.
    let timeWidth: CGFloat
    let isOpen: Bool
    let isLocked: Bool
    let hover: (Bool) -> Void
    let toggle: () -> Void
    let sort: (Classification) -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: toggle) {
                HStack(spacing: 8) {
                    AppGlyph(kind: item.isSite ? .generic : AppGlyph.kind(forBundleId: item.row.bundleId, name: item.name),
                             bundleId: item.isSite ? nil : item.row.bundleId, host: item.row.host, size: 20)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(item.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.primaryText).lineLimit(1).truncationMode(.middle)
                        Text(AppsPageWords.short(classification)).font(.system(size: 11)).foregroundStyle(Theme.secondaryText)
                    }
                    Spacer(minLength: 4)
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.control)
                        Capsule().fill(color).frame(width: max(4, 84 * share))
                    }
                    .frame(width: 84, height: 7)
                    Text(DayPanelWords.duration(item.row.seconds)).font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(Theme.primaryText)
                        .fixedSize().frame(width: timeWidth, alignment: .trailing)
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(item.name), \(DayPanelWords.duration(item.row.seconds))")
            .accessibilityValue(AppsPageWords.short(classification))
            .accessibilityHint("Shows how to sort it")
            if isOpen {
                if item.perVideo { PerVideoPill(height: 34) } else {
                    AppsChoices(name: item.name, current: classification, isLocked: isLocked, isCompact: true, hasKeys: false, pick: sort)
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.bottom, isOpen ? 6 : 0)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(isOpen ? Theme.control.opacity(0.5) : isHovered ? Theme.rowHover : .clear))
        .padding(.horizontal, -6)
        .onHover {
            isHovered = $0
            hover($0)
        }
        .help(item.name)
    }

    private var color: Color {
        switch classification {
        case .focus:       return RidgeSky.bar
        case .distraction: return RidgeSky.drift
        case .neutral:     return Theme.other
        }
    }
}

// MARK: - A week

private struct InsightsMenuWeek: View {
    let week: InsightsWeek
    /// Up to now. Nil until it's been read.
    let streak: Int?
    let report: RidgeReport?
    let sky: RidgeSky
    let open: (Date) -> Void

    @State private var hovered: Date?

    private var days: RidgeWeek { week.week }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                InsightsWeekPicture(week: days, usual: report?.usual ?? [], window: window, sky: sky, hovered: $hovered, open: open)
                    .frame(height: 116)
                Text(line).font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.secondaryText).lineLimit(1).minimumScaleFactor(0.85)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("\(DayPanelWords.duration(days.worked)) of work", comment: "A duration").font(.system(size: 20, weight: .heavy).monospacedDigit()).kerning(-0.4)
                    .foregroundStyle(Theme.primaryText)
                Text(InsightsWords.versus(week)).font(.system(size: 12)).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            HStack(alignment: .top, spacing: 8) {
                fact(rate, String(localized: "Focus rate"))
                    .help("Work as a share of work and distractions. What's neither, like chat, mail and calls, is left out.")
                fact(InsightsWords.goals(days), String(localized: "Goal reached", comment: "Under a count of days: 3 of 5"))
                if week.isCurrent, streak != 0 { fact(streak.map { "\($0)" } ?? "–", String(localized: "Days in a row", comment: "Under a number: the streak of days the goal was reached")) }
                else if let longest = days.longest { fact(DayPanelWords.duration(longest.stretch.held), String(localized: "Longest stretch")) }
            }
            away
        }
    }

    private var rate: String {
        days.worked + week.lost > 0 ? DayWindowWords.percent(FocusRate.of(focused: days.worked, drifted: week.lost)) : "–"
    }

    private func fact(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(size: 16, weight: .bold).monospacedDigit()).foregroundStyle(Theme.primaryText).lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(.system(size: 11)).foregroundStyle(Theme.secondaryText).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// The day pointed at, else the best one.
    private var line: String {
        if let hovered { return InsightsWords.day(hovered, days.days[hovered], isBest: week.best?.day == hovered) }
        guard let best = week.best else { return String(localized: "Click a day to open it.") }
        return InsightsWords.day(best.day, best, isBest: true)
    }

    /// One window for all seven, wide enough for the earliest and the latest.
    private var window: ClosedRange<TimeInterval> { days.shown(report?.shown() ?? 4 * 3600...14 * 3600) }

    @ViewBuilder private var away: some View {
        let shares = Array(RidgeShare.away(days.read).prefix(3)), most = shares.first?.seconds ?? 1, width = InsightsWords.width(shares.map(\.seconds))
        if !shares.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                InsightsHeading(String(localized: "Pulled you away"), note: DayPanelWords.duration(week.lost))
                ForEach(shares) { share in
                    HStack(spacing: 8) {
                        Text(days.names[share.key]?.name ?? DayWindowModel.appName(share.key)).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.primaryText)
                            .lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 4)
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.control)
                            Capsule().fill(RidgeSky.drift).frame(width: max(4, 110 * share.seconds / max(1, most)))
                        }
                        .frame(width: 110, height: 7)
                        Text(DayPanelWords.duration(share.seconds)).font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(Theme.primaryText)
                            .fixedSize().frame(width: width, alignment: .trailing)
                    }
                    .frame(minHeight: 24)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// Seven small days in one landscape, each with how much of its goal was
/// reached. Click one to open it.
struct InsightsWeekPicture: View {
    let week: RidgeWeek
    let usual: [Float]
    let window: ClosedRange<TimeInterval>
    let sky: RidgeSky
    @Binding var hovered: Date?
    let open: (Date) -> Void

    var body: some View {
        HStack(spacing: 3) {
            ForEach(week.dates, id: \.self) { date in
                let day = week.days[date], goal = FocusGoal.seconds(on: date), share = min(1, (day?.worked ?? 0) / max(1, goal)), isToday = date == week.today
                Button { open(date) } label: {
                    VStack(spacing: 5) {
                        RidgePicture(day: day ?? RidgeDay(day: date), usual: usual, window: window, goalReached: share >= 1, sky: sky,
                                     projects: RidgeShare.tools(day.map { [$0] } ?? []).map(\.key), horizon: 0.74, peak: 0.86, softness: 22)
                            .opacity(day == nil ? 0.55 : 1)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay {
                                if day != nil, hovered == date || isToday {
                                    RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.primaryText.opacity(hovered == date ? 0.9 : 0.35), lineWidth: 1.5)
                                }
                            }
                        Text(date.formatted(.dateTime.weekday(.abbreviated))).font(.system(size: 11, weight: isToday ? .bold : .medium)).lineLimit(1).fixedSize()
                            .foregroundStyle(isToday || hovered == date ? Theme.primaryText : Theme.secondaryText)
                        // How much of that day's goal was reached.
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.control)
                            if share > 0 { Capsule().fill(share >= 1 ? RidgeSky.sun : RidgeSky.bar).frame(width: max(4, 32 * share)) }
                        }
                        .frame(width: 32, height: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .allowsHitTesting(day != nil)
                .onHover { inside in if inside, day != nil { hovered = date } else if hovered == date { hovered = nil } }
                .accessibilityLabel(InsightsWords.day(date, day, isBest: false))
            }
        }
    }
}

// MARK: - Words

enum InsightsWords {
    /// The widest of these times as written, in whichever language.
    static func width(_ times: [TimeInterval], size: CGFloat = 12) -> CGFloat {
        let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium)
        return ceil(times.map { (DayPanelWords.duration($0) as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0) + 1
    }

    /// Against the week before, up to the same moment while this one is going.
    static func versus(_ week: InsightsWeek) -> String {
        guard let before = week.before else { return String(localized: "Nothing was tracked the week before.") }
        let more = week.week.worked - before, by = DayPanelWords.duration(abs(more))
        if abs(more) < 15 * 60 {
            return week.isCurrent ? String(localized: "As much as by this time last week.") : String(localized: "As much as the week before.")
        }
        if week.isCurrent {
            return more > 0 ? String(localized: "\(by) more than by this time last week.", comment: "A duration") : String(localized: "\(by) less than by this time last week.", comment: "A duration")
        }
        return more > 0 ? String(localized: "\(by) more than the week before.", comment: "A duration") : String(localized: "\(by) less than the week before.", comment: "A duration")
    }

    /// "3 of 5": of the days they worked.
    static func goals(_ week: RidgeWeek, goal: (Date) -> TimeInterval = { FocusGoal.seconds(on: $0) }) -> String {
        let worked = week.read.filter { $0.isWorking || $0.worked >= goal($0.day) || ($0.day == week.today && $0.worked >= 60) }
        guard !worked.isEmpty else { return "–" }
        return String(localized: "\(worked.filter { $0.worked >= goal($0.day) }.count) of \(worked.count)", comment: "Days the goal was reached, of the days worked: 3 of 5")
    }

    /// Against a usual day, then the goal.
    static func versus(_ page: RidgePage, usual: TimeInterval?, knownDays: Int, goal: TimeInterval) -> String {
        guard page.isToday || page.day.tracked >= 60 else { return String(localized: "Nothing was tracked that day.") }
        let versus = DayWindowWords.versus(worked: page.day.worked, usual: usual, isToday: page.isToday, knownDays: knownDays)
        // Reached is said beside it, and a day off had none to reach.
        guard page.day.worked < goal, page.isToday || page.day.worked >= RidgeRules.workingDayFocus else { return versus }
        return versus + " " + DayWindowWords.goal(worked: page.day.worked, goal: goal, isToday: page.isToday)
    }

    /// "2h 52m, 21m on distractions".
    static func time(_ time: BreakdownSnapshot) -> String {
        let all = DayPanelWords.duration(time.total)
        guard time.distraction >= 60 else { return all }
        return String(localized: "\(all), \(DayPanelWords.duration(time.distraction)) on distractions", comment: "The first part is like: 51h of work. Then a duration")
    }

    static func day(_ date: Date, _ day: RidgeDay?, isBest: Bool, goal: TimeInterval? = nil, name: String? = nil) -> String {
        let name = name ?? date.formatted(.dateTime.weekday(.wide))
        guard let day else { return name }
        guard day.worked >= 60 else { return String(localized: "\(name): no work", comment: "A weekday") }
        let worked = DayPanelWords.duration(day.worked), rate = DayWindowWords.percent(day.focusRate ?? 1)
        let of = goal ?? FocusGoal.seconds(on: date)
        if day.worked < of {
            return String(localized: "\(name): \(worked) of \(DayPanelWords.duration(of)), \(rate) focus rate", comment: "A weekday, the time at work, that day's goal, a percentage")
        }
        return isBest ? String(localized: "\(name), your best day: \(worked), \(rate) focus rate", comment: "A weekday, the time at work, a percentage")
            : String(localized: "\(name): \(worked), \(rate) focus rate", comment: "A weekday, the time at work, a percentage")
    }
}
