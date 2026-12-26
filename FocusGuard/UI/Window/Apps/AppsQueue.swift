import Foundation

/// What's left to sort, by whether it's worth the user's time. Everything can
/// be sorted; only what would change their numbers is asked about.
struct AppsQueue: Equatable {
    enum Pass: Equatable {
        /// Not sorted, and enough time to matter.
        case worth
        /// Not sorted either, but it hardly shows in any number.
        case small
        /// Sorted by FocusGuard: to go through and correct.
        case check
    }

    private(set) var worth: [AppsItem] = []
    private(set) var small: [AppsItem] = []
    private(set) var check: [AppsItem] = []

    init(_ items: [AppsItem], range: AppsRange) {
        let unsorted = items.filter { $0.source == .none && !$0.perVideo && $0.row.bundleId != ActivityTracker.selfBundleId }
        let least = Self.least(range)
        // A guess that waits for a yes is quickly answered, whatever the time.
        worth = unsorted.filter { $0.row.seconds >= least || $0.suggestion != nil }
        small = unsorted.filter { $0.row.seconds < least && $0.suggestion == nil }
        // What smart categories did first: those are guesses about this user.
        check = items.filter { $0.source == .smart } + items.filter { $0.source == .builtIn && !$0.perVideo }
    }

    subscript(pass: Pass) -> [AppsItem] {
        switch pass {
        case .worth: return worth
        case .small: return small
        case .check: return check
        }
    }

    /// Under this it isn't worth a question: a minute on one day, five over a
    /// week, fifteen over a month.
    static func least(_ range: AppsRange) -> TimeInterval {
        switch range {
        case .today: return 60
        case .week:  return 5 * 60
        case .month: return 15 * 60
        }
    }
}
