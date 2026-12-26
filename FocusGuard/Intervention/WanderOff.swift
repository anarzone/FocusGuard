import Foundation

/// What the user wants when they wander off in a session. How firmly
/// FocusGuard steps in, when it does, is `DriftResponse`.
///
/// Kept as a choice of its own and not as very long timings: the daily limits
/// and the browser extension read the preset too, and a preset that never
/// steps in would have changed what a limit does.
enum WanderOff: String, CaseIterable, Identifiable {
    /// It only shows in the day.
    case leaveAlone
    /// One card a session, while going back still saves the stretch.
    case tellOnce
    /// A nudge, then the site is put away: what FocusGuard always did.
    case stepIn

    var id: String { rawValue }

    /// Seconds away before the one card. A stretch ends after
    /// `RidgeRules.grace`, so this is half of what there is.
    static let tellAfter: TimeInterval = 30

    static let key = "escalation.wanderOff"

    static func load(_ defaults: UserDefaults = UITestMode.defaults) -> WanderOff {
        defaults.string(forKey: key).flatMap(WanderOff.init) ?? .stepIn
    }

    func save(_ defaults: UserDefaults = UITestMode.defaults) { defaults.set(rawValue, forKey: Self.key) }
}
