import Foundation

/// The session as one climb, for the block screen: up while they worked, down
/// while they're away, and the way that's left to its end. By the same rules
/// as the day's mountains (`RidgeTrace`), at a finer step. Times are seconds
/// from the session's start.
struct BlockClimb: Equatable {
    static let step: TimeInterval = 5

    struct Peak: Equatable {
        let at: TimeInterval
        let height: Float
        /// How long it was held, in minutes.
        let minutes: Int
    }

    /// Where the way up ends: the session's end, or a while on for one without an end.
    let end: TimeInterval
    let hasEnd: Bool
    /// The part on screen.
    let window: ClosedRange<TimeInterval>
    /// A value each `step`, up to now.
    let heights: [Float]
    /// From now on: up to the end, then down.
    let ahead: [Float]
    /// Stretches with snow on them.
    let deep: [RidgeStretch]
    /// Earlier times away, then this one.
    let away: [RidgeTrace.Span]
    /// The top of the stretch they left.
    let peak: Peak?

    /// - Parameters:
    ///   - pieces: what was tracked in the session.
    ///   - left: when they went to what's blocked. It's time away from there on, whatever a tool does meanwhile.
    ///   - timeLeft: nil for a session without an end.
    init(_ pieces: [RidgeInput.Piece], runs: [RidgeInput.Run] = [], left: TimeInterval, now: TimeInterval, timeLeft: TimeInterval?) {
        let now = max(0, now), left = min(max(0, left), now)
        let before = pieces.filter { $0.start < left && $0.end > $0.start }.map { piece in
            RidgeInput.Piece(start: max(0, piece.start), end: min(piece.end, left), kind: piece.kind, key: piece.key)
        }
        let priced = RidgeDay.Priced.make(before, runs: runs) + [RidgeDay.Priced(start: left, end: now, kind: .away(.distraction), key: "")]
        hasEnd = timeLeft != nil
        // Without an end, to the full minute: the picture isn't drawn anew each second for that.
        end = timeLeft.map { now + max(0, $0) } ?? ((now + max(15 * 60, now * 0.4)) / 60).rounded(.up) * 60
        window = -min(900, max(180, end * 0.2))...end + min(1800, max(360, end * 0.38))
        // It starts at the water: nothing came before.
        let reach = 6, flat = [Float](repeating: 0, count: reach)
        let heights = Array(RidgeTrace.smoothed(flat + RidgeTrace.heights(priced, until: now, step: Self.step), by: reach).dropFirst(reach))
        self.heights = heights
        let last = heights.last ?? 0
        self.left = Int(((end - now) / Self.step).rounded())
        ahead = [last] + RidgeTrace.ahead(from: last, length: end - now, step: Self.step)
        let stretches = RidgeDay.stretches(priced)
        deep = stretches.filter { $0.held >= RidgeRules.deep }
        away = priced.filter { $0.kind == .away(.distraction) && $0.start < left && $0.seconds > RidgeRules.grace * 0.9 }
            .map { RidgeTrace.Span(start: $0.start, end: $0.end) } + [RidgeTrace.Span(start: left, end: now)]
        // The one they were in, not one from before a longer break.
        guard let stretch = stretches.last, left - stretch.end <= RidgeRules.grace, !heights.isEmpty else {
            peak = nil
            return
        }
        let range = min(heights.count - 1, Int(stretch.start / Self.step))...min(heights.count - 1, Int((stretch.end / Self.step).rounded(.up)) + 1)
        let highest = range.max { heights[$0] < heights[$1] } ?? range.lowerBound
        peak = Peak(at: Double(highest) * Self.step, height: heights[highest], minutes: Int(stretch.held / 60))
    }

    /// When they left: `streak` is when the escalation began to count, which it
    /// does anew after a pass. Time on distractions right before belongs to it.
    /// Nothing is tracked while the block screen is up, so there may be a gap
    /// before a pass; a longer one and nobody was there, and the session pauses.
    static func left(_ pieces: [RidgeInput.Piece], streak: TimeInterval) -> TimeInterval {
        var left = streak
        for piece in pieces.reversed() where piece.start < left {
            guard piece.kind == .distraction, left - piece.end <= 5 * 60 else { break }
            left = piece.start
        }
        return max(0, left)
    }

    /// Steps from now to the end.
    private let left: Int

    /// The climb as it would be with the rest of the session on it.
    var finished: [Float] { heights + ahead.dropFirst().prefix(left) }

    var endHeight: Float { finished.last ?? 0 }

    /// Where a moment is across the screen, 0 to 1.
    func across(_ seconds: TimeInterval) -> CGFloat {
        CGFloat((seconds - window.lowerBound) / (window.upperBound - window.lowerBound))
    }

    /// The highest point left of `edge`, 0 to 1, with what's still ahead.
    func highest(before edge: CGFloat) -> Float {
        (heights + ahead.dropFirst()).enumerated().filter { (0...edge).contains(across(Double($0.offset) * Self.step)) }.map(\.element).max() ?? 0
    }

    /// Where "x.com 1:42" goes under the shore: from where they left, but clear
    /// of the clock at the session's end and of the screen's edges.
    static func labelStart(_ start: CGFloat, width: CGFloat, clock: ClosedRange<CGFloat>?, room: ClosedRange<CGFloat>) -> CGFloat {
        var x = min(start, room.upperBound - width)
        if let clock, x + width + 18 > clock.lowerBound, x < clock.upperBound + 18 { x = clock.lowerBound - 18 - width }
        return max(room.lowerBound, x)
    }
}
