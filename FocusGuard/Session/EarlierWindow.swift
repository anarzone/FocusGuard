import Foundation

/// The window from before My day, for whoever wants it back. Reports, the
/// Analyzer, Your week and the day in numbers are pages only there: what's
/// useful in them moved into My day.
enum EarlierWindow {
    static let key = "window.classic"
    static func isOn(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: key) }
}

/// What My day should show when it's opened from somewhere else.
struct DayTarget: Equatable {
    var range = DayWindowModel.Range.day
    /// The day; nil is today.
    var day: Date?
    /// Weeks or months back.
    var back = 0

    /// What to show when the window opens or comes forward. The window takes
    /// it once: it may only be made after this was asked for.
    @MainActor private static var pending: DayTarget?
    @MainActor static func ask(for target: DayTarget) { pending = target }
    @MainActor static func take() -> DayTarget? {
        defer { pending = nil }
        return pending
    }
}
