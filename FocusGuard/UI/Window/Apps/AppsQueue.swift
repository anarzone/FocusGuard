import Foundation

/// What's left to sort, by whether it's worth the user's time. Everything can
/// be sorted; only what would change their numbers is asked about.
struct AppsQueue: Equatable {
    enum Pass: Equatable {
        /// Not sorted, and enough time to matter.
        case worth
        /// Smart categories have a guess that waits for a yes. Used little, or
        /// not lately: nobody has to go through them.
        case guesses
        /// Not sorted either, without a guess, and it hardly shows in any number.
        case small
        /// Sorted by FocusGuard: to go through and correct.
        case check
    }

    private(set) var worth: [AppsItem] = []
    private(set) var guesses: [AppsItem] = []
    private(set) var small: [AppsItem] = []
    private(set) var check: [AppsItem] = []
    /// Used, not sorted, and to be left as it is.
    private(set) var leftAsIs = 0

    /// - Parameters:
    ///   - waiting: guesses about what wasn't used in this range.
    ///   - leftAlone: what the user said to leave as it is, by key.
    init(_ items: [AppsItem], waiting: [AppsItem] = [], leftAlone: Set<String> = [], range: AppsRange) {
        let open = items.filter { $0.source == .none && !$0.perVideo && $0.row.bundleId != ActivityTracker.selfBundleId }
        let unsorted = open.filter { !leftAlone.contains($0.target) }
        leftAsIs = open.count - unsorted.count
        let least = Self.least(range), rest = unsorted.filter { $0.row.seconds < least }
        worth = unsorted.filter { $0.row.seconds >= least }
        guesses = rest.filter { $0.suggestion != nil } + waiting.filter { !leftAlone.contains($0.target) }
        small = rest.filter { $0.suggestion == nil }
        // What smart categories did first: those are guesses about this user.
        check = items.filter { $0.source == .smart } + items.filter { $0.source == .builtIn && !$0.perVideo }
    }

    subscript(pass: Pass) -> [AppsItem] {
        switch pass {
        case .worth: return worth
        case .guesses: return guesses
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
