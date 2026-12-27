import AppKit
import Foundation
import SwiftData

/// Single owner of the SwiftData container and the long-lived runtime services
/// (tracker, session manager, opt-out cache). Created once at app launch.
@MainActor
@Observable
final class AppState {
    let container: ModelContainer
    let permissions: PermissionsCoordinator
    let optOutCache: TitleOptOutCache
    let classifier: Classifier
    let tracker: ActivityTracker
    let sessionManager: SessionManager
    let notificationPresenter: NotificationPresenter
    /// The floating island; nil in the UI tests' copy.
    let island: IslandController?
    /// When a Focus's hold on cards was last checked against its filter.
    var lastFocusQuietCheck = Date.distantPast
    let escalationEngine: EscalationEngine
    /// Daily limits on sites and apps, counted all day.
    let limits: DailyLimitsEngine
    let calendarAutostart: CalendarAutostartCoordinator
    /// The one push a day, outside sessions.
    let push: PushCoordinator
    /// The day in one line, near its end.
    let evening: EveningCoordinator
    let breakManager: BreakManager
    let breakOverlay: BreakOverlayController
    /// Morning plan, evening wrap-up, auto-start offers, calls.
    let habits: HabitsCoordinator
    /// The session goal and the debrief after each session (Pro).
    let debriefs: DebriefCoordinator
    /// "Pick up where you left off".
    let pickUp: PickUpCoordinator
    let pickUpHotKey = PickUpHotKey()
    /// Waits on a tool: the card when the user reaches for a distraction in one.
    let waits: WaitCoordinator
    /// The block and daily-limit screens.
    let blockOverlay: BlockOverlayController
    /// Sessions on the calendar, the next meeting, reminders and the Git
    /// branch as goals.
    let integrations: IntegrationsCoordinator
    /// Free "Pause the tab": the site's tab shows a calm page while it's
    /// blocked, through the browser extension where it's connected and
    /// AppleScript elsewhere.
    let tabPause: TabPauseCoordinator
    let updater: UpdaterController
    /// The browser extension's connection (see ExtensionBridge).
    let extensionBridge: ExtensionBridge
    let insights = AIInsightsViewModel()
    let music = FocusMusic()
    /// Reads the store off the main thread for everything the menu shows.
    let stats: StatsStore
    /// The menu's numbers, refreshed in the background (`refreshMenuStats`);
    /// the menu only reads these.
    private(set) var menuStats = MenuStats()
    /// Insights as last loaded, so the pane opens on them instead of empty.
    var lastTodayInsights: TodayInsights?
    var lastWeekInsights: WeekInsights?
    var lastUsageRows: [UsageRow]?
    /// The window's pages as last loaded; read once when a page opens.
    @ObservationIgnored let windowPages = WindowPageCache()
    @ObservationIgnored private var menuStatsAt: Date = .distantPast
    @ObservationIgnored private var streakAt: Date = .distantPast
    @ObservationIgnored private var refreshingMenuStats = false
    /// The day by the new rules, as the panel last read it.
    private(set) var day: RidgeReport?
    @ObservationIgnored private var refreshingDay = false
    @ObservationIgnored private var refreshesDayAgain = false
    /// Summary of the session that just ended. The menu shows it until the
    /// user starts a break or another session, or it goes stale.
    var recap: SessionRecap?
    @ObservationIgnored var bestZoneCache: (at: Date, value: TimeInterval)?
    @ObservationIgnored var todaySpansCache: (at: Date, value: [DaySpan])?

    init() {
        let schema = Schema([
            Session.self,
            ActivityEvent.self,
            TitleOptOut.self,
            AppRule.self,
            DailyLimit.self,
        ])
        // The UI tests' copy never touches the real store.
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: UITestMode.isOn)
        do {
            self.container = try ModelContainer(for: schema, configurations: [config])
        } catch {
            // SwiftData failures at launch are unrecoverable for us; surface in the log.
            fatalError("Failed to create ModelContainer: \(error)")
        }

        let context = container.mainContext
        if UITestMode.isOn { UITestMode.seed(context) }
        let stats = StatsStore(container: container)
        self.stats = stats
        // Reclassified or erased events: the stats store's past-day totals are stale.
        NotificationCenter.default.addObserver(forName: .activityTotalsChanged, object: nil, queue: .main) { _ in
            Task { await stats.forgetPastDays() }
        }
        DefaultTitleOptOut.seedIfNeeded(in: context)
        DefaultRules.seedIfNeeded(in: context)

        let cache = TitleOptOutCache(context: context)
        let classifier = Classifier(context: context)
        let tracker = ActivityTracker(context: context, optOutCache: cache, classifier: classifier)
        let manager = SessionManager(context: context, tracker: tracker)
        // The UI tests' copy shows nothing, on the island or as a notification.
        let presenter = UITestMode.isOn ? NotificationPresenter(send: { _ in }) : NotificationPresenter()
        let blockOverlay = BlockOverlayController()
        let engine = EscalationEngine(presenter: presenter, overlay: blockOverlay)
        let limits = DailyLimitsEngine(context: context, notifier: presenter, overlay: blockOverlay,
                                       policy: { [weak engine] in engine?.policy ?? .standard },
                                       activeCap: { Entitlements.shared.dailyLimitCap })
        let bridge = ExtensionBridge()

        self.permissions = PermissionsCoordinator()
        self.optOutCache = cache
        self.classifier = classifier
        self.tracker = tracker
        self.sessionManager = manager
        self.notificationPresenter = presenter
        self.escalationEngine = engine
        self.limits = limits
        self.calendarAutostart = CalendarAutostartCoordinator(sessionManager: manager)
        self.push = PushCoordinator(defaults: UITestMode.defaults)
        self.evening = EveningCoordinator(defaults: UITestMode.defaults)
        let breaks = BreakManager()
        self.breakManager = breaks
        self.breakOverlay = BreakOverlayController()
        self.habits = HabitsCoordinator(sessions: manager, breaks: breaks, tracker: tracker,
                                        presenter: presenter, context: context)
        self.debriefs = DebriefCoordinator(context: context, isOptedOut: { [weak cache] in cache?.isOptedOut($0) ?? true },
                                            defaults: UITestMode.defaults)
        self.integrations = IntegrationsCoordinator()
        // The UI tests' copy never reaches other apps.
        let pickUpOpener = SystemPickUpOpener()
        let island = UITestMode.isOn ? nil : IslandController(surface: IslandPanelController())
        self.island = island
        presenter.island = island
        self.pickUp = PickUpCoordinator(opener: UITestMode.isOn ? NoPickUpOpener() : pickUpOpener,
                                        presenter: island.map { IslandPickUpPresenter(island: $0) })
        self.waits = WaitCoordinator(island: island)
        self.blockOverlay = blockOverlay
        // Starts Sparkle's updater + scheduled background checks.
        self.updater = UpdaterController()
        self.extensionBridge = bridge
        self.tabPause = TabPauseCoordinator(pauser: PreferringTabPauser(
            primary: ExtensionTabPauser(bridge: bridge), fallback: AppleScriptTabPauser()))

        // Hydrate engine config from persisted prefs.
        let defaults = UserDefaults.standard
        engine.silenceThreshold = TimeInterval(
            defaults.object(forKey: SettingsKeys.Escalation.silenceThreshold) as? Int
                ?? Constants.Escalation.defaultSilenceSeconds
        )
        engine.notifyThreshold = TimeInterval(
            defaults.object(forKey: SettingsKeys.Escalation.notifyThreshold) as? Int
                ?? Constants.Escalation.defaultNotifySeconds
        )
        engine.blockThreshold = TimeInterval(
            defaults.object(forKey: SettingsKeys.Escalation.blockThreshold) as? Int
                ?? Constants.Escalation.defaultBlockSeconds
        )
        engine.notifyCooldown = TimeInterval(
            defaults.object(forKey: SettingsKeys.Escalation.cooldown) as? Int
                ?? Constants.Escalation.defaultCooldownSeconds
        )
        engine.strictMode = defaults.bool(forKey: SettingsKeys.Escalation.strictMode)
        engine.wander = WanderOff.load()

        // Wire per-tick hooks: planned-duration auto-stop and escalation feed.
        // Escalation must NOT fire while paused — `currentSession` is non-nil
        // during a pause but the user has explicitly opted out of being nagged.
        tracker.onTick = { [weak manager, weak engine, weak tracker, weak blockOverlay, weak self] in
            manager?.checkPlannedDuration()
            // Drive break expiration off the same tick.
            self?.breakManager.checkExpiration()
            // Daily limits count all day, sessions and breaks included, and
            // go first so a used-up limit can't be passed as a drift.
            self?.limits.observe(snapshot: tracker?.currentSnapshot,
                                 counting: tracker?.isFrontmostSelf == false && tracker?.isAway == false,
                                 awaySince: tracker?.isAway == true ? tracker?.lastActiveAt : nil)
            if let snap = tracker?.currentSnapshot {
                let inActiveSession = manager?.currentSession != nil
                    && manager?.currentSession?.pausedAt == nil
                let onBreak = self?.breakManager.isOnBreak ?? false
                // EscalationEngine stays silent during a break —
                // interruptions defeat the point.
                // Time in FocusGuard's own windows never counts as drift:
                // the engine sees a neutral moment, which resets any streak.
                let observed = tracker?.isFrontmostSelf == true ? snap.asNeutral(at: .now) : snap.observed(at: .now)
                // The drift block puts FocusGuard in front itself; the drift
                // goes on behind it, and the screen counts it ("Drifted 1:42").
                var behindDriftBlock = false
                if tracker?.isFrontmostSelf == true, case .drift = blockOverlay?.current?.reason { behindDriftBlock = true }
                if !onBreak {
                    if !behindDriftBlock { engine?.observe(snapshot: observed, isInSession: inActiveSession) }
                }
            }
            if let self, !UITestMode.isOn {
                let moment = self.pushMoment()
                self.push.observe(moment)
                self.evening.tick(now: moment.now, isFree: !moment.isElsewhere && !self.tracker.isAway && !self.tracker.isSuspended
                                      && IdleMonitor.secondsSinceInput() < PushRules.present)
            }
            self?.habits.tick()
            self?.integrations.tick()
            self?.maybeAutoPauseOrResume()
            self?.extensionBridge.tick()
            if let self, FeatureFlags.pickUp { self.pickUp.observe(self.pickUpMoment()) }
            if let self, FeatureFlags.waits, !UITestMode.isOn { self.waits.observe(self.waitMoment()) }
        }
        // Every second while something is timed to the second or FocusGuard
        // is on screen; otherwise tracking follows events (see TrackingCadence).
        tracker.needsSecondTicks = { [weak self] in self?.needsSecondTicks ?? true }

        // Session boundaries: reset escalation, prompt for break, send notif.
        manager.onSessionStarted = { [weak self, weak manager] in
            self?.recap = nil
            self?.breakOverlay.endOffer()
            self?.debriefs.sessionStarted(manager?.currentSession)
            if let session = manager?.currentSession { DecisionLog.shared.sessionStarted(session.id, goal: session.goal) }
            self?.analyzerSessionStarted(manager?.currentSession)
            self?.integrationsSessionStarted(manager?.currentSession)
            SystemFocusBridge.onSessionStarted()
            if FeatureFlags.music { self?.music.sessionStarted() }
        }
        manager.onSessionPauseChanged = { [weak self] paused in
            if FeatureFlags.music { if paused { self?.music.sessionPaused() } else { self?.music.sessionResumed() } }
            // Resumed, by anyone: a pause after this one is the user's own.
            if !paused { self?.autoPausedAt = nil }
        }
        manager.onSessionEnded = { [weak engine, weak self] session in
            engine?.resetForSessionEnd()
            self?.autoPausedAt = nil
            self?.tabPause.sessionEnded()
            SystemFocusBridge.onSessionEnded()
            guard let self else { return }
            if FeatureFlags.music { self.music.sessionEnded() }
            self.recap = SessionRecap(session: session, bestZoneToday: self.bestZoneToday(fresh: true))
            self.debriefs.sessionEnded(session)
            // A test copy shares the real app's settings, and its calendar with them.
            if !UITestMode.isOn { Task { await self.integrations.sessionEnded(session) } }
            self.presentSessionComplete(for: session)
            self.island?.notePause()
        }

        breakManager.onBreakCompleted = { [weak self] in
            // Its own screen says so while that's up: never that and a card.
            guard let self, !breakOverlay.breakRanOut() else { return }
            notificationPresenter.presentBreakOver(breakMinutes: breakManager.lastCompletedMinutes)
        }
        breakManager.onBreakEnded = { [weak self] in
            if self?.breakOverlay.isOffering == false {
                self?.breakOverlay.dismiss()
                self?.island?.notePause()
            }
            // A calendar event that came up during the break starts now.
            self?.calendarAutostart.reevaluate()
        }
        self.calendarAutostart.isOnBreak = { [weak breaks] in breaks?.isOnBreak ?? false }

        // The block screen reads the live session and acts on it.
        blockOverlay.contextProvider = { [weak self] in self?.blockContext(left: $0) }
        blockOverlay.backToAppProvider = { [weak self] in self?.backToAppName() }
        classifier.isBlockListLocked = { [weak self] in self?.isStrictLocked ?? false }
        smartCategories.attach(tracker: tracker)
        blockOverlay.onBackToWork = { [weak self] in
            DecisionLog.shared.record(.block, "backToWork")
            self?.backToWork()
        }
        blockOverlay.onAllowForSession = { [weak self] in
            DecisionLog.shared.record(.block, "forWork")
            self?.allowCurrentDriftForSession()
        }
        blockOverlay.onPresent = { [weak self] request in
            DecisionLog.shared.record(.block, "shown")
            self?.pauseTab(behind: request)
        }
        blockOverlay.onLetThrough = { [weak self] in
            DecisionLog.shared.record(.block, "letThrough")
            self?.tabPause.letThrough()
        }
        wireMoments(blockOverlay: blockOverlay)

        // Browser extension: its tab reports replace AppleScript while it's
        // connected; its block pages follow the preset, the daily limits and
        // the escalation engine's passes.
        tracker.extensionTab = { [weak bridge] id in bridge?.tab(forBrowser: id) }
        bridge.onTabChange = { [weak tracker] in tracker?.lookSoon() }
        bridge.presetProvider = { [weak engine] in engine?.presetInForce() ?? .standard }
        bridge.stepsInProvider = { [weak engine] in engine?.stepsIn() ?? true }
        bridge.limitsProvider = { [weak limits] in limits?.activeStatuses ?? [] }
        bridge.extraTimeHandler = { [weak limits] id in limits?.takeExtraTime(for: id) ?? false }
        bridge.grantEnginePass = { [weak engine] snapshot in engine?.takePass(for: snapshot) }

        tabPause.isEnabled = defaults.object(forKey: SettingsWindowKey.pauseTab) as? Bool ?? true
        // The UI tests' copy runs beside the real app: it neither tracks nor
        // talks to the browser extension, Notification Center or the
        // calendar.
        if !UITestMode.isOn {
            wireNotifications()
            wireIsland()
            wireIntegrations()
            if FeatureFlags.pickUp { wirePickUp(opener: pickUpOpener) }
            if FeatureFlags.waits { wireWaits() }
            wirePush()
            wireEvening()
            tracker.start()
            bridge.start(appState: self)
        }
        setupAutoPauseObservers()
        watchPlan()

        // One-time cleanup of pre-fix idle events (loginwindow / screensaver)
        // that the old tracker counted as activity.
        HistoricalCleanup.runIfNeeded(context: context)
        SelfTrackingCleanup.runIfNeeded(context: context)

        // Apply retention policy on launch, then once a day while running.
        RetentionPolicy.prune(context: context)
        Timer.scheduledTimer(withTimeInterval: 24 * 60 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                RetentionPolicy.prune(context: self.container.mainContext)
                self.noteRules()
            }
        }

        // "Share week" posts .openShareComposer.
        ShareComposerWindow.shared.observe(self)

        // The UI tests' copy stops here: the widgets' shared snapshot and the
        // coach's notes belong to the real app.
        guard !UITestMode.isOn else { return }

        // Well after launch, so it never competes with it.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            self?.noteRules()
        }

        // Shortcuts, Siri, Spotlight, the Focus filter, the widgets and the
        // Control Center control act on this state.
        SurfaceHost.attach(self)
        // The weekly coach's experiments act through the limits and settings.
        WeeklyCoach.shared.attach(self)
        // So do the Analyzer's, on their On days.
        FocusAnalyzer.shared.attach(self)
    }

    /// The plan changing (a trial starting or ending, a licence) turns limits
    /// beyond Free's on or off straight away.
    private func watchPlan() {
        withObservationTracking {
            _ = Entitlements.shared.plan
        } onChange: { [weak self] in
            // Called before the change lands: read it on the next turn.
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.limits.planChanged()
                    self?.watchPlan()
                }
            }
        }
    }

    /// The day as the new panel draws it, read again at most every 10 s while
    /// it's open. Never waits.
    func refreshDay(now: Date = .now, force: Bool = false) {
        guard force || now.timeIntervalSince(day?.at ?? .distantPast) >= 10 else { return }
        guard !refreshingDay else {
            // Something changed while a read was under way: read once more after it.
            if force { refreshesDayAgain = true }
            return
        }
        refreshingDay = true
        Task {
            let report = await readDay(now: now)
            if day != report { day = report }
            refreshingDay = false
            if refreshesDayAgain {
                refreshesDayAgain = false
                refreshDay(force: true)
            }
        }
    }

    /// The user's day up to `now`, read afresh.
    func readDay(now: Date) async -> RidgeReport {
        let runs = WaitLog.shared.runs, waits = WaitLog.shared.records, memory = RidgeMemory.load()
        // Something the user said is neither, anywhere, isn't asked about again.
        let settled = memory.leftAlone.union(userRules().filter { $0.classification == .neutral }.map(\.pattern))
        return await stats.ridge(now: now, runs: runs, waits: waits, leftAlone: settled, mayAsk: memory.mayAsk(now: now))
    }

    /// Once a day, how the day's rules do on the real days, as counts in the
    /// decision log. Nothing shows them yet: this is how they're watched.
    func noteRules(now: Date = .now) {
        let log = DecisionLog.shared
        guard log.isKept, !log.entries.contains(where: { $0.kind == .rules && Calendar.current.isDate($0.at, inSameDayAs: now) }) else { return }
        let runs = WaitLog.shared.runs, waits = WaitLog.shared.records
        Task {
            let report = await stats.ridge(now: now, runs: runs, waits: waits)
            log.record(.rules, "checked", detail: report.logLine)
        }
    }

    /// Refreshes `menuStats` in the background, at most every 5 s (the
    /// streak every 5 min). The menu calls this every tick; it never waits.
    func refreshMenuStats(force: Bool = false) {
        let now = Date()
        if force { prefetchPanes(now: now) }
        guard !refreshingMenuStats, force || now.timeIntervalSince(menuStatsAt) >= 5 else { return }
        refreshingMenuStats = true
        let includeStreak = force || now.timeIntervalSince(streakAt) >= 300
        Task {
            let update = await stats.menuStats(now: now, includeStreak: includeStreak)
            var next = menuStats
            next.today = update.today
            next.spans = update.spans
            next.bestZone = update.bestZone
            if let streak = update.streak {
                next.streak = streak
                streakAt = now
            }
            if next != menuStats { menuStats = next }
            menuStatsAt = now
            refreshingMenuStats = false
        }
    }

    /// Loads Insights and Apps & sites in the background the first time the
    /// menu opens, so even their first opening slides in with data.
    private func prefetchPanes(now: Date) {
        guard lastTodayInsights == nil || lastUsageRows == nil else { return }
        Task {
            if lastTodayInsights == nil { lastTodayInsights = await stats.today(now: now) }
            if lastUsageRows == nil {
                lastUsageRows = await stats.usageRows(from: Calendar.current.startOfDay(for: now), to: now, limit: 40)
            }
        }
    }

    /// A session from a summary built off the main thread.
    func session(_ id: PersistentIdentifier) -> Session? {
        container.mainContext.model(for: id) as? Session
    }

    /// Computed: total seconds tracked today across all events.
    var todayTrackedSeconds: TimeInterval {
        todayBreakdown.total
    }

    var todayEventCount: Int {
        let calendar = Calendar.current
        let startOfDay = calendar.startOfDay(for: .now)
        let descriptor = FetchDescriptor<ActivityEvent>(
            predicate: #Predicate { $0.endedAt >= startOfDay }
        )
        return (try? container.mainContext.fetchCount(descriptor)) ?? 0
    }

    /// (focus, neutral, distraction) seconds today, plus their total.
    /// Cached for 5s to keep popover redraws cheap.
    private var cachedBreakdown: BreakdownSnapshot?
    private var lastBreakdownAt: Date?

    var todayBreakdown: BreakdownSnapshot {
        if let last = lastBreakdownAt, let cached = cachedBreakdown,
           Date().timeIntervalSince(last) < 5 {
            return cached
        }
        let calendar = Calendar.current
        let startOfDay = calendar.startOfDay(for: .now)
        let descriptor = FetchDescriptor<ActivityEvent>(
            predicate: #Predicate { $0.endedAt >= startOfDay }
        )
        let events = (try? container.mainContext.fetch(descriptor)) ?? []
        var focus: TimeInterval = 0, neutral: TimeInterval = 0, distraction: TimeInterval = 0
        for e in events {
            let start = max(e.startedAt, startOfDay)
            let dur = max(0, e.endedAt.timeIntervalSince(start))
            switch e.classification ?? .neutral {
            case .focus:       focus += dur
            case .neutral:     neutral += dur
            case .distraction: distraction += dur
            }
        }
        let snap = BreakdownSnapshot(focus: focus, neutral: neutral, distraction: distraction)
        cachedBreakdown = snap
        lastBreakdownAt = .now
        return snap
    }

    /// Tracked seconds for each of the last 7 days, oldest first.
    /// Cached for 30s to keep the menu bar tick cheap.
    private var cachedWeek: [TimeInterval] = Array(repeating: 0, count: 7)
    private var lastWeekFetchAt: Date?
    private var cachedWeekBreakdowns: [DailyBreakdown] = []
    private var lastWeekBreakdownsAt: Date?

    /// Last 7 days as classification-split breakdowns, oldest first. Used by
    /// the popover/Home week chart that stacks focus/neutral/distraction.
    var weekDailyBreakdowns: [DailyBreakdown] {
        if let last = lastWeekBreakdownsAt, Date().timeIntervalSince(last) < Constants.Cache.weekStatsTTL,
           !cachedWeekBreakdowns.isEmpty {
            return cachedWeekBreakdowns
        }
        let calendar = Calendar.current
        let endOfToday = calendar.startOfDay(1, from: .now)
        let from = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: .now)) ?? .now
        let result = ReportBuilder(context: container.mainContext)
            .dailyBreakdowns(from: from, to: endOfToday)
        cachedWeekBreakdowns = result
        lastWeekBreakdownsAt = .now
        return result
    }

    var weekTrackedSeconds: [TimeInterval] {
        if let last = lastWeekFetchAt, Date().timeIntervalSince(last) < 30 {
            return cachedWeek
        }
        let calendar = Calendar.current
        let context = container.mainContext
        var out: [TimeInterval] = []
        for offset in (0..<7).reversed() {
            let day = calendar.date(byAdding: .day, value: -offset, to: .now) ?? .now
            let dayStart = calendar.startOfDay(for: day)
            let dayEnd = calendar.startOfDay(1, from: dayStart)
            let descriptor = FetchDescriptor<ActivityEvent>(
                predicate: #Predicate { $0.endedAt >= dayStart && $0.startedAt < dayEnd }
            )
            let events = (try? context.fetch(descriptor)) ?? []
            let total = events.reduce(0.0) {
                let start = max($1.startedAt, dayStart)
                let end = min($1.endedAt, dayEnd)
                return $0 + max(0, end.timeIntervalSince(start))
            }
            out.append(total)
        }
        cachedWeek = out
        lastWeekFetchAt = .now
        return out
    }

    /// Average tracked seconds across the last 7 days excluding today.
    var weeklyAverageSeconds: TimeInterval {
        let week = weekTrackedSeconds
        let prior = week.dropLast()  // exclude today
        guard !prior.isEmpty else { return 0 }
        return prior.reduce(0, +) / Double(prior.count)
    }

    /// Average FOCUS seconds across the last 7 days excluding today.
    /// Used by the popover hero's "vs avg" delta so the comparison matches
    /// the metric we're displaying (focus minutes, not total tracked).
    /// Cached for `Constants.Cache.weekStatsTTL` to keep the popover tick cheap.
    private var cachedWeeklyAvgFocus: TimeInterval = 0
    private var lastWeeklyAvgFocusAt: Date?

    var weeklyAverageFocusSeconds: TimeInterval {
        if let last = lastWeeklyAvgFocusAt,
           Date().timeIntervalSince(last) < Constants.Cache.weekStatsTTL {
            return cachedWeeklyAvgFocus
        }
        let calendar = Calendar.current
        let context = container.mainContext
        var perDayFocus: [TimeInterval] = []
        for offset in 1...6 {  // exclude today
            let day = calendar.date(byAdding: .day, value: -offset, to: .now) ?? .now
            let dayStart = calendar.startOfDay(for: day)
            let dayEnd = calendar.startOfDay(1, from: dayStart)
            let focusRaw = Classification.focus.rawValue
            let descriptor = FetchDescriptor<ActivityEvent>(
                predicate: #Predicate {
                    $0.endedAt >= dayStart && $0.startedAt < dayEnd && $0.classificationRaw == focusRaw
                }
            )
            let events = Persistence.fetch(context, descriptor)
            let total = events.reduce(0.0) {
                let s = max($1.startedAt, dayStart)
                let e = min($1.endedAt, dayEnd)
                return $0 + max(0, e.timeIntervalSince(s))
            }
            perDayFocus.append(total)
        }
        let avg = perDayFocus.isEmpty ? 0 : perDayFocus.reduce(0, +) / Double(perDayFocus.count)
        cachedWeeklyAvgFocus = avg
        lastWeeklyAvgFocusAt = .now
        return avg
    }

    // MARK: - Break helpers

    /// Pomodoro-style scale: 25→5, 50→10, 90→20. Falls back to 5 for tiny
    /// custom sessions, 20 for anything > 90.
    nonisolated static func suggestedBreakMinutes(forSessionMinutes mins: Int) -> Int {
        switch mins {
        case ..<35:  return 5
        case ..<70:  return 10
        case ..<105: return 15
        default:     return 20
        }
    }

    /// Public so menu-bar/popover code can also start a break manually later.
    func startBreak(durationMinutes: Int, startedAt: Date = .now) {
        recap = nil
        // The last break's card: this one ends with its own.
        island?.remove(key: "breakOver")
        breakManager.startBreak(durationMinutes: durationMinutes, startedAt: startedAt)
        breakOverlay.present(breakManager: breakManager)
    }

    // MARK: - Auto-pause

    /// Set when WE auto-paused — distinguishes from a user-initiated pause so
    /// we know when it's safe to auto-resume. Cleared on stop and on any resume.
    private var autoPausedAt: Date?
    /// When the screens went off or locked, until they're back. The tracker's
    /// looks can't tell by then: input a minute old still looks like someone there.
    private var screensOffAt: Date?
    private var workspaceObservers: [NSObjectProtocol] = []
    private let autoPauseIdleSeconds: TimeInterval = 300  // 5 min

    private func setupAutoPauseObservers() {
        let center = NSWorkspace.shared.notificationCenter
        let lock = center.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.screensWentOff(reason: "screens slept") }
        }
        let unlock = center.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.screensCameBack() }
        }
        let sessionLock = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.screensWentOff(reason: "screen locked") }
        }
        let sessionUnlock = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.screensCameBack() }
        }
        workspaceObservers = [lock, unlock, sessionLock, sessionUnlock]
    }

    /// Called from the tracker tick — auto-pause when no event has ended in
    /// `autoPauseIdleSeconds`, auto-resume when activity resumes.
    func maybeAutoPauseOrResume() {
        guard let session = sessionManager.currentSession else { return }
        // Screens off or locked: nothing to go by until they're back, or until
        // input since then says a wake-up notification went missing.
        if let off = screensOffAt {
            guard tracker.secondsSinceInput() < Date().timeIntervalSince(off) else { return }
            screensOffAt = nil
        }
        // Don't touch a user-initiated pause.
        if session.pausedAt != nil && autoPausedAt == nil { return }

        // Recent activity? Use the tracker's last snapshot timestamp.
        let lastObserved = tracker.lastActiveAt ?? tracker.currentSnapshot?.observedAt ?? .distantPast
        let idle = Date().timeIntervalSince(lastObserved)

        if session.pausedAt == nil, idle >= autoPauseIdleSeconds {
            autoPauseIfActive(reason: "idle \(Int(idle))s", since: lastObserved)
        } else if let _ = session.pausedAt, autoPausedAt != nil, idle < 30 {
            autoResumeIfWePaused()
        }
    }

    private func screensWentOff(reason: String) {
        screensOffAt = .now
        autoPauseIfActive(reason: reason)
    }

    private func screensCameBack() {
        screensOffAt = nil
        autoResumeIfWePaused()
    }

    private func autoPauseIfActive(reason: String, since: Date = .now) {
        guard let session = sessionManager.currentSession,
              session.pausedAt == nil else { return }
        sessionManager.pauseSession(at: since)
        autoPausedAt = .now
    }

    private func autoResumeIfWePaused() {
        guard autoPausedAt != nil,
              let session = sessionManager.currentSession,
              session.pausedAt != nil else { return }
        // Gone too long: it ends where it paused rather than picking up.
        if sessionManager.endIfPausedTooLong() { return }
        sessionManager.resumeSession()
        autoPausedAt = nil
    }

    // MARK: - Streak

    private var cachedStreak: Int = 0
    private var lastStreakAt: Date?

    /// Consecutive days hitting the focus goal, walking back from yesterday.
    /// Cached for 5 min — popover redraws on every tick, this query touches
    /// 60 days of events.
    var currentStreak: Int {
        if let last = lastStreakAt, Date().timeIntervalSince(last) < 300 {
            return cachedStreak
        }
        let value = StreakCalculator(context: container.mainContext).currentStreak()
        cachedStreak = value
        lastStreakAt = .now
        return value
    }
}
