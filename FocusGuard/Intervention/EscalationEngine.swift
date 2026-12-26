import Foundation

/// State machine that tracks consecutive distraction time during an active
/// session and fires escalating responses:
/// - 0..silenceThreshold: log only (no action)
/// - silenceThreshold..notifyThreshold: still silent
/// - >= notifyThreshold: send a motivational notification (throttled)
/// - >= blockThreshold: show the block overlay
///
/// Streak resets the moment the user goes back to a non-distraction activity
/// or stops the session.
///
/// That's with `WanderOff.stepIn`. The user can also ask to be told once a
/// session, or not at all.
@MainActor
@Observable
final class EscalationEngine {
    /// Below this many seconds of continuous distraction we do nothing.
    var silenceThreshold: TimeInterval = 10
    /// At this many seconds we send a notification (once per cooldown).
    var notifyThreshold: TimeInterval = 30
    /// At this many seconds we show the block overlay.
    var blockThreshold: TimeInterval = 90
    /// Minimum seconds between notifications for the same streak.
    var notifyCooldown: TimeInterval = 60

    /// Strict mode: any distraction during a session triggers the block overlay
    /// IMMEDIATELY, bypassing silence and notify thresholds. Lenient (default):
    /// silence → notify → block as configured.
    var strictMode: Bool = false

    /// What the user wants when they wander off.
    var wander: WanderOff = .stepIn
    /// The one card of `WanderOff.tellOnce` has been shown this session.
    private var hasTold = false

    /// Whether it steps in at `now`. An experiment the user took on for part
    /// of the day ("Strict after 17:00") does, whatever they chose otherwise.
    func stepsIn(at now: Date = .now) -> Bool { wander == .stepIn || presetOverride(now) != nil }

    /// The preset these settings match.
    var preset: DriftResponse {
        DriftResponse.matching(silence: Int(silenceThreshold), notify: Int(notifyThreshold),
                               block: Int(blockThreshold), strict: strictMode)
    }

    /// The preset picked in Settings; nil when the timings were set by hand.
    var picked: DriftResponse? {
        .exactly(silence: Int(silenceThreshold), notify: Int(notifyThreshold), block: Int(blockThreshold), strict: strictMode)
    }

    /// A preset for a stretch of the day, such as the weekly coach's
    /// "Strict after 17:00". Used only while it's stricter than `preset`.
    @ObservationIgnored var presetOverride: (Date) -> DriftResponse? = { _ in nil }

    /// The preset in force at `now`: the one in Settings, or a stricter override.
    func presetInForce(at now: Date = .now) -> DriftResponse {
        guard let override = presetOverride(now), wander != .stepIn || override.strictness > preset.strictness else { return preset }
        return override
    }

    /// Seconds before "It's for work" can be pressed: Strict's wait, which
    /// belongs to its pause screen, so only while that can come.
    var forWorkWait: Int { stepsIn() ? policy.forWorkWaitSeconds : 0 }

    /// The coach's rule running now, when it comes before what the user chose.
    func coachInstead(at now: Date = .now) -> DriftResponse? { wander == .stepIn ? nil : presetOverride(now) }

    /// What the block screen lets you do, from the preset in force.
    var policy: OverridePolicy { presetInForce().overridePolicy }

    /// A "Let me through" in progress: one site or app, for `policy.passSeconds`.
    /// The time still counts as drift; it only holds the block screen back.
    struct Pass: Equatable {
        /// URL host, else bundle id (see `allowKey`).
        let key: String
        /// What the menu bar shows: "x.com", or the app's name.
        let name: String
        let expiresAt: Date

        func remaining(now: Date = .now) -> TimeInterval { max(0, expiresAt.timeIntervalSince(now)) }
    }

    private(set) var activePass: Pass?
    private(set) var currentStreakStartedAt: Date?
    /// Sites / apps the user said are "for work" during this session. Never
    /// escalated until the session ends. Keyed by URL host, else bundle id.
    private(set) var allowedThisSession: Set<String> = []
    /// "It's for work" was answered about this site or app.
    @ObservationIgnored var onAllowedForSession: ((ActivitySnapshot) -> Void)?
    private var lastNotifiedAt: Date?
    /// What the block screen was put up for, so "Let me through" knows what to let through.
    private var blocked: ActivitySnapshot?
    /// A pass ran out while the user was still there: block again straight away.
    private var reblockKey: String?

    private let presenter: DistractionNotifier
    private let overlay: BlockOverlayPresenting

    /// True while nudges should wait, such as during a call
    /// (`HabitsCoordinator.isInCall`): drift isn't counted meanwhile.
    @ObservationIgnored var holdsNudges: () -> Bool = { false }

    init(presenter: DistractionNotifier, overlay: BlockOverlayPresenting? = nil) {
        self.presenter = presenter
        self.overlay = overlay ?? BlockOverlayController()
        self.overlay.onOverride = { [weak self] in self?.takePass() }
    }

    /// Called every tracker tick. `isInSession` should be true only when the
    /// user has explicitly started a focus session — escalation is a no-op
    /// outside sessions.
    func observe(snapshot: ActivitySnapshot, isInSession: Bool) {
        let now = snapshot.observedAt
        let key = Self.allowKey(for: snapshot)

        // Honor an in-flight "let me through" pass for this site.
        if let pass = activePass {
            if now >= pass.expiresAt {
                activePass = nil
                if key == pass.key { reblockKey = key }
            } else if key == pass.key {
                currentStreakStartedAt = nil
                lastNotifiedAt = nil
                return
            }
        }

        guard isInSession, snapshot.classification == .distraction,
              !allowedThisSession.contains(key), !holdsNudges() else {
            // Reset the streak on focus / neutral / no session.
            currentStreakStartedAt = nil
            lastNotifiedAt = nil
            reblockKey = nil
            return
        }

        if currentStreakStartedAt == nil {
            currentStreakStartedAt = now
        }

        guard let start = currentStreakStartedAt else { return }
        let elapsed = now.timeIntervalSince(start)
        guard stepsIn(at: now) else {
            guard wander == .tellOnce, !hasTold, elapsed >= WanderOff.tellAfter else { return }
            hasTold = true
            presenter.presentDistractionWarning(appName: snapshot.appName, currentURL: snapshot.url)
            return
        }
        // A stricter override brings its own timings while it lasts.
        let inForce = presetInForce(at: now)
        let overridden = inForce != preset
        let strict = overridden ? inForce.values.strict : strictMode
        let block = overridden ? TimeInterval(inForce.values.block) : blockThreshold
        let notify = overridden ? TimeInterval(inForce.values.notify) : notifyThreshold

        // Block stage takes precedence — once the overlay is up, no more
        // notifications. Strict skips the silence/notify ladder, and a pass
        // that just ran out brings the block screen straight back.
        if strict || elapsed >= block || reblockKey == key {
            if !overlay.isPresenting { presentBlock(for: snapshot) }
            return
        }

        if elapsed >= notify {
            if let last = lastNotifiedAt, now.timeIntervalSince(last) < notifyCooldown {
                return  // throttled
            }
            presenter.presentDistractionWarning(
                appName: snapshot.appName,
                currentURL: snapshot.url
            )
            lastNotifiedAt = now
        }
    }

    /// When the streak now running brings the block screen up, as `observe`
    /// works it out. Nil without a streak, or when it won't come at all.
    func blockDeadline(at now: Date = .now) -> Date? {
        guard let start = currentStreakStartedAt, stepsIn(at: now) else { return nil }
        let inForce = presetInForce(at: now)
        let block = inForce != preset ? TimeInterval(inForce.values.block) : blockThreshold
        return start.addingTimeInterval(block)
    }

    private func presentBlock(for snapshot: ActivitySnapshot) {
        blocked = snapshot
        reblockKey = nil
        overlay.present(BlockRequest(snapshot: snapshot, reason: .drift(policy)))
    }

    /// "Let me through": a pass for the site on the block screen, if the
    /// preset allows one. Its time still counts as drift.
    func takePass(now: Date = .now) {
        guard policy.allowsPass, let snapshot = blocked else { return }
        activePass = Pass(key: Self.allowKey(for: snapshot),
                          name: BlockRequest.displayHost(snapshot.url) ?? snapshot.appName,
                          expiresAt: now.addingTimeInterval(policy.passSeconds))
        blocked = nil
        currentStreakStartedAt = nil
        lastNotifiedAt = nil
    }

    /// A pass taken outside the block screen (the browser extension's block
    /// page) for what `snapshot` shows: same rules, same length.
    func takePass(for snapshot: ActivitySnapshot, now: Date = .now) {
        blocked = snapshot
        takePass(now: now)
    }

    /// "It's for work": stop escalating this site / app for the rest of the
    /// session, and lift the block if it's already up.
    func allowForSession(_ snapshot: ActivitySnapshot) {
        allowedThisSession.insert(Self.allowKey(for: snapshot))
        onAllowedForSession?(snapshot)
        currentStreakStartedAt = nil
        lastNotifiedAt = nil
        reblockKey = nil
        dismissDriftBlock()
    }

    static func allowKey(for snapshot: ActivitySnapshot) -> String {
        snapshot.url.flatMap { URL(string: $0)?.host?.lowercased() } ?? snapshot.bundleIdentifier
    }

    /// The user doesn't want sites held any more: takes down what's up.
    func letGo() {
        currentStreakStartedAt = nil
        lastNotifiedAt = nil
        reblockKey = nil
        blocked = nil
        dismissDriftBlock()
    }

    func resetForSessionEnd() {
        currentStreakStartedAt = nil
        lastNotifiedAt = nil
        activePass = nil
        reblockKey = nil
        blocked = nil
        allowedThisSession = []
        hasTold = false
        dismissDriftBlock()
    }

    /// Takes the block screen down only if a drift put it up; a daily limit's
    /// block stays when the session ends.
    private func dismissDriftBlock() {
        if case .drift = overlay.current?.reason { overlay.dismiss() }
    }
}
