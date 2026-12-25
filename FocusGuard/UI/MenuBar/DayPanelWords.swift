import Foundation

/// What the panel says, worked out apart from the view so tests can pin it.
/// One line in large type, one under it, one reason for the length.
struct DayPanelWords: Equatable {
    var big: String
    var under: String

    /// Nothing running: today so far, and what's left to the goal.
    static func ready(worked: TimeInterval, goal: TimeInterval) -> DayPanelWords {
        DayPanelWords(big: duration(worked), under: toGoal(worked: worked, goal: goal))
    }

    /// `ran` is the session's own time, without pauses.
    static func session(shown: TimeInterval, ran: TimeInterval, unbroken: TimeInterval?, paused: Bool) -> DayPanelWords {
        let under: String
        if paused {
            under = String(localized: "Paused")
        } else if let unbroken, unbroken >= 60 {
            under = String(localized: "\(duration(unbroken)) unbroken", comment: "A duration: 28m unbroken, focus without a break")
        } else if ran < RidgeRules.solid {
            under = String(localized: "Just started")
        } else {
            // Back from something, or in an app that's neither: no stretch yet.
            under = String(localized: "\(duration(ran)) into this session", comment: "A duration: 12m into this session")
        }
        return DayPanelWords(big: SessionClock.format(shown), under: under)
    }

    /// Off to a distraction for `away` seconds. A minute doesn't end anything,
    /// and while a tool the user left `working` still is, nothing does.
    static func drifted(away: TimeInterval, unbroken: TimeInterval?, working: String? = nil) -> DayPanelWords {
        let left = Int((RidgeRules.grace - away).rounded(.up))
        let under: String
        if let unbroken, unbroken >= 60, let working {
            under = String(localized: "\(working) is still working. Your \(duration(unbroken)) still count.", comment: "A tool, then a duration such as 28m")
        } else if let unbroken, unbroken >= 60 {
            under = left > 0
                ? String(localized: "Come back within \(left) seconds and your \(duration(unbroken)) still count.",
                         comment: "Plural on seconds; the second is a duration such as 28m")
                : String(localized: "That ended your \(duration(unbroken)). Go back to start again.", comment: "A duration such as 28m")
        } else {
            under = String(localized: "Go back to your session.")
        }
        return DayPanelWords(big: String(localized: "Still there?", comment: "Asked when the user drifted to a distraction in a session"), under: under)
    }

    static func done(ran: TimeInterval, worked: TimeInterval, goal: TimeInterval) -> DayPanelWords {
        DayPanelWords(big: duration(max(60, ran)), under: worked >= goal
                      ? String(localized: "Goal reached, \(duration(worked)) today", comment: "A duration such as 5h 12m")
                      : toGoal(worked: worked, goal: goal))
    }

    static func rest(left: TimeInterval, until: Date) -> DayPanelWords {
        DayPanelWords(big: SessionClock.format(left), under: String(localized: "On a break until \(menuClock(until))"))
    }

    /// How the session went, in one line.
    ///
    /// - Parameter focused: all the work in it, however short the runs.
    static func recap(longest: TimeInterval, focused: TimeInterval, drift: (name: String, seconds: TimeInterval)?) -> String {
        guard longest >= 60 || focused >= 60 else { return String(localized: "No work was tracked in it.", comment: "About the session that just ended") }
        guard longest >= 60 else {
            return String(localized: "\(duration(focused)) of work, never a whole minute at a time.", comment: "A duration, about the session that just ended")
        }
        let longest = duration(longest)
        guard let drift else { return String(localized: "Longest stretch \(longest). No drift.", comment: "A duration") }
        return String(localized: "Longest stretch \(longest). Most drift: \(drift.name), \(duration(max(60, drift.seconds))).",
                      comment: "A duration, an app or site, and how long the user spent there")
    }

    private static func toGoal(worked: TimeInterval, goal: TimeInterval) -> String {
        worked >= goal ? String(localized: "Goal reached")
            : String(localized: "\(duration((goal - worked + 59).rounded(.down))) to your goal", comment: "A duration: 44m to your goal")
    }

    static func duration(_ seconds: TimeInterval) -> String { FocusGoal.format(minutes: Int(max(0, seconds)) / 60) }

    // MARK: The length

    /// What the panel opens on: the length the user finishes, or until that's
    /// known the `usual` one, cut short for a meeting.
    static func opening(suggested: RidgeKnown.Suggestion, usual: Int, call: Date?, now: Date) -> Int {
        guard suggested.reason == .start else { return suggested.minutes }
        return call.flatMap { MeetingFit.minutes(usual, now: now, meeting: $0) } ?? usual
    }

    /// Why this length, or when it would end if the user picked another.
    static func reason(for minutes: Int, known: RidgeKnown, suggested: RidgeKnown.Suggestion, call: Date?, now: Date) -> String {
        guard minutes > 0 else { return String(localized: "No end. It counts up until you stop.") }
        guard minutes == suggested.minutes else {
            let end = now.addingTimeInterval(Double(minutes * 60))
            if let call, end > call {
                return String(localized: "That runs past \(menuClock(call)), when you have something.", comment: "A time: the next meeting's")
            }
            return String(localized: "Until \(menuClock(end)).", comment: "When the session being set up would end: Until 17:51.")
        }
        let at = call.map(menuClock) ?? ""
        switch suggested.reason {
        case .habit:
            let share = tenths(known.lengths.first { $0.minutes == minutes })
            let usual = String(localized: "Your usual. You finish it \(share) times in 10.", comment: "How often a session of this length ran to its end")
            return call == nil ? usual : usual + " " + String(localized: "It fits before \(at).", comment: "A time: the next meeting's")
        case .start:      return String(localized: "A short one to start with. It learns what you finish.")
        case .beforeCall: return String(localized: "Short, so it ends before \(at).", comment: "A time: the next meeting's")
        case .afterCall:  return String(localized: "You have something at \(at). Better after it.", comment: "A time: the next meeting's")
        }
    }

    /// Out of 10, never more than was earned.
    static func tenths(_ length: RidgeKnown.Length?) -> Int { Int(((length?.share ?? 0) * 10).rounded(.down)) }

    /// Under a length: how often the user finished one like it.
    static func odds(for minutes: Int, known: RidgeKnown) -> String {
        guard minutes > 0 else { return String(localized: "no end", comment: "Under Open: a session without a length") }
        guard let length = known.lengths.first(where: { $0.minutes == minutes }), length.started >= RidgeRules.tries else {
            return String(localized: "not yet", comment: "Under a session length: not tried often enough to say how often it's finished")
        }
        return String(localized: "\(tenths(length)) in 10", comment: "Under a session length: how often it's finished")
    }

    /// A short one, the user's own, a long one, and one with no end.
    ///
    /// - Parameter own: the length the panel opened on, always among them.
    static func lengths(known: RidgeKnown, own: Int) -> [Int] {
        let taken = [25, 90, 0]
        let middle = [own, known.suggestion().minutes].first { !taken.contains($0) } ?? 50
        return [25, middle, 90].sorted() + [0]
    }
}
