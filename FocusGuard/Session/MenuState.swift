import AppKit
import Foundation
import SwiftData

/// What the user drifted to, while it's happening.
struct DriftInfo: Equatable {
    let since: Date
    let snapshot: ActivitySnapshot
    /// When the block overlay takes over; nil in strict mode (it already has).
    let blocksAt: Date?
    /// A browser tab gets paused rather than the screen blocked.
    var pausesTab = false
    /// Something happens about it, now or soon.
    var stepsIn = true

    var displayName: String {
        let host = snapshot.url.flatMap { URL(string: $0)?.host }
        return host.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } ?? snapshot.appName
    }
}

/// The minutes beside the menu-bar icon, or a running pass.
struct StatusLabel: Equatable {
    enum Kind: Equatable {
        case sessionLeft, sessionElapsed, breakLeft
        /// "Let me through" on this site or app: "x.com 1:52", after an orange dot.
        case pass(name: String)
    }

    let minutes: Int
    /// Paused sessions show their time dimmed.
    let dimmed: Bool
    let kind: Kind
    /// Seconds left on a pass; the other kinds go by the minute.
    var seconds = 0

    static func pass(name: String, secondsLeft: Int) -> StatusLabel {
        StatusLabel(minutes: 0, dimmed: false, kind: .pass(name: name), seconds: max(0, secondsLeft))
    }

    /// Drawn after an orange dot: orange never carries the text itself.
    var showsDot: Bool {
        if case .pass = kind { return true }
        return false
    }

    var text: String {
        if case .pass(let name) = kind {
            return "\(name) \(seconds / 60):\(String(format: "%02d", seconds % 60))"
        }
        if minutes >= 60 { return String(localized: "\(minutes / 60)h \(minutes % 60)m", comment: "Compact duration") }
        return String(localized: "\(minutes)m", comment: "Compact duration")
    }

    var accessibilityText: String {
        switch kind {
        case .sessionLeft:
            return dimmed
                ? String(localized: "\(minutes) minutes left, paused", comment: "Plural on minutes: 1 minute left, paused")
                : String(localized: "\(minutes) minutes left", comment: "Plural on minutes: 1 minute left")
        case .sessionElapsed:
            return dimmed
                ? String(localized: "\(minutes) minutes so far, paused", comment: "Plural on minutes: 1 minute so far, paused")
                : String(localized: "\(minutes) minutes so far", comment: "Plural on minutes: 1 minute so far")
        case .breakLeft:
            return String(localized: "\(minutes) minutes of break left", comment: "Plural on minutes: 1 minute of break left")
        case .pass(let name):
            let m = seconds / 60, s = seconds % 60
            if m == 0 { return String(localized: "\(name) allowed for \(s) seconds", comment: "Plural on s: x.com allowed for 1 second") }
            if s == 0 { return String(localized: "\(name) allowed for \(m) minutes", comment: "Plural on m: x.com allowed for 1 minute") }
            return String(localized: "\(name) allowed for \(m) minutes \(s) seconds", comment: "Plural on m and s: x.com allowed for 1 minute 52 seconds")
        }
    }
}

extension AutoStartOffer {
    /// Whole minutes counted so far, at least one.
    func focusMinutes(now: Date = .now) -> Int { max(1, Int(focusSeconds(now: now) / 60)) }

    /// "Xcode and Terminal", "Xcode, Terminal and Safari".
    var appList: String {
        appNames.isEmpty
            ? String(localized: "focus apps", comment: "Stands in for app names: \"12 minutes in focus apps\"")
            : HabitFormat.list(appNames)
    }
}

/// The finished session, frozen at the moment it ended.
struct SessionRecap {
    let label: String
    let startedAt: Date
    let endedAt: Date
    let plannedMinutes: Int?
    let timeline: SessionTimeline
    let topDrift: (name: String, seconds: TimeInterval)?
    /// The finished session, for looking up what happened in each arc.
    let session: Session
    /// Longest unbroken focus run in this session.
    let longestZone: TimeInterval
    /// True when that run is also the longest of the day so far.
    let isBestToday: Bool

    /// How long the menu keeps showing the recap before going back to Ready.
    static let shelfLife: TimeInterval = 15 * 60

    /// All the work tracked in it.
    @MainActor var focused: TimeInterval {
        RidgeMath.total(session.events.filter { $0.classification == .focus }) { max(0, $0.endedAt.timeIntervalSince($0.startedAt)) }
    }

    @MainActor
    init(session: Session, bestZoneToday: TimeInterval) {
        let endedAt = session.endedAt ?? .now
        let running = max(0, endedAt.timeIntervalSince(session.startedAt) - session.pausedSeconds)
        label = session.displayName
        startedAt = session.startedAt
        self.endedAt = endedAt
        plannedMinutes = session.plannedDurationMinutes
        timeline = SessionTimeline.build(
            segments: SessionTimeline.segments(from: session.events),
            elapsed: running,
            planned: session.plannedDurationMinutes.map { TimeInterval($0 * 60) },
            current: nil
        )
        topDrift = SessionTimeline.topDrift(in: session.events)
        self.session = session
        longestZone = FocusRuns.compute(FocusRuns.spans(from: session.events), now: endedAt).longest
        isBestToday = longestZone >= 60 && longestZone + 1 >= bestZoneToday
    }

    var nextSessionMinutes: Int { plannedMinutes ?? 25 }
    /// As in the session-complete notification: from how long it was meant to
    /// run, or how long it did.
    var suggestedBreakMinutes: Int {
        let running = max(0, endedAt.timeIntervalSince(startedAt) - session.pausedSeconds)
        return AppState.suggestedBreakMinutes(forSessionMinutes: plannedMinutes ?? Int(running / 60))
    }
}

/// The one thing the menu is about right now. Break wins over session wins
/// over recap wins over ready.
enum MenuPhase {
    case ready
    case session(Session, drift: DriftInfo?)
    case recap(SessionRecap)
    case onBreak(BreakState)
}

extension AppState {
    func menuPhase(now: Date = .now) -> MenuPhase {
        if let state = breakManager.current { return .onBreak(state) }
        if let session = sessionManager.currentSession {
            return .session(session, drift: session.pausedAt == nil ? currentDrift(now: now) : nil)
        }
        if let recap, now.timeIntervalSince(recap.endedAt) < SessionRecap.shelfLife {
            return .recap(recap)
        }
        return .ready
    }

    var statusGlyphState: StatusGlyphState {
        switch menuPhase() {
        case .ready:
            return .ready
        case .onBreak:
            return .onBreak
        case .recap:
            return .complete
        case .session(let session, let drift):
            if session.pausedAt != nil { return .paused }
            if drift != nil { return .drifted }
            return .focusing(
                elapsed: sessionManager.runningSeconds(for: session),
                planned: session.plannedDurationMinutes.map { TimeInterval($0 * 60) }
            )
        }
    }

    /// Minutes shown beside the menu-bar icon: left in a timed session or a
    /// break, elapsed in an open-ended one, dimmed while paused. Nil when
    /// nothing is running or the user turned it off. A running pass shows
    /// its site and time left instead, whatever the setting.
    func statusLabel(now: Date = .now) -> StatusLabel? {
        if let pass = runningPass(now: now) {
            return .pass(name: pass.name, secondsLeft: Int(pass.remaining(now: now).rounded(.up)))
        }
        guard UserDefaults.standard.object(forKey: SettingsKeys.menuBarShowTime) as? Bool ?? true else { return nil }
        if let state = breakManager.current {
            return StatusLabel(minutes: Self.minutesRoundedUp(state.remaining(now: now)), dimmed: false, kind: .breakLeft)
        }
        guard let session = sessionManager.currentSession else { return nil }
        let elapsed = sessionManager.runningSeconds(for: session, now: now)
        let paused = session.pausedAt != nil
        if let planned = session.plannedDurationMinutes {
            let left = max(0, Double(planned * 60) - elapsed)
            return StatusLabel(minutes: Self.minutesRoundedUp(left), dimmed: paused, kind: .sessionLeft)
        }
        return StatusLabel(minutes: Int(elapsed / 60), dimmed: paused, kind: .sessionElapsed)
    }

    /// Whole minutes the running session has been going, for the menu-bar
    /// minute pulse. Nil when no session is running, it's paused, or on a break.
    func sessionMinuteMark(now: Date = .now) -> Int? {
        guard breakManager.current == nil,
              let session = sessionManager.currentSession,
              session.pausedAt == nil else { return nil }
        return Int(sessionManager.runningSeconds(for: session, now: now) / 60)
    }

    /// "1m" until the last second, so the label never reads "0m" while time remains.
    nonisolated static func minutesRoundedUp(_ seconds: TimeInterval) -> Int {
        seconds <= 0 ? 0 : Int((seconds / 60).rounded(.up))
    }

    /// The "Let me through" pass in force, while a session runs.
    func runningPass(now: Date = .now) -> EscalationEngine.Pass? {
        guard breakManager.current == nil,
              let session = sessionManager.currentSession, session.pausedAt == nil,
              let pass = escalationEngine.activePass, pass.remaining(now: now) > 0 else { return nil }
        return pass
    }

    /// A drift counts once it outlasts the engine's silence window, so a
    /// two-second glance at a distracting tab doesn't flip the menu.
    ///
    /// Nil for whoever asked to be left alone: it only shows in their day.
    func currentDrift(now: Date = .now) -> DriftInfo? {
        let stepsIn = escalationEngine.stepsIn(at: now)
        guard stepsIn || escalationEngine.wander != .leaveAlone,
              let since = escalationEngine.currentStreakStartedAt,
              let snapshot = tracker.currentSnapshot,
              snapshot.classification == .distraction,
              now.timeIntervalSince(since) >= escalationEngine.silenceThreshold else { return nil }
        let blocksAt = escalationEngine.strictMode || !stepsIn
            ? nil
            : since.addingTimeInterval(escalationEngine.blockThreshold)
        let pausesTab = tabPause.isEnabled && snapshot.url != nil
            && BrowserTabReader.isBrowser(bundleIdentifier: snapshot.bundleIdentifier)
        return DriftInfo(since: since, snapshot: snapshot, blocksAt: blocksAt, pausesTab: pausesTab, stepsIn: stepsIn)
    }

    // MARK: - Daily limits

    /// The daily limit the menu shows: the one on what's in front, else one
    /// whose tab FocusGuard has paused and is in front now.
    func menuLimit() -> LimitStatus? {
        guard let snapshot = tracker.currentSnapshot else { return nil }
        if let status = limits.status(for: snapshot) { return status }
        guard let host = snapshot.url.flatMap(Self.pausedPageHost) else { return nil }
        return limits.activeStatuses.first { $0.isSite && Classifier.host(host, matches: $0.target) }
    }

    /// The site a paused-tab page stands in for, from its fragment
    /// ("…/paused.html#id=…&host=youtube.com&…").
    nonisolated static func pausedPageHost(_ url: String) -> String? {
        guard url.hasPrefix("file:"), url.contains("paused.html"),
              let fragment = URLComponents(string: url)?.fragment else { return nil }
        let fields = fragment.split(separator: "&").map { $0.split(separator: "=", maxSplits: 1) }
        guard let host = fields.first(where: { $0.first == "host" })?.last else { return nil }
        return String(host).removingPercentEncoding
    }

    /// Whether the limit's site is a paused tab right now (or would be).
    func limitPausesTab(_ status: LimitStatus) -> Bool {
        status.isSite && tabPause.isEnabled
    }

    func liveTimeline(for session: Session, now: Date = .now) -> SessionTimeline {
        SessionTimeline.build(
            segments: SessionTimeline.segments(from: session.events),
            elapsed: sessionManager.runningSeconds(for: session, now: now),
            planned: session.plannedDurationMinutes.map { TimeInterval($0 * 60) },
            current: session.pausedAt == nil ? (tracker.currentSnapshot?.classification ?? .neutral) : nil,
            live: true
        )
    }

    /// "In the zone" for the running session.
    func focusRuns(for session: Session, now: Date = .now) -> FocusRuns {
        FocusRuns.compute(FocusRuns.spans(from: session.events), now: now)
    }

    /// Longest focus run across today's sessions. Cached for 30 s — it scans
    /// the whole day's events; callers fold in the live session's run.
    func bestZoneToday(now: Date = .now, fresh: Bool = false) -> TimeInterval {
        if !fresh, let cache = bestZoneCache, now.timeIntervalSince(cache.at) < 30 {
            return cache.value
        }
        let startOfDay = Calendar.current.startOfDay(for: now)
        let descriptor = FetchDescriptor<ActivityEvent>(
            predicate: #Predicate { $0.endedAt >= startOfDay }
        )
        let events = Persistence.fetch(container.mainContext, descriptor).filter { $0.session != nil }
        let value = FocusRuns.compute(FocusRuns.spans(from: events), now: now).longest
        bestZoneCache = (now, value)
        return value
    }

    /// Today's activity as merged spans, for the ready menu's day strip.
    /// Cached for 15 s; the menu redraws every second.
    func todaySpans(now: Date = .now) -> [DaySpan] {
        let calendar = Calendar.current
        if let cache = todaySpansCache, now.timeIntervalSince(cache.at) < 15,
           calendar.isDate(cache.at, inSameDayAs: now) {
            return cache.value
        }
        let dayStart = calendar.startOfDay(for: now)
        let descriptor = FetchDescriptor<ActivityEvent>(
            predicate: #Predicate { $0.endedAt >= dayStart },
            sortBy: [SortDescriptor(\.startedAt)]
        )
        let value = MenuInsightsBuilder.mergedSpans(Persistence.fetch(container.mainContext, descriptor), from: dayStart)
        todaySpansCache = (now, value)
        return value
    }

    /// What the block screen shows: the session it's protecting, live.
    /// - Parameter left: when they left, once that's known. Nil: found out.
    func blockContext(now: Date = .now, left: Date? = nil) -> BlockContext? {
        guard let session = sessionManager.currentSession else { return nil }
        let elapsed = sessionManager.runningSeconds(for: session, now: now), start = session.startedAt
        let timeLeft = session.plannedDurationMinutes.map { max(0, Double($0 * 60) - elapsed) }
        func offset(_ date: Date) -> TimeInterval { date.timeIntervalSince(start) }
        let pieces = RidgeInput.pieces(session.events, from: start)
        let since = left.map(offset) ?? BlockClimb.left(pieces, streak: offset(escalationEngine.currentStreakStartedAt ?? now))
        let runs = WaitLog.shared.runs.suffix(50).map { RidgeInput.Run(start: offset($0.start), seconds: $0.seconds) }.filter { $0.end > 0 }
        return BlockContext(
            sessionLabel: session.displayName,
            climb: BlockClimb(pieces, runs: runs, left: since, now: offset(now), timeLeft: timeLeft),
            elapsed: elapsed,
            into: max(0, elapsed - max(0, offset(now) - since)),
            timeLeft: timeLeft,
            endsAt: timeLeft.map { now.addingTimeInterval($0) },
            left: start.addingTimeInterval(since)
        )
    }

    /// Name of the app "Back to …" returns to, if it's still running: the
    /// site instead when the work was in a browser the extension can switch
    /// tabs in. "Back to Google Chrome" means nothing from inside Chrome.
    func backToAppName() -> String? {
        if let page = backToPage() { return page }
        return tracker.lastFocusBundleId.flatMap {
            NSRunningApplication.runningApplications(withBundleIdentifier: $0).first?.localizedName
        }
    }

    /// The site to go back to, when the last focus was a page in a browser
    /// with the extension connected.
    func backToPage() -> String? {
        BackToWork.page(lastFocus: tracker.lastFocusBundleId, host: tracker.lastFocusHost,
                        hasExtension: { self.extensionBridge.isConnected(browser: $0) })
    }

    /// Bring back the last app the user was focused in; failing that, just
    /// hide the distraction.
    func backToWork() {
        let target = BackToWork.target(
            lastFocus: tracker.lastFocusBundleId,
            isRunning: { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty },
            distraction: tracker.currentSnapshot?.bundleIdentifier,
            selfId: ActivityTracker.selfBundleId
        )
        switch target {
        case .activate(let id):
            let page = backToPage()
            AppActivator.bringForward(id) { [weak self] in
                if let page { self?.extensionBridge.showTab(host: page, browser: id) }
            }
        case .hide(let id):
            NSRunningApplication.runningApplications(withBundleIdentifier: id).forEach { $0.hide() }
        case .none:
            break
        }
    }

    /// Strict locks the blocked list and the preset until the session ends.
    var isStrictLocked: Bool {
        sessionManager.currentSession != nil && escalationEngine.stepsIn() && escalationEngine.policy.locksDuringSession
    }

    /// Switches the preset, unless Strict has it locked. Returns whether it
    /// changed. Picking how firmly to step in means stepping in, except where
    /// it's picked for what daily limits do (`stepsIn: false`).
    @discardableResult
    func setDriftResponse(_ response: DriftResponse, stepsIn: Bool = true) -> Bool {
        guard stepsIn ? setWanderOff(.stepIn) : !isStrictLocked else { return false }
        response.apply(to: escalationEngine)
        return true
    }

    /// What happens when the user wanders off, unless Strict has it locked.
    @discardableResult
    func setWanderOff(_ wander: WanderOff) -> Bool {
        guard !isStrictLocked else { return false }
        escalationEngine.wander = wander
        wander.save()
        if !escalationEngine.stepsIn() {
            escalationEngine.letGo()
            tabPause.letAllThrough()
        }
        return true
    }

    /// "It's for work" — stop nudging about this site / app until the session ends.
    func allowCurrentDriftForSession() {
        guard let snapshot = tracker.currentSnapshot else { return }
        escalationEngine.allowForSession(snapshot)
    }
}

/// What "Back to work" does. The menu or block screen is frontmost when it's
/// pressed, so "the frontmost app" would be FocusGuard: go by what the
/// tracker saw instead, and never hide FocusGuard itself.
enum BackToWork: Equatable {
    case activate(String)
    case hide(String)
    case none

    /// The site when the last focus app is a browser that can be asked to
    /// switch tabs; nil means going back to the app itself.
    static func page(lastFocus: String?, host: String?, hasExtension: (String) -> Bool) -> String? {
        guard let id = lastFocus, let host, !host.isEmpty,
              BrowserTabReader.isBrowser(bundleIdentifier: id), hasExtension(id) else { return nil }
        return host
    }

    static func target(lastFocus: String?, isRunning: (String) -> Bool,
                       distraction: String?, selfId: String) -> BackToWork {
        if let id = lastFocus, id != selfId, isRunning(id) { return .activate(id) }
        if let id = distraction, id != selfId { return .hide(id) }
        return .none
    }
}
