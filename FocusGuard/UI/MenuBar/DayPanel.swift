import SwiftUI

/// The menu's column, drawn around the day: the picture, one line about now,
/// one thing to do. The panes stay one click away at the bottom; "…" has only
/// what's needed now and then.
struct DayPanel: View {
    @Bindable var appState: AppState
    let phase: MenuPhase
    let now: Date
    /// 0 is a session with no end.
    @Binding var minutes: Int
    @Binding var pane: MenuPane?
    @Binding var musicOpen: Bool
    @Binding var goal: String
    let goalSuggestions: [GoalSuggestion]
    let start: () -> Void
    let onOpenMain: (MainTab) -> Void
    let dismiss: () -> Void
    var apps: AppsMenuLight?
    var insights: InsightsMenuLight?

    @AppStorage(DayPanel.classicKey) private var classic = false
    @AppStorage("menu.lastSessionMinutes", store: UITestMode.defaults) private var lastMinutes = 0
    @AppStorage(SessionDefaultsKey.durationMinutes) private var defaultMinutes = 50
    @AppStorage(SessionDefaultsKey.label) private var defaultLabel = ""
    var entitlements: Entitlements = .shared
    @State private var showsRuler = false
    /// The length it opened on. While that's still picked, a better one may
    /// take its place (the day has been read, a meeting came up); one the
    /// user picked stays until they start.
    @State private var offered = 0
    @State private var showsDebriefOffer = false
    @State private var showsGoal = false
    @State private var risen = 1.0
    @ReduceMotion private var reduceMotion

    /// The panel from before this one, for whoever wants it back.
    static let classicKey = "menu.classic"

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DayLitSky(sky: DaySky(words: words, report: report, now: now, preview: preview, risen: risen, goalReached: worked >= goalSeconds),
                      lights: lights)
            Group {
                switch phase {
                case .ready:                        ready
                case .session(let session, let drift): running(session, drift: drift)
                case .recap(let recap):             finished(recap)
                case .onBreak(let state):           resting(state)
                }
            }
            if FeatureFlags.music, !appState.music.availableServices.isEmpty { musicRow }
            footer
        }
        .onAppear(perform: rise)
        .onChange(of: OnScreen.shared.menuShownAt) {
            rise()
            if minutes == offered { offer() }
        }
        .onChange(of: suggested, initial: true) { if minutes == offered || offered == 0 { offer() } }
        .onChange(of: goal, initial: true) { if !goal.isEmpty { showsGoal = true } }
        .onChange(of: appState.sessionManager.currentSession?.id) {
            showsGoal = false
            showsDebriefOffer = false
            offer()
        }
    }

    // MARK: - The day

    /// What the open pane is pointing at.
    private var lights: (@MainActor () -> [RidgeTrace.Span])? {
        switch pane {
        case .apps:     return apps.map { apps in { apps.lights } }
        case .insights: return insights.map { insights in { insights.lights } }
        default:        return nil
        }
    }

    private var report: RidgeReport? { appState.day }
    private var worked: TimeInterval { report?.today.worked ?? appState.menuStats.today.focus }
    /// The goal of the user's own day: at 1:00 that's still yesterday's.
    private var goalSeconds: TimeInterval { FocusGoal.seconds(on: report?.today.day ?? now) }
    private var known: RidgeKnown { report?.known ?? RidgeKnown() }

    private var words: DayPanelWords {
        switch phase {
        case .ready:
            return .ready(worked: worked, goal: goalSeconds)
        case .session(let session, let drift):
            if appState.habits.currentCall == nil, let drift {
                let away = report?.away(since: drift.since, now: now, runs: WaitLog.shared.runs)
                return .drifted(away: away?.seconds ?? now.timeIntervalSince(drift.since), unbroken: away?.held,
                                working: appState.waits.working(since: drift.since, now: now))
            }
            let ran = appState.sessionManager.runningSeconds(for: session, now: now)
            let shown = session.plannedDurationMinutes.map { Double($0 * 60) - ran } ?? ran
            return .session(shown: shown, ran: ran, unbroken: report?.unbroken, paused: session.pausedAt != nil)
        case .recap(let recap):
            let paused = recap.session.pausedSeconds
            return .done(ran: recap.endedAt.timeIntervalSince(recap.startedAt) - paused, worked: worked, goal: goalSeconds)
        case .onBreak(let state):
            let left = state.remaining(now: now)
            return .rest(left: left, until: now.addingTimeInterval(left))
        }
    }

    private var preview: Double {
        guard case .ready = phase else { return 0 }
        return Double(minutes)
    }

    private func rise() {
        guard !reduceMotion else { return risen = 1 }
        risen = 0
        withAnimation(.spring(response: 0.7, dampingFraction: 0.8)) { risen = 1 }
    }

    /// Opens on the experiment's length while one runs, then the one the user
    /// really finishes. Until that's known: the last one, or the one set in
    /// Settings, cut short for a meeting.
    private func offer() {
        offered = CoachRules.sessionMinutes() ?? DayPanelWords.opening(suggested: suggested, usual: lastMinutes > 0 ? lastMinutes : defaultMinutes,
                                                                       call: meeting?.start, now: now)
        minutes = offered
        showsRuler = false
    }

    // MARK: - Ready

    private var meeting: NextMeeting? {
        appState.integrations.nextMeeting.flatMap { $0.start > now && $0.start.timeIntervalSince(now) < 3 * 3600 ? $0 : nil }
    }

    private var suggested: RidgeKnown.Suggestion { known.suggestion(untilCall: meeting?.start.timeIntervalSince(now)) }

    @ViewBuilder private var ready: some View {
        let limit = appState.menuLimit()
        if let limit {
            LimitModule(status: limit, policy: appState.limits.policy(for: limit), pausesTab: appState.limitPausesTab(limit), now: now,
                        onExtraTime: { appState.limits.takeExtraTime(for: limit.id) }, onChange: { pane = .settings })
                .id(limit.id)
        }
        if let offer = appState.habits.autoStartOffer {
            let length = max(minutes, RulerMath.snap(Double(offer.focusMinutes(now: now) + 10)))
            AutoStartModule(offer: offer, minutes: length, now: now,
                            onStart: { appState.acceptAutoStartOffer(minutes: length) },
                            onNotNow: { appState.habits.dismissAutoStartOffer() },
                            onStop: { appState.habits.stopOfferingAutoStart() })
        }
        if let meeting, meeting.isShown(at: now) { NextMeetingRow(meeting: meeting, now: now) }
        if FeatureFlags.debrief, showsGoal, !entitlements.isUnlocked(.debrief) {
            LockedProRow(feature: .debrief, title: String(localized: "Add a goal for this session"),
                         detail: String(localized: "Say what the session is for. When it ends, the debrief checks whether you got there."),
                         systemImage: "scope")
        } else if FeatureFlags.debrief, showsGoal {
            SessionGoalField(goal: $goal, suggestions: goalSuggestions, onPick: { suggestion in
                appState.integrations.goalPicked(suggestion)
                DecisionLog.shared.notePicked(kind: suggestion.logKind, position: goalSuggestions.firstIndex(of: suggestion) ?? 0,
                                              text: suggestion.text)
            }, onSubmit: start)
        }
        DayLengths(minutes: $minutes, known: known, suggested: suggested, own: offered, call: meeting?.start, now: now, showsRuler: showsRuler)
        DayButton(title: String(localized: "Start focus"), look: .go, action: start)
    }

    // MARK: - In a session

    @ViewBuilder private func running(_ session: Session, drift: DriftInfo?) -> some View {
        let isPaused = session.pausedAt != nil
        if let goal = session.goal, !goal.isEmpty { GoalLine(goal: goal) }
        if let call = appState.habits.currentCall {
            CallModule(call: call, paused: isPaused) { appState.pauseUntilCallEnds() }
        } else if let drift {
            let away = max(0, Int(now.timeIntervalSince(drift.since)))
            let wait = max(0, appState.escalationEngine.forWorkWait - away)
            DayButton(title: appState.backToAppName().map { String(localized: "Back to \($0)") } ?? String(localized: "Back to work"), look: .go) {
                appState.backToWork()
                dismiss()
            }
            HStack(spacing: 8) {
                DayButton(title: String(localized: "End now"), look: .quiet, height: 36) { appState.sessionManager.stopSession() }
                DayButton(title: wait > 0 ? String(localized: "It's for work · \(wait) s") : String(localized: "It's for work"), look: .quiet, height: 36) {
                    appState.allowCurrentDriftForSession()
                }
                .disabled(wait > 0)
                .help("Stop nudging about \(drift.displayName) until this session ends.")
            }
            if let blocksAt = drift.blocksAt, blocksAt > now {
                let left = Int(blocksAt.timeIntervalSince(now).rounded(.up))
                note(drift.pausesTab ? String(localized: "\(drift.displayName) pauses in \(left) s", comment: "A site, then seconds")
                                     : String(localized: "The screen blocks in \(left) s"))
            } else {
                note(String(localized: "\(drift.displayName) for \(SessionClock.format(Double(away)))", comment: "A site or app the user drifted to, then how long: x.com for 0:36"))
            }
        }
        if drift == nil || appState.habits.currentCall != nil {
            HStack(spacing: 8) {
                DayButton(title: String(localized: "End now"), look: .quiet) { appState.sessionManager.stopSession() }
                    .frame(width: 112)
                DayButton(title: isPaused ? String(localized: "Resume", comment: "Verb: button that resumes the session")
                                          : String(localized: "Pause", comment: "Verb: button that pauses the session"), look: isPaused ? .go : .strong) {
                    if isPaused { appState.sessionManager.resumeSession() } else { appState.sessionManager.pauseSession() }
                }
            }
        }
    }

    // MARK: - After one

    @ViewBuilder private func finished(_ recap: SessionRecap) -> some View {
        if FeatureFlags.taskGoals, entitlements.isUnlocked(.taskGoals), let goal = recap.session.goal, let link = appState.integrations.taskLinks[recap.session.id] {
            let id = recap.session.id
            TaskGoalCard(goal: goal, verdict: recap.session.goalVerdict, link: link, note: appState.integrations.tickNotes[id],
                         onVerdict: { appState.debriefs.correct(recap.session, to: $0) },
                         onUndo: { Task { await appState.integrations.undoTick(session: id) } },
                         onTick: { Task { await appState.integrations.tickOff(session: id) } })
        }
        if showsDebriefOffer, !entitlements.isUnlocked(.debrief) {
            LockedProRow(feature: .debrief, title: String(localized: "Debrief this session"),
                         detail: String(localized: "What you did, where you drifted, and one thing to try next time."), systemImage: "sparkles",
                         onTrialStarted: {
                             appState.debriefs.write(for: recap.session)
                             pane = .debrief
                         })
        }
        if FeatureFlags.taskGoals, entitlements.isUnlocked(.taskGoals), let next = appState.integrations.nextTasks[recap.session.id] {
            NextTaskRow(item: next, minutes: minutes) { start(task: next) }
        }
        note(DayPanelWords.recap(longest: recap.longestZone, focused: recap.focused, drift: recap.topDrift))
        HStack(spacing: 8) {
            DayButton(title: String(localized: "Go again", comment: "Button: another session like the last"), look: .quiet) {
                appState.sessionManager.startSession(label: recap.session.label, plannedDurationMinutes: recap.plannedMinutes)
            }
            .frame(width: 112)
            .help(recap.plannedMinutes.map { DayPanelWords.duration(Double($0 * 60)) } ?? String(localized: "Open-ended"))
            DayButton(title: String(localized: "Take \(recap.suggestedBreakMinutes)", comment: "Button: a break of this many minutes"), look: .strong) {
                appState.startBreak(durationMinutes: recap.suggestedBreakMinutes)
            }
            .accessibilityLabel("Take a \(recap.suggestedBreakMinutes)-minute break")
        }
        Button { appState.recap = nil } label: {
            Text("Pick another length")
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Starts on the next task: it's the new session's goal.
    private func start(task item: TaskItem) {
        goal = String(item.title.prefix(SessionGoal.maxLength))
        appState.integrations.pick(item)
        start()
    }

    /// The next one's length, from a break.
    private var afterBreak: Int { minutes > 0 ? minutes : defaultMinutes }

    @ViewBuilder private func resting(_ state: BreakState) -> some View {
        HStack(spacing: 8) {
            DayButton(title: String(localized: "5 more min"), look: .quiet) { appState.breakManager.extend(byMinutes: 5) }
                .frame(width: 112)
            DayButton(title: String(localized: "End break"), look: .strong) { appState.breakManager.skip() }
                .disabled(!appState.breakManager.canEndEarly)
        }
        note(BreakTips.tip(for: state.startedAt))
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12).monospacedDigit())
            .foregroundStyle(Theme.secondaryText)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }

    // MARK: - Music and the rest

    private var musicRow: some View {
        let music = appState.music, track = music.player.nowPlaying, playlist = music.selected
        var idle = playlist == nil ? String(localized: "Pick a playlist") : String(localized: "Nothing playing")
        if playlist != nil, case .ready = phase { idle = String(localized: "Starts with your session") }
        let line = track?.artist ?? idle
        return DayMusicRow(cover: track?.artworkURL ?? playlist?.imageURL, title: track?.title ?? playlist?.title ?? String(localized: "Music"),
                           line: line, isPlaying: track?.isPlaying == true, isOpen: musicOpen, onOpen: { musicOpen.toggle() },
                           onPlay: track == nil && playlist == nil ? nil : {
                               if track != nil {
                                   music.player.togglePlayPause()
                               } else if let playlist {
                                   music.play(playlist.uri, inSession: appState.sessionManager.currentSession != nil)
                               }
                           }, onNext: track == nil ? nil : { music.player.next() })
    }

    private var footer: some View {
        DayFooter(pane: $pane, onDay: {
            dismiss()
            onOpenMain(.home)
        }) { more }
    }

    /// Everything the panel used to show at once.
    @ViewBuilder private var more: some View {
        switch phase {
        case .ready:
            if showsRuler {
                Button("Back to four lengths") { offer() }
            } else {
                Button("Another length…") {
                    if minutes <= 0 { minutes = suggested.minutes }
                    showsRuler = true
                }
            }
            if FeatureFlags.debrief { Button("Say what it's for…") { showsGoal = true } }
        case .session(let session, let drift):
            if drift != nil, appState.habits.currentCall == nil { Button("Pause") { appState.sessionManager.pauseSession() } }
            if session.plannedDurationMinutes != nil {
                Button("5 more min") { appState.sessionManager.extendSession(byMinutes: 5) }
            }
        case .recap:
            if FeatureFlags.debrief {
                Button("How it went") { if entitlements.isUnlocked(.debrief) { pane = .debrief } else { showsDebriefOffer = true } }
            }
        case .onBreak:
            if appState.breakManager.canEndEarly {
                Button("End the break and start \(DayPanelWords.duration(Double(afterBreak * 60)))") {
                    appState.breakManager.skip()
                    lastMinutes = afterBreak
                    appState.sessionManager.startSession(label: defaultLabel.isEmpty ? nil : defaultLabel, plannedDurationMinutes: afterBreak)
                }
            }
            Button("Breathe") {
                appState.breakOverlay.present(breakManager: appState.breakManager)
                dismiss()
            }
        }
        if let front = appState.tracker.currentSnapshot {
            Text("In front: \(front.appName), \(categoryName(front.classification))")
        }
        Section {
            if FeatureFlags.pickUp, !appState.pickUp.menuPlaces.isEmpty, !appState.breakManager.isOnBreak {
                Button("Where you left off") {
                    dismiss()
                    Task { await appState.pickUp.showLastPlaces() }
                }
            }
            recentItems
        }
        Section {
            Button("All settings…") {
                dismiss()
                onOpenMain(.settings)
            }
            Button("Use the earlier menu") { classic = true }
            Button("Quit FocusGuard") {
                appState.tracker.flush()
                NSApplication.shared.terminate(nil)
            }
        }
    }

    /// Cards let go by today, each with its button while that still makes sense.
    @ViewBuilder private var recentItems: some View {
        let items = appState.island?.recents.today(now: now) ?? []
        let isBusy = appState.sessionManager.currentSession != nil || appState.breakManager.isOnBreak
        if let recents = appState.island?.recents, !items.isEmpty {
            Menu("Recent") {
                ForEach(items) { item in
                    // Only what still makes sense to press.
                    if let button = IslandRecents.button(for: item, now: now, busy: isBusy) {
                        Button("\(item.title) · \(button.title)") {
                            dismiss()
                            recents.noteAnswered(key: item.key)
                            if let command = button.command { appState.perform(command) }
                        }
                    } else {
                        Text(item.title)
                    }
                }
            }
        }
    }
}
