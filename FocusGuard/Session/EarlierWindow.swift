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
}
