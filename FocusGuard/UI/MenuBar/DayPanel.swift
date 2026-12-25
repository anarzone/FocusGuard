import SwiftUI

/// The menu's column, drawn around the day: the picture, one line about now,
/// one thing to do. What isn't about now is behind the "…" button.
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

    @AppStorage(DayPanel.classicKey) private var classic = false
    @State private var showsRuler = false
    /// The length it opened on. While that's still picked, a better one may
    /// take its place (the day has been read, a meeting came up).
    @State private var offered = 0
    @State private var showsGoal = false
    @State private var risen = 1.0
    @ReduceMotion private var reduceMotion

    /// The panel from before this one, for whoever wants it back.
    static let classicKey = "menu.classic"

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DaySky(words: words, report: report, now: now, preview: preview, risen: risen, goalReached: worked >= goalSeconds)
            Group {
                switch phase {
                case .ready:                        ready
                case .session(let session, let drift): running(session, drift: drift)
                case .recap(let recap):             finished(recap)
                case .onBreak:                      resting
                }
            }
            if FeatureFlags.music, !appState.music.availableServices.isEmpty { musicRow }
            footer
        }
        .onAppear(perform: rise)
        .onChange(of: OnScreen.shared.menuShownAt) {
            rise()
            offer()
        }
        .onChange(of: suggested, initial: true) { if minutes == offered || offered == 0 { offer() } }
        .onChange(of: appState.sessionManager.currentSession?.id) { showsRuler = false }
    }

    // MARK: - The day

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
            return .session(shown: shown, unbroken: report?.unbroken, paused: session.pausedAt != nil)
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

    /// Opens on the experiment's length while one runs, or the one the user
    /// really finishes.
    private func offer() {
        offered = CoachRules.sessionMinutes() ?? suggested.minutes
        minutes = offered
        showsRuler = false
    }

    // MARK: - Ready

    private var meeting: NextMeeting? {
        appState.integrations.nextMeeting.flatMap { $0.isShown(at: now) || $0.start.timeIntervalSince(now) < 3 * 3600 ? $0 : nil }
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
        if FeatureFlags.debrief, showsGoal || !goal.isEmpty {
            SessionGoalField(goal: $goal, suggestions: goalSuggestions, onPick: { suggestion in
                appState.integrations.goalPicked(suggestion)
                DecisionLog.shared.notePicked(kind: suggestion.logKind, position: goalSuggestions.firstIndex(of: suggestion) ?? 0,
                                              text: suggestion.text)
            }, onSubmit: start)
        }
        DayLengths(minutes: $minutes, known: known, suggested: suggested, call: meeting?.start, now: now, showsRuler: showsRuler)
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
            let wait = max(0, appState.escalationEngine.policy.forWorkWaitSeconds - away)
            DayButton(title: appState.backToAppName().map { String(localized: "Back to \($0)") } ?? String(localized: "Back to work"), look: .go) {
                appState.backToWork()
                dismiss()
            }
            DayButton(title: wait > 0 ? String(localized: "It's for work · \(wait) s") : String(localized: "It's for work"), look: .quiet, height: 36) {
                appState.allowCurrentDriftForSession()
            }
            .disabled(wait > 0)
            .help("Stop nudging about \(drift.displayName) until this session ends.")
            if let blocksAt = drift.blocksAt, blocksAt > now {
                let left = Int(blocksAt.timeIntervalSince(now).rounded(.up))
                note(drift.pausesTab ? String(localized: "\(drift.displayName) pauses in \(left) s", comment: "A site, then seconds")
                                     : String(localized: "The screen blocks in \(left) s"))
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
        let next = recap.nextSessionMinutes
        if FeatureFlags.taskGoals, let goal = recap.session.goal, let link = appState.integrations.taskLinks[recap.session.id] {
            let id = recap.session.id
            TaskGoalCard(goal: goal, verdict: recap.session.goalVerdict, link: link, note: appState.integrations.tickNotes[id],
                         onVerdict: { appState.debriefs.correct(recap.session, to: $0) },
                         onUndo: { Task { await appState.integrations.undoTick(session: id) } },
                         onTick: { Task { await appState.integrations.tickOff(session: id) } })
        }
        HStack(spacing: 8) {
            DayButton(title: String(localized: "Go again", comment: "Button: another session like the last"), look: .quiet) {
                appState.sessionManager.startSession(label: recap.session.label, plannedDurationMinutes: next)
            }
            .frame(width: 112)
            .help("Start \(DayPanelWords.duration(Double(next * 60)))")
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

    private var resting: some View {
        HStack(spacing: 8) {
            DayButton(title: String(localized: "5 more min"), look: .quiet) { appState.breakManager.extend(byMinutes: 5) }
                .frame(width: 112)
            DayButton(title: String(localized: "End break"), look: .strong) { appState.breakManager.skip() }
                .disabled(!appState.breakManager.canEndEarly)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12).monospacedDigit())
            .foregroundStyle(Theme.secondaryText)
            .frame(maxWidth: .infinity)
    }

    // MARK: - Music and the rest

    private var musicRow: some View {
        let music = appState.music, track = music.player.nowPlaying, playlist = music.selected
        let line = track?.artist ?? (playlist == nil ? String(localized: "Pick a playlist") : String(localized: "Starts with your session"))
        return DayMusicRow(cover: track?.artworkURL ?? playlist?.imageURL, title: track?.title ?? playlist?.title ?? String(localized: "Music"),
                           line: line, isPlaying: track?.isPlaying == true, isOpen: musicOpen, onOpen: { musicOpen.toggle() },
                           onPlay: track == nil && playlist == nil ? nil : {
                               if track != nil {
                                   music.player.togglePlayPause()
                               } else if let playlist {
                                   music.play(playlist.uri, inSession: appState.sessionManager.currentSession != nil)
                               }
                           })
    }

    private var footer: some View {
        DayFooter(onDay: {
            dismiss()
            onOpenMain(.home)
        }, onSettings: {
            dismiss()
            onOpenMain(.settings)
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
        case .session(let session, _):
            if session.plannedDurationMinutes != nil {
                Button("5 more min") { appState.sessionManager.extendSession(byMinutes: 5) }
            }
        case .recap:
            if FeatureFlags.debrief { Button("How it went") { pane = .debrief } }
        case .onBreak:
            Button("Breathe") {
                appState.breakOverlay.present(breakManager: appState.breakManager)
                dismiss()
            }
        }
        if let front = appState.tracker.currentSnapshot {
            Section("In front: \(front.appName), \(categoryName(front.classification))") {}
        }
        Section {
            ForEach(MenuPane.header) { item in
                Button { pane = pane == item ? nil : item } label: { Label(item.title, systemImage: item.systemImage) }
            }
            if FeatureFlags.pickUp, !appState.pickUp.menuPlaces.isEmpty, !appState.breakManager.isOnBreak {
                Button("Where you left off") {
                    dismiss()
                    Task { await appState.pickUp.showLastPlaces() }
                }
            }
            recentItems
        }
        Section {
            Button("Use the earlier menu") {
                if minutes <= 0 { minutes = suggested.minutes }
                classic = true
            }
            Button("Quit FocusGuard") {
                appState.tracker.flush()
                NSApplication.shared.terminate(nil)
            }
        }
    }

    /// Cards let go by today, each with its own buttons.
    @ViewBuilder private var recentItems: some View {
        if let recents = appState.island?.recents, !recents.today(now: now).isEmpty {
            Menu("Recent") {
                ForEach(recents.today(now: now)) { item in
                    if let button = item.button, !item.answered {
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
