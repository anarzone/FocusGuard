import SwiftUI

extension Notification.Name {
    /// Switch the open main window to the `MainTab` in `object`.
    static let selectMainTab = Notification.Name("FocusGuard.selectMainTab")
    /// Show a sheet over the main window: `object` is a `WindowSheet`.
    /// Open the window first (`AppDelegate.openMainWindow`).
    static let presentWindowSheet = Notification.Name("FocusGuard.presentWindowSheet")
    /// Show the app or site in `object` (an `AppsItem`) in Apps & Sites.
    static let showInApps = Notification.Name("FocusGuard.showInApps")
    /// Show a day, a week or a month in My day: `object` is a `DayTarget`.
    static let showInDay = Notification.Name("FocusGuard.showInDay")
    /// Open Apps & Sites on "Sort your apps".
    static let openAppsSort = Notification.Name("FocusGuard.openAppsSort")
}

enum MainTab: Hashable, CaseIterable {
    case home, reports, analyzer, ask, workLog, apps, settings

    /// The sidebar's sections: Ask and the Analyzer only once they've shipped.
    static var shown: [MainTab] {
        allCases.filter { ($0 != .ask || FeatureFlags.ask) && ($0 != .analyzer || FeatureFlags.analyzer) }
    }

    /// The three places of the window. The others are pages of the earlier
    /// one, and what asks for them lands on My day.
    var isPlace: Bool { self == .home || self == .apps || self == .settings }

    var title: String {
        switch self {
        case .home:     return String(localized: "Today")
        case .reports:  return String(localized: "Reports")
        case .analyzer: return String(localized: "Analyzer", comment: "Sidebar section: why focus gets lost, and fair tests of fixes")
        case .ask:      return String(localized: "Ask", comment: "Sidebar section where you ask questions about your own data")
        case .workLog:  return String(localized: "Your week")
        case .apps:     return String(localized: "Apps & Sites")
        case .settings: return String(localized: "Settings")
        }
    }

    var systemImage: String {
        switch self {
        case .home:     return "clock"
        case .reports:  return "chart.bar"
        case .analyzer: return "waveform.path.ecg"
        case .ask:      return "sparkle"
        case .workLog:  return "doc.text"
        case .apps:     return "square.grid.2x2"
        case .settings: return "slider.horizontal.3"
        }
    }
}

/// Sheets the window can show over any page.
enum WindowSheet: Identifiable, Equatable {
    /// The Pro upgrade; the feature that led here, if any, starts the trial.
    case upgrade(ProFeature?)
    case licence
    case browserExtension
    /// The month in review (Pro), for the month starting at this date.
    case monthReview(Date)
    /// An Analyzer test's On day: one line for the session that just started.
    case analyzerGoal
    /// Setting up a fair test of a change, and what one showed.
    case fairTest(AnalyzerFix)
    case fairTestResult

    var id: String {
        switch self {
        case .upgrade:          return "upgrade"
        case .licence:          return "licence"
        case .browserExtension: return "extension"
        case .monthReview(let start): return "monthReview-\(start.timeIntervalSinceReferenceDate)"
        case .analyzerGoal:     return "analyzerGoal"
        case .fairTest:         return "fairTest"
        case .fairTestResult:   return "fairTestResult"
        }
    }
}

/// Opens a window sheet from anywhere inside the window.
struct WindowSheetAction {
    let open: (WindowSheet) -> Void
    func callAsFunction(_ sheet: WindowSheet) { open(sheet) }
}

private struct WindowSheetKey: EnvironmentKey {
    static let defaultValue = WindowSheetAction { sheet in
        NotificationCenter.default.post(name: .presentWindowSheet, object: sheet)
    }
}

extension EnvironmentValues {
    var openWindowSheet: WindowSheetAction {
        get { self[WindowSheetKey.self] }
        set { self[WindowSheetKey.self] = newValue }
    }
}

/// How big the main window opens: its usual size, cut to what the screen
/// shows, so all of it can be reached on a small screen (a 1024 × 640 scaled
/// display, a 720p monitor). Never under the minimum the user can drag it to.
enum MainWindowSize {
    static let usual = NSSize(width: 1200, height: 720)
    static let minimum = NSSize(width: 980, height: 640)

    static func fitting(visible: NSRect?) -> NSSize {
        var size = usual
        if let visible {
            size.width = max(minimum.width, min(usual.width, visible.width))
            size.height = max(minimum.height, min(usual.height, visible.height))
        }
        // `-FocusGuardUITestUsualHeight YES`: the click test about pages that
        // fit needs the usual height, on a screen with a Dock in the way.
        if UITestMode.isOn, UserDefaults.standard.bool(forKey: "FocusGuardUITestSmallest") { return minimum }
        if UITestMode.isOn, UserDefaults.standard.bool(forKey: "FocusGuardUITestUsualHeight") { size.height = usual.height }
        return size
    }
}

/// The main window: an inset glass sidebar with the sections and a live
/// session card, and the selected page beside it.
struct MainWindowView: View {
    @Bindable var appState: AppState
    @State private var tab: MainTab
    @State private var sheet: WindowSheet?
    @State private var appsMode: AppsMode = .used
    @State private var settingsPane: SettingsPane = .general
    /// The simple page of Settings; a detailed one is open when it's off.
    @State private var showsSettingsHome = true
    /// Ask's questions and answers, kept while the window is open.
    @State private var ask = AskConversation()
    @AppStorage(SettingsKeys.Goal.weekendsCount) private var weekendsCount = false
    /// The window from before the day's picture, for whoever wants it back.
    @AppStorage(DayMore.classicKey) private var classic = false
    /// Kept here, so coming back from another page shows the day at once.
    @State private var dayModel = DayWindowModel()
    @State private var appsModel = AppsPageModel()

    init(appState: AppState, initialTab: MainTab = .home) {
        self._appState = Bindable(wrappedValue: appState)
        // `-FocusGuardUITestView apps`: a test copy opens on this page.
        let asked = UITestMode.isOn ? UserDefaults.standard.string(forKey: "FocusGuardUITestView") : nil
        self._tab = State(initialValue: asked == "apps" ? .apps : initialTab)
    }

    var body: some View {
        Group {
            if classic {
                HStack(spacing: 0) {
                    WindowSidebar(tab: $tab, appState: appState)
                        .frame(width: 228)
                        .frame(maxHeight: .infinity)

                    page
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            } else if tab == .home || !tab.isPlace {
                DayWindow(appState: appState, model: dayModel) { tab = $0 }
            } else if tab == .apps {
                // Its picture reaches the top of the window.
                AppsPage(appState: appState, model: appsModel, mode: $appsMode)
                    .overlay(alignment: .top) { backBar }
            } else {
                VStack(spacing: 0) {
                    // Over the page: Settings scrolls, and what scrolls reaches
                    // up under the title bar and took the button's clicks.
                    backBar.zIndex(1)
                    page.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
        .background(Theme.windowBackground)
        .ignoresSafeArea()
        .environment(\.openWindowSheet, WindowSheetAction { sheet = $0 })
        // Closed, minimised or covered: the pages' clocks and reloads stop.
        .environment(\.isOnScreen, OnScreen.shared.window)
        .sheet(item: $sheet) { item in
            sheetView(item)
        }
        .onReceive(NotificationCenter.default.publisher(for: .selectMainTab)) { note in
            if let requested = note.object as? MainTab { land(on: requested) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .showInDay)) { note in
            tab = .home
            if let target = note.object as? DayTarget { dayModel.show(target, appState) }
        }
        // A window just made for a page that isn't there any more.
        .onAppear { if !tab.isPlace { land(on: tab) } }
        .task { await appState.windowPages.warm(appState, weekendsCount: weekendsCount) }
        .onChange(of: tab) {
            if tab != .apps && appsMode == .sort { appsMode = .used }
            if tab != .settings { showsSettingsHome = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: .selectSettingsPane)) { note in
            if let pane = note.object as? SettingsPane {
                settingsPane = pane
                showsSettingsHome = false
            }
            tab = .settings
        }
        .onReceive(NotificationCenter.default.publisher(for: .showInApps)) { note in
            tab = .apps
            if let item = note.object as? AppsItem { appsModel.look(at: item) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openAppsSort)) { _ in
            appsMode = .sort
            tab = .apps
        }
        .onReceive(NotificationCenter.default.publisher(for: .presentWindowSheet)) { note in
            if let requested = note.object as? WindowSheet { sheet = requested }
        }
    }

    /// Reports and Your week were about a week, so that's what My day shows
    /// for them. A finished test's result opens over it.
    private func land(on requested: MainTab) {
        guard !classic, !requested.isPlace else { return tab = requested }
        tab = .home
        if requested == .analyzer {
            guard FocusAnalyzer.shared.wantsResultShown else { return }
            FocusAnalyzer.shared.wantsResultShown = false
            if FocusAnalyzer.shared.state.finished != nil { sheet = .fairTestResult }
        } else {
            dayModel.show(DayTarget(range: .week), appState)
        }
    }

    /// Back to the day from another place, beside the traffic lights.
    private var backBar: some View {
        HStack {
            Button { tab = .home } label: {
                Label("My day", systemImage: "chevron.left").font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 12).frame(height: 30)
                    .foregroundStyle(Theme.primaryText)
                    // Over a picture's sky it needs a ground of its own.
                    .background(Capsule().fill(Theme.control).background(Capsule().fill(Theme.windowBackground.opacity(tab == .apps ? 0.7 : 0))))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("[", modifiers: .command)
            Spacer()
            // The clock and its buttons, on every page as they were in the sidebar.
            SidebarSessionCard(appState: appState).frame(width: 216)
        }
        .padding(.leading, 92)
        .padding(.trailing, 20)
        .frame(height: 64)
    }

    @ViewBuilder
    private var page: some View {
        switch tab {
        case .home:
            TodayPage(appState: appState) { tab = $0 }
        case .reports:
            ReportsPage(appState: appState)
        case .analyzer:
            AnalyzerPage(appState: appState)
        case .ask:
            AskPage(appState: appState, conversation: ask)
        case .workLog:
            WorkLogPage(appState: appState)
        case .apps:
            AppsSitesPage(appState: appState, mode: $appsMode)
        case .settings:
            if classic || !showsSettingsHome {
                SettingsView(appState: appState, pane: $settingsPane, home: classic ? nil : { showsSettingsHome = true })
            } else {
                SettingsHome(appState: appState, open: { pane in
                    settingsPane = pane
                    showsSettingsHome = false
                })
            }
        }
    }

    @ViewBuilder
    private func sheetView(_ item: WindowSheet) -> some View {
        switch item {
        case .upgrade(let feature):
            UpgradeSheet(feature: feature) { sheet = $0 }
        case .licence:
            LicenceSheet()
        case .browserExtension:
            ExtensionSheet(appState: appState)
        case .monthReview(let start):
            MonthReviewSheet(monthStart: start)
        case .analyzerGoal:
            AnalyzerGoalSheet(appState: appState)
        case .fairTest(let fix):
            AnalyzerSetupSheet(fix: fix, analyzer: .shared) { sheet = nil }
        case .fairTestResult:
            if let finished = FocusAnalyzer.shared.state.finished {
                AnalyzerResultSheet(finished: finished, analyzer: .shared) { sheet = nil }
            }
        }
    }
}

// MARK: - Sidebar

private struct WindowSidebar: View {
    @Binding var tab: MainTab
    @Bindable var appState: AppState
    var entitlements: Entitlements = .shared
    @AppStorage(DayMore.classicKey) private var classic = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Room for the window's traffic lights.
            Spacer().frame(height: 46)

            ForEach(MainTab.shown, id: \.self) { item in
                navRow(item)
            }

            Spacer(minLength: 12)
            Button("Use the new window") {
                tab = .home
                classic = false
            }
            .buttonStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(Theme.secondaryText)
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
            SidebarSessionCard(appState: appState)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { SidebarGlass() }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(8)
    }

    private func navRow(_ item: MainTab) -> some View {
        let selected = tab == item
        return Button { tab = item } label: {
            HStack(spacing: 10) {
                Image(systemName: item.systemImage)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selected ? Theme.focus : Theme.secondaryText)
                    .frame(width: 18)
                Text(item.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                if isLocked(item) { ProBadge() }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(selected ? Theme.focusTint : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Pro pages show PRO until they're unlocked.
    private func isLocked(_ item: MainTab) -> Bool {
        switch item {
        case .workLog: return !WorkLogAccess.isOpen(shipped: FeatureFlags.debrief, unlocked: entitlements.isUnlocked(.workLog))
        case .ask:     return !AskAccess.isOpen(shipped: FeatureFlags.ask, unlocked: entitlements.isUnlocked(.ask))
        case .analyzer: return !AnalyzerAccess.isOpen(shipped: FeatureFlags.analyzer, unlocked: entitlements.isUnlocked(.analyzer))
        default:       return false
        }
    }
}

/// Liquid Glass on macOS 26+, a translucent panel before that.
private struct SidebarGlass: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        if #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: shape)
        } else {
            shape.fill(Theme.sidebarGlass)
                .background(shape.fill(.ultraThinMaterial))
                .overlay(shape.strokeBorder(Theme.moduleStroke, lineWidth: 0.5))
                .shadow(color: Color(red: 20/255, green: 30/255, blue: 60/255).opacity(0.08), radius: 10, y: 6)
        }
    }
}

/// Bottom of the sidebar: the running session, the break, or a quick
/// start. Everything in it truncates, so it never widens the sidebar.
private struct SidebarSessionCard: View {
    @Bindable var appState: AppState
    /// The clock, ticking while the window can be seen.
    @State private var tickedAt = Date.now
    /// Never older than the window's showing, so it shows fresh numbers.
    private var now: Date { max(tickedAt, OnScreen.shared.windowShownAt) }
    @AppStorage(WindowDefaultsKey.sessionLength) private var lengthChoice = 0
    @AppStorage(SessionDefaultsKey.durationMinutes) private var defaultMinutes = 50
    @AppStorage(SessionDefaultsKey.label) private var defaultLabel = ""
    @Environment(\.isOnScreen) private var isOnScreen

    var body: some View {
        Group {
            if let state = appState.breakManager.current {
                card {
                    Image(systemName: "cup.and.saucer")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 34, height: 34)
                    lines(String(localized: "Break", comment: "Noun: the rest between sessions"),
                          String(localized: "Back at \(WindowFormat.clock(now.addingTimeInterval(state.remaining(now: now))))"))
                    if appState.breakManager.canEndEarly {
                        roundButton("stop.fill", String(localized: "End break")) { appState.breakManager.skip() }
                    }
                }
            } else if let session = appState.sessionManager.currentSession {
                let elapsed = appState.sessionManager.runningSeconds(for: session, now: now)
                let timeline = appState.liveTimeline(for: session, now: now)
                let progress = SessionTimeline.progress(elapsed: elapsed, timeline: timeline)
                let paused = session.pausedAt != nil
                let left = session.plannedDurationMinutes.map { max(0, Double($0 * 60) - elapsed) }
                card {
                    WindowSessionRing(segments: timeline.ringSegments(progress: paused ? nil : progress, gapDegrees: 3),
                                lineWidth: 4)
                        .frame(width: 30, height: 30)
                        .padding(2)
                        .accessibilityHidden(true)
                    lines(session.displayName,
                          paused ? String(localized: "Paused")
                              : (left.map { String(localized: "\(AppState.minutesRoundedUp($0)) min left") }
                                 ?? String(localized: "\(Int(elapsed / 60)) min in")))
                    roundButton(paused ? "play.fill" : "pause.fill",
                                paused ? String(localized: "Resume session") : String(localized: "Pause session")) {
                        if paused { appState.sessionManager.resumeSession() } else { appState.sessionManager.pauseSession() }
                    }
                }
            } else {
                let minutes: Int? = lengthChoice < 0 ? nil
                    : (lengthChoice > 0 ? lengthChoice : CoachRules.sessionMinutes() ?? defaultMinutes)
                Button {
                    appState.sessionManager.startSession(label: defaultLabel.isEmpty ? nil : defaultLabel,
                                                         plannedDurationMinutes: minutes)
                } label: {
                    Label(minutes.map { String(localized: "Start \($0) min focus") } ?? String(localized: "Start focus"),
                          systemImage: "play.fill")
                }
                .buttonStyle(.capsule(.primary, height: 36, fullWidth: true))
            }
        }
        // The clock runs only for a session or break, with the window in view.
        .repeating(every: .seconds(1),
                   while: isOnScreen && (appState.breakManager.current != nil || appState.sessionManager.currentSession != nil),
                   id: 0) { tickedAt = .now }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 10) { content() }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Theme.sidebarCard))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Theme.moduleStroke, lineWidth: 0.5))
    }

    private func lines(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.primaryText)
            Text(detail).font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.secondaryText)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.85)
        .truncationMode(.tail)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func roundButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Theme.primaryText)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Theme.control))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}
