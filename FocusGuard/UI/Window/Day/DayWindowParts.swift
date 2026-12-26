import SwiftUI

// The window's parts, on plain values where they can be.

/// The detailed pages, as they were: nothing went, it only moved.
enum DayWindowPage: Hashable {
    /// The earlier Today page: sessions to rename or delete, the numbers, export.
    case numbers
    case tab(MainTab)

    var title: String {
        switch self {
        case .numbers:      return String(localized: "The day in numbers")
        case .tab(let tab): return tab.title
        }
    }

    static var all: [DayWindowPage] { [.numbers] + MainTab.shown.filter { $0 != .home && $0 != .settings }.map(DayWindowPage.tab) }
}

/// The settings, and the "…" with every other page.
struct DayMore: View {
    @Bindable var appState: AppState
    let open: (DayWindowPage) -> Void
    @AppStorage(DayMore.classicKey) private var classic = false

    /// The window from before this one, for whoever wants it back.
    static let classicKey = "window.classic"

    var body: some View {
        HStack(spacing: 2) {
            Button { open(.tab(.settings)) } label: { icon("slider.horizontal.3") }
                .buttonStyle(.plain)
                .help("Settings")
                .accessibilityLabel("Settings")
            Menu {
                ForEach(DayWindowPage.all, id: \.self) { page in Button(page.title) { open(page) } }
                Divider()
                Button("Use the earlier window") { classic = true }
            } label: { icon("ellipsis") }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More")
                .accessibilityLabel("More")
        }
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 14, weight: .semibold)).frame(width: 34, height: 34).contentShape(Rectangle())
    }
}

struct DayTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 18, weight: .bold)).kerning(-0.2).foregroundStyle(Theme.primaryText)
            .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
    }
}

struct DayPill: View {
    let title: String
    var strong = false
    var quiet = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: strong ? .bold : .semibold))
                .foregroundStyle(strong ? Color.white : quiet ? Theme.secondaryText : Theme.primaryText)
                .lineLimit(1).fixedSize()
                .padding(.horizontal, quiet ? 10 : 15).frame(height: 32)
                .background(Capsule().fill(strong ? DayButton.dark : quiet ? .clear : Theme.control))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct DayPermission: View {
    var body: some View {
        HStack(spacing: 10) {
            Text("FocusGuard needs Screen Recording to see what's in front.").font(.system(size: 13)).foregroundStyle(Theme.primaryText)
            DayPill(title: String(localized: "Set up…"), strong: true) { NotificationCenter.default.post(name: .showOnboarding, object: nil) }
        }
        .padding(.bottom, 12)
    }
}

// MARK: - Where it went

/// The four most used apps, each with a way to say it isn't work, then what
/// the tools did and what pulled the user away.
struct DayShares: View {
    let title: String
    let days: [RidgeDay]
    let name: (String) -> String
    @Binding var picked: String?
    @Binding var lit: String?
    /// How long tools' answers waited, by project.
    var waited: [RidgeShare] = []
    var canCopy = false
    let sort: (String, Classification) -> Void

    @State private var copied = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let late = waited.filter { $0.seconds >= 60 }.prefix(3)
        // One row less where there's a line more.
        let work = Array(RidgeShare.work(days).prefix(late.isEmpty ? 4 : 3)), most = work.first?.seconds ?? 1
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                DayTitle(title)
                Spacer(minLength: 8)
                if canCopy, !work.isEmpty { DayPill(title: copied ? String(localized: "Copied") : String(localized: "Copy as text"), action: copy) }
            }
            .frame(minHeight: 32)
            if work.isEmpty {
                Text("Nothing yet. It fills in by itself as you work.").font(.system(size: 14)).foregroundStyle(Theme.secondaryText).padding(.top, 4)
            }
            ForEach(work) { share in row(share, most: most) }
            line(String(localized: "Your tools:"), RidgeShare.tools(days).filter { !$0.key.isEmpty }.prefix(3).map { ($0.key, $0.seconds) }, dots: true)
            line(String(localized: "Waited for you:", comment: "Then projects with how long a tool's answer waited for the user"), late.map { ($0.key, $0.seconds) }, dots: false)
            line(String(localized: "Pulled you away:"), RidgeShare.away(days).prefix(3).map { (name($0.key), $0.seconds) }, dots: false)
        }
    }

    private func row(_ share: RidgeShare, most: TimeInterval) -> some View {
        let isOn = picked == share.key
        return HStack(spacing: 10) {
            Button { withAnimation(.snappy(duration: 0.2)) { picked = isOn ? nil : share.key } } label: {
                HStack(spacing: 12) {
                    Text(name(share.key)).font(.system(size: 14, weight: .semibold)).lineLimit(1).frame(width: 128, alignment: .leading)
                    GeometryReader { room in
                        Capsule().fill(Theme.control)
                        Capsule().fill(RidgeSky.bar).frame(width: max(6, room.size.width * share.seconds / most))
                    }
                    .frame(height: 9)
                    Text(DayPanelWords.duration(share.seconds)).font(.system(size: 14, weight: .semibold).monospacedDigit())
                        .lineLimit(1).fixedSize().frame(minWidth: 66, alignment: .trailing)
                }
                .foregroundStyle(Theme.primaryText)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(name(share.key)), \(DayPanelWords.duration(share.seconds))")
            .accessibilityHint("Shows how to sort it")
            if isOn {
                DayPill(title: String(localized: "It's neither", comment: "Button: this app is neither work nor a distraction")) { sort(share.key, .neutral) }
                DayPill(title: String(localized: "It's a distraction")) { sort(share.key, .distraction) }
            }
        }
        .frame(minHeight: 32)
        .onHover { lit = $0 ? share.key : lit == share.key ? nil : lit }
    }

    @ViewBuilder private func line(_ title: String, _ items: [(name: String, seconds: TimeInterval)], dots: Bool) -> some View {
        if !items.isEmpty {
            // As many as fit whole: "1h 40m" cut to "1h" would be wrong.
            ViewThatFits(in: .horizontal) {
                ForEach((1...items.count).reversed(), id: \.self) { count in
                    HStack(spacing: 14) {
                        Text(title)
                        ForEach(Array(items.prefix(count).enumerated()), id: \.offset) { index, item in
                            HStack(spacing: 6) {
                                if dots { Circle().fill((scheme == .dark ? RidgeSky.night : .day).projects[index]).frame(width: 8, height: 8) }
                                Text("\(item.name) \(DayPanelWords.duration(item.seconds))").monospacedDigit().lineLimit(1)
                            }
                        }
                    }
                }
            }
            .font(.system(size: 13))
            .foregroundStyle(Theme.secondaryText)
            .padding(.top, 8)
            .accessibilityElement(children: .combine)
        }
    }

    private func copy() {
        let text = RidgeShare.work(days).map { "\(name($0.key)): \(DayPanelWords.duration($0.seconds))" }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}

// MARK: - The finding

struct DayFinding: View {
    let finding: RidgeFinding
    let said: DayWindowWords.Said
    let others: [RidgeFinding]
    @Binding var showsWhy: Bool
    let pick: (RidgeFinding.Kind) -> Void
    /// Tests a change for it. Nil: there's none to test.
    var test: (() -> Void)?
    /// Nil: leave it as it is.
    let answer: (Classification?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                DayTitle(said.title)
                Spacer(minLength: 8)
                DayPill(title: showsWhy ? String(localized: "Got it") : String(localized: "How it knows")) {
                    withAnimation(.snappy(duration: 0.25)) { showsWhy.toggle() }
                }
            }
            .frame(minHeight: 32)
            Text(showsWhy ? said.proof : said.text).font(.system(size: 14)).foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            if showsWhy {
                DayChecks(checks: said.checks)
                ForEach(others.filter { $0.kind != .longest }) { other in
                    Button { pick(other.kind) } label: {
                        HStack {
                            Text(DayWindowWords.short(other.kind)).foregroundStyle(Theme.primaryText)
                            Spacer()
                            if other.weekly > 0 { Text("\(DayPanelWords.duration(other.weekly)) a week").foregroundStyle(Theme.secondaryText).monospacedDigit() }
                        }
                        .font(.system(size: 13, weight: .medium)).frame(minHeight: 26).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } else if finding.kind == .question {
                HStack(spacing: 8) {
                    DayPill(title: String(localized: "It's work"), strong: true) { answer(.focus) }
                    DayPill(title: String(localized: "It's a distraction")) { answer(.distraction) }
                    DayPill(title: String(localized: "Leave it", comment: "Button: don't sort this app or site"), quiet: true) { answer(nil) }
                }
                .padding(.top, 4)
            } else if finding.kind == .bestHours {
                hours
            } else {
                ForEach(Array(said.bars.enumerated()), id: \.offset) { _, bar in
                    HStack(spacing: 12) {
                        Text(bar.name).frame(width: 128, alignment: .leading).lineLimit(1)
                        GeometryReader { room in Capsule().fill(color(bar.tone)).frame(width: max(4, room.size.width * bar.share)) }.frame(height: 9)
                        Text(bar.value).monospacedDigit().lineLimit(1).fixedSize().frame(minWidth: 60, alignment: .trailing)
                    }
                    .font(.system(size: 13)).foregroundStyle(Theme.primaryText).frame(minHeight: 22)
                    .accessibilityElement(children: .combine)
                }
                if let test {
                    DayPill(title: String(localized: "Test a fix…", comment: "Button: try a change on some days and not on others"), action: test).padding(.top, 2)
                        .help("Some days with it, some without, so you can see if it helps you")
                }
            }
        }
    }

    private var hours: some View {
        HStack(alignment: .bottom, spacing: 5) {
            ForEach(Array(said.bars.enumerated()), id: \.offset) { index, bar in
                VStack(spacing: 4) {
                    UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3).fill(color(bar.tone)).frame(height: max(2, 58 * bar.share))
                    Text(index % 2 == 0 ? bar.name : " ").font(.system(size: 10).monospacedDigit()).foregroundStyle(Theme.secondaryText).fixedSize()
                }
                .frame(maxWidth: 30)
            }
        }
        .frame(height: 78, alignment: .bottom)
        .accessibilityHidden(true)
    }

    private func color(_ tone: DayWindowWords.Said.Bar.Tone) -> Color {
        switch tone {
        case .plain: return Theme.secondaryText.opacity(0.4)
        case .bad:   return RidgeSky.drift
        case .good:  return RidgeSky.sun
        }
    }
}

/// A square for each day a habit was checked on: full when it was so.
struct DayChecks: View {
    let checks: [RidgeCheck]

    var body: some View {
        if !checks.isEmpty {
            HStack(spacing: 3) {
                ForEach(checks, id: \.day) { check in
                    RoundedRectangle(cornerRadius: 2.5).strokeBorder(Theme.secondaryText.opacity(0.5), lineWidth: check.held ? 0 : 1.2)
                        .background(RoundedRectangle(cornerRadius: 2.5).fill(check.held ? RidgeSky.sun : .clear))
                        .frame(width: 7, height: 13)
                }
            }
            .accessibilityHidden(true)
        }
    }
}

struct DayKnows: View {
    let isNew: Bool
    let rows: [DayWindowWords.Known]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DayTitle(isNew ? String(localized: "Getting to know your days") : String(localized: "What it knows about you")).frame(minHeight: 32)
            ForEach(rows) { row in
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.primaryText)
                        Text(row.proof).font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
                    }
                    Spacer(minLength: 0)
                    DayChecks(checks: row.checks)
                    if let (done, of) = row.progress {
                        HStack(spacing: 3) {
                            ForEach(0..<of, id: \.self) { RoundedRectangle(cornerRadius: 2.5).fill($0 < done ? RidgeSky.sun : Theme.control).frame(width: 7, height: 13) }
                        }
                        .accessibilityHidden(true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

// MARK: - The week

/// The same picture seven times. Days still to come show a usual one.
struct DayWeekPicture: View {
    let week: RidgeWeek
    let usual: [Float]
    let window: ClosedRange<TimeInterval>
    let sky: RidgeSky
    let risen: Double
    let horizon: Double
    let open: (Date) -> Void

    var body: some View {
        let longest = week.longest
        HStack(spacing: 0) {
            ForEach(week.dates, id: \.self) { date in
                let day = week.days[date], isToday = date == week.today
                Button { open(date) } label: {
                    RidgePicture(day: day ?? RidgeDay(day: date), usual: usual, window: window, risen: risen,
                                 goalReached: (day?.worked ?? 0) >= FocusGoal.seconds(on: date), sky: sky,
                                 projects: RidgeShare.tools(day.map { [$0] } ?? []).map(\.key), horizon: horizon, peak: 0.5, softness: 8)
                        .overlay(alignment: .bottom) {
                            VStack(spacing: 1) {
                                Text(isToday ? String(localized: "Today") : date.formatted(.dateTime.weekday(.abbreviated))).font(.system(size: 13, weight: .bold))
                                Text(day.map { DayPanelWords.duration($0.worked) } ?? " ").font(.system(size: 12, weight: .medium).monospacedDigit())
                            }
                            .padding(.bottom, 8)
                        }
                        .overlay {
                            if let longest, longest.day == date, longest.stretch.held >= RidgeRules.deep {
                                Text("\(DayPanelWords.duration(longest.stretch.held)), the one to beat").font(.system(size: 12, weight: .semibold)).fixedSize()
                                    .offset(y: -34)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // Not `disabled`: that greys the sky as well.
                .allowsHitTesting(day != nil)
                // Its label may reach over the next day.
                .zIndex(longest?.day == date ? 1 : 0)
                .accessibilityLabel(day.map { "\(date.formatted(.dateTime.weekday(.wide))), \(DayPanelWords.duration($0.worked))" }
                                    ?? date.formatted(.dateTime.weekday(.wide)))
            }
        }
    }
}

// MARK: - In a session

/// What the climb is doing right now.
struct DayLive: View {
    @Bindable var appState: AppState
    let session: Session
    let report: RidgeReport?
    let now: Date

    var body: some View {
        let drift = session.pausedAt == nil ? appState.currentDrift(now: now) : nil
        let ran = appState.sessionManager.runningSeconds(for: session, now: now)
        VStack(alignment: .leading, spacing: 8) {
            if let goal = session.goal, !goal.isEmpty { GoalLine(goal: goal) }
            if let call = appState.habits.currentCall {
                CallModule(call: call, paused: session.pausedAt != nil) { appState.pauseUntilCallEnds() }
            } else if let drift {
                let away = report?.away(since: drift.since, now: now, runs: WaitLog.shared.runs)
                let words = DayPanelWords.drifted(away: away?.seconds ?? now.timeIntervalSince(drift.since), unbroken: away?.held,
                                                  working: appState.waits.working(since: drift.since, now: now))
                let wait = max(0, appState.escalationEngine.forWorkWait - Int(now.timeIntervalSince(drift.since)))
                DayTitle(words.big)
                Text(words.under).font(.system(size: 14)).foregroundStyle(Theme.secondaryText)
                HStack(spacing: 8) {
                    DayPill(title: appState.backToAppName().map { String(localized: "Back to \($0)") } ?? String(localized: "Back to work"), strong: true) { appState.backToWork() }
                    DayPill(title: wait > 0 ? String(localized: "It's for work · \(wait) s") : String(localized: "It's for work")) { appState.allowCurrentDriftForSession() }
                        .disabled(wait > 0)
                }
            } else {
                let unbroken = report?.unbroken, best = longestBefore(unbroken)
                DayTitle(DayPanelWords.session(shown: 0, ran: ran, unbroken: unbroken, paused: session.pausedAt != nil).under)
                if session.pausedAt == nil {
                    Text(line(unbroken, best: best)).font(.system(size: 14)).foregroundStyle(Theme.secondaryText)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The day's longest stretch, this one left out.
    private func longestBefore(_ unbroken: TimeInterval?) -> TimeInterval {
        let stretches = report?.today.stretches ?? []
        return (unbroken == nil ? stretches[...] : stretches.dropLast()).map(\.held).max() ?? 0
    }

    private func line(_ unbroken: TimeInterval?, best: TimeInterval) -> String {
        guard best >= 60 else { return String(localized: "A look away under a minute doesn't end a stretch.") }
        if let unbroken, unbroken >= best { return String(localized: "Your longest today.") }
        return String(localized: "Your longest today is \(DayPanelWords.duration(best)).", comment: "A duration")
    }
}

// MARK: - The bar at the bottom

struct DayWindowFooter: View {
    @Bindable var appState: AppState
    let now: Date
    let known: RidgeKnown

    @State private var minutes = 0
    @State private var offered = 0
    @State private var musicOpen = false
    @State private var confirmEnd = false
    @AppStorage("menu.lastSessionMinutes", store: UITestMode.defaults) private var lastMinutes = 0
    /// The length picked in the earlier window.
    @AppStorage(WindowDefaultsKey.sessionLength) private var windowMinutes = 0
    @AppStorage(SessionDefaultsKey.durationMinutes) private var defaultMinutes = 50
    @AppStorage(SessionDefaultsKey.label) private var defaultLabel = ""

    private var meeting: NextMeeting? {
        appState.integrations.nextMeeting.flatMap { $0.start > now && $0.start.timeIntervalSince(now) < 3 * 3600 ? $0 : nil }
    }
    private var suggested: RidgeKnown.Suggestion { known.suggestion(untilCall: meeting?.start.timeIntervalSince(now)) }

    var body: some View {
        HStack(spacing: 14) {
            if FeatureFlags.music, !appState.music.availableServices.isEmpty { music.frame(width: 236) }
            Spacer(minLength: 0)
            if let state = appState.breakManager.current {
                resting(state)
            } else if let session = appState.sessionManager.currentSession {
                running(session)
            } else if let recap = appState.recap, now.timeIntervalSince(recap.endedAt) < SessionRecap.shelfLife {
                finished(recap)
            } else {
                ready
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 72)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.control.opacity(0.7)))
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .onChange(of: suggested, initial: true) { if minutes == offered { offer() } }
        .confirmationDialog("End this Strict session early?", isPresented: $confirmEnd) {
            Button("End Session", role: .destructive) { appState.sessionManager.stopSession() }
        } message: {
            Text("Blocked sites unlock once it ends.")
        }
    }

    private func offer() {
        offered = CoachRules.sessionMinutes() ?? DayPanelWords.opening(suggested: suggested, usual: [lastMinutes, windowMinutes].first { $0 > 0 } ?? defaultMinutes,
                                                                       call: meeting?.start, now: now)
        minutes = offered
    }

    @ViewBuilder private var ready: some View {
        note(DayPanelWords.reason(for: minutes, known: known, suggested: suggested, call: meeting?.start, now: now))
        DayLengthRow(minutes: $minutes, known: known, own: offered).frame(width: 264)
        DayButton(title: String(localized: "Start focus"), look: .go) { start(minutes > 0 ? minutes : nil) }.frame(width: 150)
    }

    private func start(_ length: Int?) {
        if let length { lastMinutes = length }
        appState.sessionManager.startSession(label: defaultLabel.isEmpty ? nil : defaultLabel, plannedDurationMinutes: length)
    }

    @ViewBuilder private func running(_ session: Session) -> some View {
        let isPaused = session.pausedAt != nil
        if let planned = session.plannedDurationMinutes, !isPaused {
            let left = Double(planned * 60) - appState.sessionManager.runningSeconds(for: session, now: now)
            note(String(localized: "Until \(menuClock(now.addingTimeInterval(max(0, left)))).", comment: "When the session being set up would end: Until 17:51."))
        }
        if session.plannedDurationMinutes != nil {
            DayButton(title: String(localized: "5 more min"), look: .quiet) { appState.sessionManager.extendSession(byMinutes: 5) }.frame(width: 118)
        }
        DayButton(title: String(localized: "End now"), look: .quiet) {
            if appState.isStrictLocked { confirmEnd = true } else { appState.sessionManager.stopSession() }
        }
        .frame(width: 104)
        DayButton(title: isPaused ? String(localized: "Resume", comment: "Verb: button that resumes the session")
                                  : String(localized: "Pause", comment: "Verb: button that pauses the session"), look: isPaused ? .go : .strong) {
            if isPaused { appState.sessionManager.resumeSession() } else { appState.sessionManager.pauseSession() }
        }
        .frame(width: 150)
    }

    @ViewBuilder private func finished(_ recap: SessionRecap) -> some View {
        note(DayPanelWords.recap(longest: recap.longestZone, focused: recap.focused, drift: recap.topDrift))
        DayButton(title: String(localized: "Done", comment: "Button: dismisses the finished session's recap"), look: .quiet) { appState.recap = nil }.frame(width: 84)
        DayButton(title: String(localized: "Go again", comment: "Button: another session like the last"), look: .quiet) {
            appState.sessionManager.startSession(label: recap.session.label, plannedDurationMinutes: recap.plannedMinutes)
        }
        .frame(width: 110)
        DayButton(title: String(localized: "Take \(recap.suggestedBreakMinutes)", comment: "Button: a break of this many minutes"), look: .strong) {
            appState.startBreak(durationMinutes: recap.suggestedBreakMinutes)
        }
        .frame(width: 150)
        .accessibilityLabel("Take a \(recap.suggestedBreakMinutes)-minute break")
    }

    @ViewBuilder private func resting(_ state: BreakState) -> some View {
        let left = state.remaining(now: now), words = DayPanelWords.rest(left: left, until: now.addingTimeInterval(left))
        note("\(words.big) · \(words.under)")
        DayButton(title: String(localized: "5 more min"), look: .quiet) { appState.breakManager.extend(byMinutes: 5) }.frame(width: 118)
        DayButton(title: String(localized: "End break"), look: .strong) { appState.breakManager.skip() }
            .disabled(!appState.breakManager.canEndEarly).frame(width: 150)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.secondaryText).multilineTextAlignment(.trailing)
            .lineLimit(2).frame(maxWidth: 260, alignment: .trailing)
    }

    private var music: some View {
        let music = appState.music, track = music.player.nowPlaying, playlist = music.selected
        let isReady = appState.sessionManager.currentSession == nil && appState.breakManager.current == nil
        let idle = playlist == nil ? String(localized: "Pick a playlist") : isReady ? String(localized: "Starts with your session") : String(localized: "Nothing playing")
        return DayMusicRow(cover: track?.artworkURL ?? playlist?.imageURL, title: track?.title ?? playlist?.title ?? String(localized: "Music"),
                           line: track?.artist ?? idle, isPlaying: track?.isPlaying == true, isOpen: musicOpen, hasLine: false, onOpen: { musicOpen.toggle() },
                           onPlay: track == nil && playlist == nil ? nil : {
                               if track != nil {
                                   music.player.togglePlayPause()
                               } else if let playlist {
                                   music.play(playlist.uri, inSession: appState.sessionManager.currentSession != nil)
                               }
                           }, onNext: track == nil ? nil : { music.player.next() })
            .popover(isPresented: $musicOpen, arrowEdge: .top) {
                MusicPane(music: music, now: now, inSession: appState.sessionManager.currentSession != nil) { musicOpen = false }
                    .frame(height: 520).padding(8)
            }
    }
}
