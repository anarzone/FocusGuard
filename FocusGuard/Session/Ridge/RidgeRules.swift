import Foundation

/// Every threshold behind the day's picture and what it says, in one place.
/// They were tried on 74 real days in December 2026, each day judged with
/// only the days before it. What didn't beat chance there isn't here: a time
/// you usually slip, where today is heading, long tool runs.
enum RidgeRules {
    // MARK: Days

    /// Working days looked back on.
    static let periodDays = 28
    /// Nothing is said about habits before this many.
    static let namingDays = 7
    /// A day off isn't a working day (the Analyzer's own rule).
    static let workingDayTracked = AnalyzerLimits.workingDayTracked
    static let workingDayFocus = AnalyzerLimits.workingDayFocus
    /// When the day starts over until enough days say when nothing happens.
    static let startHour = 4
    /// An hour with less than this share of all time is quiet.
    static let quietHour = 0.01

    // MARK: Stretches

    /// A break this short doesn't end a stretch.
    static let grace: TimeInterval = 60
    /// Focus this short isn't a stretch.
    static let solid: TimeInterval = 2 * 60
    static let deep: TimeInterval = 25 * 60
    /// Stretches this long count when asking what ends them.
    static let endedAfter: TimeInterval = 5 * 60
    /// An answer that sat for less was there when the user came back.
    static let shortestSat: TimeInterval = 12

    /// Answers that sat for less than this on a day aren't worth a word.
    static let satWorthSaying: TimeInterval = 60

    // MARK: Best hours

    /// An hour gets a rate from this much tracked on an average day.
    static let hourTracked: TimeInterval = 7 * 60
    /// The best two hours are named only this far above the whole day's rate.
    static let hoursLead = 0.10
    /// Two hours on one day, to say how they went.
    static let windowTracked: TimeInterval = 20 * 60
    /// Other such windows that day, to compare with.
    static let otherWindows = 3

    // MARK: What leads you off

    /// A distraction this short isn't one.
    static let distraction: TimeInterval = 60
    static let leadTimes = 5
    /// How many times over its share of opened apps and sites.
    static let leadLift = 1.5

    // MARK: Beating chance

    /// Days a habit is checked on, latest first, each with only the days
    /// before it.
    static let checkedDays = 14
    static let enoughChecked = 7
    /// It's told when chance alone would be right this often at most one time
    /// in twenty. On shuffled days, where there's nothing to find, about 1 in
    /// 25 got through.
    static let luck = 0.05

    // MARK: The one question

    /// Something neither work nor a distraction is asked about when it ends
    /// this share of stretches, this many times.
    static let askShare = 0.25
    static let askTimes = 10
    /// Times something ended a stretch before that's said about it. Lower: it's
    /// only a count, beside the app the user is looking at.
    static let endedTimes = 3

    // MARK: Session length

    static let tries = 5
    static let finished = 0.7
    static let shortest = 25

    // MARK: Which finding

    /// A finding said in the last few days counts this much.
    static let saidAgain = 0.2
    /// The longest stretch has no cost: it's said when nothing else is.
    static let longestWorth: TimeInterval = 12 * 60
}

/// The two limits the Analyzer and this share, free of the Analyzer's other
/// types.
enum AnalyzerLimits {
    static let workingDayTracked: TimeInterval = 60 * 60
    static let workingDayFocus: TimeInterval = 15 * 60
}
