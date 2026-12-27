import SwiftUI

/// What the break screen draws and says about the day it's in.
struct BreakDay: Equatable {
    /// A value a minute from the day's start, with the slope down that a break is.
    var heights: [Float] = []
    /// The part of the day on screen. Now is near its right edge.
    var window: ClosedRange<TimeInterval> = 0...4 * 3600
    var usual: [Float] = []
    /// Stretches with snow on them.
    var deep: [RidgeStretch] = []
    var worked: TimeInterval = 0
    /// Nil on a day off.
    var goal: TimeInterval?
    /// The session the break follows: its highest minute, and how long it ran.
    var peak: Peak?

    struct Peak: Equatable {
        let minute: Int
        let minutes: Int
    }

    /// Now, across the screen.
    static let now = 0.94
    /// At least this much of the day.
    static let least: TimeInterval = 4 * 3600

    init() {}

    /// - Parameter session: the one that just ended, and how long it ran without its pauses.
    init(_ report: RidgeReport, session: (span: DateInterval, running: TimeInterval)?, goal: TimeInterval, isDayOff: Bool) {
        let today = report.today, now = max(0, report.at.timeIntervalSince(report.start))
        let first = today.stretches.first?.start ?? now
        let shown = max(Self.least, (now - max(0, first - 1800)) / Self.now)
        window = now - shown * Self.now...now + shown * (1 - Self.now)
        heights = today.trace.heights + RidgeTrace.preview(from: today.trace.heights.last ?? 0, minutes: 0)
            .prefix(Int((shown * (1 - Self.now) / 60).rounded(.up)) + 1)
        heights = RidgeTrace.smoothed(heights, by: 1)
        usual = RidgeTrace.smoothed(report.usual, by: 14)
        deep = today.stretches.filter { $0.held >= RidgeRules.deep }
        worked = today.worked
        self.goal = isDayOff ? nil : goal
        guard let session, session.running >= 60 else { return }
        let from = max(0, Int(session.span.start.timeIntervalSince(report.start) / 60))
        let to = min(heights.count - 1, Int(session.span.end.timeIntervalSince(report.start) / 60) + 1)
        guard from < to, let highest = (from...to).max(by: { heights[$0] < heights[$1] }), heights[highest] > 0.05 else { return }
        peak = Peak(minute: highest, minutes: Int((session.running / 60).rounded()))
    }

    /// Where a minute of the day is, 0 to 1.
    func across(_ minute: Int) -> CGFloat {
        CGFloat((Double(minute) * 60 - window.lowerBound) / (window.upperBound - window.lowerBound))
    }

    /// The highest point left of `edge`, 0 to 1: what words there have to stay above.
    func highest(before edge: CGFloat) -> Float {
        heights.indices.filter { (0...edge).contains(across($0)) }.map { heights[$0] }.max() ?? 0
    }

    /// How high the mountains are at `share` of the screen, 0 to 1.
    func height(at share: CGFloat) -> Float {
        let minute = Int((window.lowerBound + Double(share) * (window.upperBound - window.lowerBound)) / 60)
        return heights.indices.contains(minute) ? heights[minute] : 0
    }
}

/// The sun's way down. It's gone behind the mountains at the very moment the
/// break is over, whatever the day looks like: that's what the screen promises.
struct BreakSunset: Equatable {
    let from: CGPoint
    /// Here nothing of it is left to see.
    let to: CGPoint
    /// Down to here it touches no mountain.
    let clear: CGFloat

    /// It moves this much to the right meanwhile, as a share of the screen.
    private static let across: CGFloat = 0.047
    /// Where it may go down: right of the words, left of the last session's peak.
    private static let places: ClosedRange<CGFloat> = 0.68...0.8

    /// Where the words end at the latest. The same wherever it goes down: how
    /// they wrap decides how high the mountains are, and those decide that.
    static func wordsEnd(_ layout: MomentLayout) -> CGFloat {
        (places.lowerBound - across) * layout.size.width - layout.sunRadius * 1.4
    }

    /// - Parameter lift: how far the mountains are stretched.
    init(_ day: BreakDay, layout: MomentLayout, lift: CGFloat) {
        // As big as it gets when it breathes.
        let radius = layout.sunRadius * 1.1, size = layout.size, dips = stride(from: -1.0, through: 1.0, by: 0.05)
        /// The mountains' edge and the sun's own, column by column.
        func meet(_ x: CGFloat) -> [(edge: CGFloat, half: CGFloat)] {
            dips.map { dip in
                let share = (x + CGFloat(dip) * radius) / max(1, size.width)
                return (layout.horizon - CGFloat(day.height(at: share)) * layout.rise * lift, radius * CGFloat((1 - dip * dip).squareRoot()))
            }
        }
        func hidden(_ x: CGFloat) -> CGFloat { meet(x).map { $0.edge + $0.half }.max() ?? layout.horizon + radius }
        // The deepest valley shows it longest.
        let x = stride(from: Self.places.lowerBound, through: Self.places.upperBound, by: 0.01).map { $0 * size.width }
            .max { hidden($0) + 0.5 < hidden($1) } ?? Self.places.lowerBound * size.width
        to = CGPoint(x: x, y: hidden(x))
        from = CGPoint(x: x - Self.across * size.width, y: size.height * 0.2125)
        clear = meet(x).map { $0.edge - $0.half }.min() ?? layout.horizon
    }

    /// - Parameter gone: how much of the break is, 0 to 1. Slowly at first.
    func at(_ gone: Double) -> CGPoint {
        CGPoint(x: from.x + (to.x - from.x) * gone, y: from.y + (to.y - from.y) * pow(gone, 1.25))
    }
}

/// The break screen's words.
enum BreakCopy {
    /// What still holds the user back on a break.
    enum Blocking {
        /// Sessions block, a break doesn't.
        case none
        /// Daily limits run on.
        case limits
        /// FocusGuard never blocks anything for them.
        case never
    }

    static func until(_ end: Date, _ blocking: Blocking) -> String {
        let time = MomentText.time(end)
        switch blocking {
        case .none:   return String(localized: "Break until \(time). Nothing is blocked until then.")
        case .limits: return String(localized: "Break until \(time). Only your daily limits still count.")
        case .never:  return String(localized: "Break until \(time).")
        }
    }

    /// Where the day stands, and what the next session would do for it.
    static func over(_ day: BreakDay?, next: Int) -> String {
        guard let day, day.worked >= 60 else { return String(localized: "Ready for another \(next) minutes?", comment: "Plural on minutes: 1 minute / 2 minutes") }
        let worked = DayPanelWords.duration(day.worked)
        guard let goal = day.goal, goal > 0 else { return String(localized: "\(worked) of work so far.", comment: "A duration: 5h 12m of work so far.") }
        let asked = DayPanelWords.duration(goal)
        if day.worked >= goal {
            return worked == asked ? String(localized: "\(worked) of work so far. You've reached your goal.", comment: "A duration: 5h of work so far.")
                : String(localized: "\(worked) of work so far. That's past your goal of \(asked).", comment: "Durations: 5h 12m, 5h")
        }
        if day.worked + Double(next * 60) >= goal {
            return String(localized: "\(worked) of work so far. Another \(next) minutes gets you to your goal of \(asked).", comment: "Durations: 4h 25m, 5h")
        }
        // Rounded up, like the menu's.
        return String(localized: "\(worked) of work so far, \(DayPanelWords.duration((goal - day.worked + 59).rounded(.down))) to your goal.", comment: "Durations: 2h 10m, 2h 50m")
    }

    static let tips = [
        String(localized: "Stand up and look at something across the room."),
        String(localized: "Drink some water."),
        String(localized: "Roll your shoulders. Unclench your jaw."),
        String(localized: "Walk to another room and back."),
        String(localized: "Stretch your arms over your head for a few breaths."),
        String(localized: "Close your eyes. Just for a moment."),
    ]

    /// Another one every 20 seconds.
    static func tip(at date: Date) -> String {
        tips[Int(date.timeIntervalSinceReferenceDate / 20) % tips.count]
    }
}

/// What the break screen is showing. The controller changes it, the view follows.
@MainActor
@Observable
final class BreakStage {
    enum Phase { case resting, over }

    var phase = Phase.resting
    /// Nil until it's read.
    var day: BreakDay?
    var blocking = BreakCopy.Blocking.none
    /// The session it offers at the end, in minutes.
    var next = 45
    /// The break as it was last seen: ended early, it's gone a moment before
    /// its screen is, and the clock mustn't jump to 0:00 for that.
    @ObservationIgnored private var last: BreakState?

    func look(_ current: BreakState?) -> BreakState? {
        if let current { last = current }
        return last
    }
}

/// The break: the sun goes down behind the day's mountains, and when it's
/// gone, so is the break. It swells and shrinks slowly, to breathe along.
/// At the end the same screen offers the next session. +5, End break and Hide
/// work straight away, unless strict breaks are on: then the break runs to the
/// end and only +5 is offered.
struct BreakOverlayView: View {
    let breakManager: BreakManager
    let stage: BreakStage
    /// End break.
    var onSkip: () -> Void = {}
    /// Five more minutes, during it or after it.
    var onMore: () -> Void = {}
    /// The screen goes, the break doesn't. After it: "Not now".
    var onClose: () -> Void = {}
    /// The session offered at the end.
    var onStart: () -> Void = {}

    @AppStorage(SettingsKeys.Breaks.strictMode) private var isStrict = false
    @Environment(\.colorScheme) private var scheme
    @ReduceMotion private var reduceMotion
    /// How far the mountains have risen.
    @State private var risen = 0.0
    @State private var wordsEnd: CGFloat = 0
    /// The sky of when it came up: it doesn't change colour halfway.
    @State private var hour = Calendar.current.component(.hour, from: .now)

    private var isOver: Bool { stage.phase == .over }
    private var sky: RidgeSky { .at(hour: hour, dark: scheme == .dark) }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { clock in
            GeometryReader { room in
                scene(MomentLayout(size: room.size), now: clock.date)
            }
        }
        .ignoresSafeArea()
        .onChange(of: stage.day == nil, initial: true) { _, isMissing in
            guard !isMissing else { return }
            withAnimation(reduceMotion ? nil : .timingCurve(0.2, 0.9, 0.25, 1, duration: 0.9)) { risen = 1 }
        }
        .onChange(of: stage.phase) { _, phase in
            if phase == .over { AccessibilityNotification.Announcement(String(localized: "Break's over")).post() }
        }
    }

    private func left(_ now: Date) -> TimeInterval { stage.look(breakManager.current)?.remaining(now: now) ?? 0 }

    /// How much of the break is gone, 0 to 1.
    private func gone(_ now: Date) -> Double {
        guard !isOver, let current = stage.look(breakManager.current), current.plannedDuration > 0 else { return 1 }
        return min(1, max(0, 1 - current.remaining(now: now) / current.plannedDuration))
    }

    private func scene(_ layout: MomentLayout, now: Date) -> some View {
        let size = layout.size, gone = gone(now), day = stage.day ?? BreakDay()
        let lift = layout.lift(under: wordsEnd, height: day.highest(before: 0.6))
        let sunset = BreakSunset(day, layout: layout, lift: lift)
        // Over, it sinks on until its glow is gone too.
        let sun = isOver ? CGPoint(x: sunset.to.x, y: layout.horizon + layout.sunRadius * 2.6) : sunset.at(gone)

        return ZStack(alignment: .topLeading) {
            LinearGradient(colors: [sky.top, sky.bottom], startPoint: .top, endPoint: .bottom)
                .frame(height: layout.horizon)
            LinearGradient(stops: sky.dusk, startPoint: .top, endPoint: .bottom)
                .frame(height: layout.horizon)
                .opacity(gone)
                .animation(reduceMotion ? nil : .easeInOut(duration: 1), value: isOver)
            MomentHills(heights: day.usual, window: day.window, sky: sky, layout: layout).equatable()
            MomentSun(center: sun, radius: layout.sunRadius, sky: sky, breathes: !isOver, words: !isOver && sun.y < sunset.clear ? breath : nil, isStill: reduceMotion)
                // Where it goes down depends on the day.
                .opacity(stage.day == nil ? 0 : 1)
                .accessibilityHidden(true)
            MomentRidge(heights: day.heights, window: day.window, deep: day.deep, sky: sky, layout: layout).equatable()
                // Never quite flat, so there's always something to stretch.
                .scaleEffect(x: 1, y: max(0.02, risen * lift), anchor: UnitPoint(x: 0.5, y: 0.75))
            MomentWater(sky: sky, layout: layout, isStill: reduceMotion)
            if let peak = day.peak {
                label(String(localized: "\(peak.minutes) min", comment: "Compact minutes"), layout, x: day.across(peak.minute) * size.width,
                      y: layout.horizon - CGFloat(day.heights[peak.minute]) * layout.rise * lift - 16)
                    .opacity(risen)
            }
            words(layout, beside: BreakSunset.wordsEnd(layout) - layout.edge, now: now)
            controls(layout)
        }
        .foregroundStyle(sky.ink)
        .clipped()
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.5), value: isOver)
    }

    private var breath: MomentSun.Words {
        if reduceMotion {
            let slowly = String(localized: "Breathe slowly")
            return .init(breatheIn: slowly, breatheOut: slowly)
        }
        return .init(breatheIn: String(localized: "Breathe in"), breatheOut: String(localized: "Breathe out"))
    }

    private func label(_ text: String, _ layout: MomentLayout, x: CGFloat, y: CGFloat) -> some View {
        Text(text)
            .font(.system(size: 17, weight: .semibold).monospacedDigit())
            .fixedSize()
            .position(x: min(layout.size.width - 44, max(44, x)), y: y)
            .accessibilityHidden(true)
    }

    // MARK: - Words

    /// - Parameter beside: the room left of the sun.
    private func words(_ layout: MomentLayout, beside: CGFloat, now: Date) -> some View {
        let left = left(now)
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                Text(isOver ? String(localized: "Break's over") : MomentText.clock(left))
                    .font(.system(size: layout.bigText, weight: .heavy).monospacedDigit())
                    .kerning(-layout.bigText * 0.02)
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .accessibilityLabel(isOver ? String(localized: "Break's over")
                                        : String(localized: "Break, \(Int((left / 60).rounded(.up))) minutes left. Breathe in for 4 seconds, out for 6."))
                Text(isOver ? BreakCopy.over(stage.day, next: stage.next) : BreakCopy.until(now.addingTimeInterval(left), stage.blocking))
                    .font(.system(size: 23, weight: .semibold))
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Room for the tip is always kept, so nothing jumps.
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("break")).maxY } action: { wordsEnd = $0 + 36 }
            Text(isOver ? " " : BreakCopy.tip(at: now))
                .font(.system(size: 18))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.opacity)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.5), value: BreakCopy.tip(at: now))
                .padding(.top, 8)
                .accessibilityHidden(isOver)
        }
        .frame(maxWidth: isOver ? layout.size.width * 0.7 : beside, alignment: .leading)
        .padding(.leading, layout.edge)
        .padding(.top, layout.top)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .coordinateSpace(.named("break"))
    }

    // MARK: - Buttons

    private func controls(_ layout: MomentLayout) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            MomentButtons { isSmall in
                if isOver {
                    MomentButton(title: String(localized: "Start \(stage.next) minutes of focus"), look: .go,
                                 key: String(localized: "return", comment: "Name of the Return key"), sky: sky, isSmall: isSmall, action: onStart)
                        .keyboardShortcut(.defaultAction)
                    more(isSmall)
                    MomentButton(title: String(localized: "Not now"), key: esc, sky: sky, isSmall: isSmall, action: onClose)
                        .keyboardShortcut(.cancelAction)
                } else {
                    if !isStrict { MomentButton(title: String(localized: "End break"), look: .plain, sky: sky, isSmall: isSmall, action: onSkip) }
                    more(isSmall)
                    if !isStrict {
                        MomentButton(title: String(localized: "Hide", comment: "Button: hides the break's screen, the break goes on"), key: esc, sky: sky, isSmall: isSmall, action: onClose)
                            .keyboardShortcut(.cancelAction)
                            .help("Hide, keep the timer in the menu bar")
                    }
                }
            }
            Text(isOver ? " " : isStrict ? String(localized: "Strict breaks are on, so this one runs to the end.")
                 : sky == .night ? String(localized: "When the moon is down, the break is over.") : String(localized: "When the sun is down, the break is over."))
                .font(.system(size: 15))
                .accessibilityHidden(isOver)
        }
        .padding(.top, 14)
        .padding(.horizontal, layout.edge)
        .frame(height: max(160, layout.size.height * 0.25))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }

    private var esc: String { String(localized: "esc", comment: "Name of the Escape key") }

    private func more(_ isSmall: Bool) -> some View {
        MomentButton(title: String(localized: "\(5) more minutes"), sky: sky, isSmall: isSmall, action: onMore)
    }
}
