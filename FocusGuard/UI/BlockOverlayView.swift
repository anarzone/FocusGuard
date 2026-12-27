import SwiftUI

/// Live session details for the block screen, read once a second while it's up.
struct BlockContext {
    let sessionLabel: String
    let climb: BlockClimb
    /// Time spent in the session so far, pauses left out.
    let elapsed: TimeInterval
    /// How much of it was gone when they left.
    var into: TimeInterval
    /// Nil for open-ended sessions.
    let timeLeft: TimeInterval?
    let endsAt: Date?
    /// When they left for what's blocked.
    let left: Date
}

/// The block screen's words, from the preset and the session.
struct BlockWords: Equatable {
    /// "x.com", or the app's name.
    let place: String
    let session: String
    let preset: DriftResponse
    /// Minutes of the session gone by when they left.
    let into: Int
    /// Nil for open-ended sessions.
    let timeLeft: TimeInterval?
    let endsAt: Date?
    /// The site's tab behind the screen is paused.
    var isTabPaused = false

    /// "17 min to go". A session without an end: "27 min so far".
    var big: String {
        guard let timeLeft else {
            return into < 60 ? String(localized: "\(into) min so far") : String(localized: "\(FocusGoal.format(minutes: into)) so far", comment: "A duration: 1h 12m so far")
        }
        let minutes = max(1, Int((timeLeft / 60).rounded(.up)))
        return minutes < 60 ? String(localized: "\(minutes) min to go", comment: "Compact minutes left in a session, in big type")
            : String(localized: "\(FocusGoal.format(minutes: minutes)) to go", comment: "A duration left in a session, in big type: 1h 12m to go")
    }

    var line: String {
        if into < 2 { return String(localized: "You'd only just started \(session) when you went to \(place).", comment: "A session's name, then a site or an app") }
        if timeLeft == nil { return String(localized: "You were in the middle of \(session) when you went to \(place).", comment: "A session's name, then a site or an app") }
        return String(localized: "You were \(into) minutes into \(session) when you went to \(place).", comment: "At least 2 minutes, a session's name, then a site or an app")
    }

    var foot: String {
        if !preset.overridePolicy.allowsPass {
            guard let endsAt else { return String(localized: "\(preset.title) is on: no passes. \(place) is back when the session ends.", comment: "The preset's name, then a site or an app") }
            return String(localized: "\(preset.title) is on: no passes. \(place) is back at \(MomentText.time(endsAt)).", comment: "The preset's name, a site or an app, a time")
        }
        if isTabPaused {
            guard let endsAt else { return String(localized: "The \(place) tab is paused until the session ends.") }
            return String(localized: "The \(place) tab is paused until \(MomentText.time(endsAt)).", comment: "A site, then a time")
        }
        return String(localized: "Time on \(place) counts as time away.", comment: "A site or an app")
    }

    /// Asked before the session is ended early.
    static func end(_ session: String, minutes: Int) -> String {
        String(localized: "End \(session) now?") + " " + String(localized: "It's saved as \(minutes) minutes.", comment: "Plural on minutes: 1 minute / 2 minutes")
    }

    /// "1:42"
    static func away(_ seconds: TimeInterval) -> String {
        let s = Int(max(0, seconds))
        return "\(s / 60):\(String(format: "%02d", s % 60))"
    }

    /// A long address keeps its beginning and its end.
    static func short(_ place: String) -> String {
        place.count > 28 ? "\(place.prefix(12))…\(place.suffix(14))" : place
    }
}

/// What every display's copy of the block screen shares.
@MainActor
@Observable
final class BlockStage {
    /// Back to work was pressed: the climb goes on to the top, then the screen lifts.
    var isGoingBack = false
    /// Any way out was taken: nothing can be pressed any more.
    var isLeaving = false
    /// "End early" was pressed: asks in place.
    var isConfirming = false
    /// The day before this session, for the hills behind it.
    var hills: [Float] = []
    /// The session as it was last seen. Once they leave the screen it's over,
    /// or they're no longer away, and the screen mustn't change while it goes.
    @ObservationIgnored private var last: (context: BlockContext?, now: Date)?
    /// When they left and how far into the session, as first seen. The tracker
    /// may lose count while the screen is up: they step away from the Mac, or
    /// switch apps under it. They still left when they left.
    @ObservationIgnored private var left: (at: Date, into: TimeInterval)?
    @ObservationIgnored private var steady: [String: Any] = [:]

    func look(_ context: (Date?) -> BlockContext?, now: Date) -> (context: BlockContext?, now: Date) {
        if isLeaving, let last { return last }
        var seen = context(left?.at)
        if let left { seen?.into = left.into } else if let seen { left = (seen.left, seen.into) }
        let look = (context: seen ?? last?.context, now: now)
        last = look
        return look
    }

    /// Something else that's read live, as it was before they left the screen.
    func steady<Value>(_ name: String, _ live: () -> Value) -> Value {
        if isLeaving, let before = steady[name] as? Value { return before }
        let value = live()
        steady[name] = value
        return value
    }
}

/// Full-screen pause when a drift outlasts the preset's threshold. It shows
/// the session as one climb that slides while they're away, with the way to
/// its end still ahead, and the ways out the preset allows (`OverridePolicy`):
/// - Gentle: two minutes on it right away.
/// - Standard: two minutes on it after a 5 s countdown on the button.
/// - Strict: no pass; "for work" opens after 10 s, and the session can be
///   ended early after it's asked in place.
/// Every pass lasts 2 minutes and counts as drift.
struct BlockOverlayView: View {
    let message: OverlayMessage
    let policy: OverridePolicy

    @Environment(\.colorScheme) private var scheme
    @ReduceMotion private var reduceMotion
    @State private var risen = 0.0
    /// How much of the rest of the climb is there, after "Back to …".
    @State private var grown = 0.0
    @State private var wordsEnd: CGFloat = 0
    @State private var hour = Calendar.current.component(.hour, from: .now)

    private var stage: BlockStage { message.stage }
    private var preset: DriftResponse { MomentText.preset(for: policy) }
    private var sky: RidgeSky { .at(hour: hour, dark: scheme == .dark) }
    private var place: String { BlockWords.short(message.host ?? message.appName) }
    private var passMinutes: Int { Int((policy.passSeconds / 60).rounded()) }

    var body: some View {
        TimelineView(.periodic(from: message.shownAt, by: 1)) { clock in
            let seen = stage.look(message.context, now: clock.date)
            GeometryReader { room in
                scene(MomentLayout(size: room.size), seen.context, now: seen.now)
            }
        }
        .ignoresSafeArea()
        .onAppear { withAnimation(reduceMotion ? nil : .timingCurve(0.2, 0.9, 0.25, 1, duration: 0.9)) { risen = 1 } }
        .onChange(of: stage.isGoingBack) { _, isGoing in
            if isGoing { withAnimation(reduceMotion ? nil : .easeInOut(duration: Self.climbs)) { grown = 1 } }
        }
    }

    /// How long the rest of the climb takes, once they go back.
    static let climbs: TimeInterval = 0.8

    // MARK: - The picture

    private func scene(_ layout: MomentLayout, _ context: BlockContext?, now: Date) -> some View {
        let climb = context?.climb, lift = layout.lift(under: wordsEnd, height: climb?.highest(before: 0.62) ?? 0)
        return ZStack(alignment: .topLeading) {
            LinearGradient(colors: [sky.top, sky.bottom], startPoint: .top, endPoint: .bottom)
                .frame(height: layout.horizon)
            if !stage.hills.isEmpty {
                MomentHills(heights: stage.hills, window: 0...max(60, Double(stage.hills.count - 1) * 60), sky: sky, layout: layout).equatable()
                    .transition(.opacity)
            }
            if let climb {
                let sun = sun(climb, layout, lift)
                MomentSun(center: sun, radius: sunRadius(layout), sky: sky, isStill: reduceMotion).accessibilityHidden(true)
                ZStack {
                    BlockAhead(climb: climb, sky: sky, layout: layout).equatable()
                    MomentRidge(heights: climb.heights, step: BlockClimb.step, window: climb.window, deep: climb.deep, sky: sky, layout: layout).equatable()
                    if stage.isGoingBack {
                        // Drawn once; only the edge of what shows moves on.
                        MomentRidge(heights: climb.finished, step: BlockClimb.step, window: climb.window, deep: climb.deep, snow: climb.heights, sky: sky, layout: layout).equatable()
                            .mask(alignment: .leading) {
                                Rectangle().frame(width: layout.size.width * (climb.across(Double(climb.heights.count) * BlockClimb.step) * (1 - grown) + climb.across(climb.end) * grown))
                            }
                    }
                }
                .scaleEffect(x: 1, y: max(0.02, risen * lift), anchor: UnitPoint(x: 0.5, y: 0.75))
                MomentWater(sky: sky, layout: layout, isStill: reduceMotion)
                shore(climb, context, layout, now: now)
                if let peak = climb.peak, peak.minutes > 0 { top(peak, climb, layout, lift, sun: sun) }
            } else {
                MomentWater(sky: sky, layout: layout, isStill: reduceMotion)
            }
            words(layout, context)
            controls(layout, context, now: now)
        }
        .foregroundStyle(sky.ink)
        .clipped()
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: stage.hills.isEmpty)
    }

    private func sunRadius(_ layout: MomentLayout) -> CGFloat { min(40, layout.size.height * 0.05) }

    /// On top of where the climb ends.
    private func sun(_ climb: BlockClimb, _ layout: MomentLayout, _ lift: CGFloat) -> CGPoint {
        let radius = sunRadius(layout)
        return CGPoint(x: climb.across(climb.end) * layout.size.width,
                       y: max(radius * 1.5, layout.horizon - CGFloat(climb.endHeight) * layout.rise * lift - radius * 1.45))
    }

    /// Over the stretch they left: how long they'd held it.
    @ViewBuilder private func top(_ peak: BlockClimb.Peak, _ climb: BlockClimb, _ layout: MomentLayout, _ lift: CGFloat, sun: CGPoint) -> some View {
        let text = String(localized: "\(peak.minutes) min", comment: "Compact minutes"), wide = MomentLabel.width(text)
        let x = min(layout.size.width - wide / 2 - 16, max(wide / 2 + 16, climb.across(peak.at) * layout.size.width))
        // Close to the end there's no room beside the sun.
        if sun.x - x > wide / 2 + sunRadius(layout) * 1.4 {
            MomentLabel(text).position(x: x, y: layout.horizon - CGFloat(peak.height) * layout.rise * lift - 18).opacity(risen)
        }
    }

    /// Time away as orange on the shore, and under it where they are, and when the session ends.
    private func shore(_ climb: BlockClimb, _ context: BlockContext?, _ layout: MomentLayout, now: Date) -> some View {
        let width = layout.size.width, at = { (seconds: TimeInterval) in climb.across(seconds) * width }
        let clock = context?.endsAt.map(MomentText.time), wide = clock.map(MomentLabel.width) ?? 0, end = min(width - wide / 2 - 16, at(climb.end))
        let gone = BlockWords.away(context.map { now.timeIntervalSince($0.left) } ?? 0)
        let text = "\(place) \(gone)", start = climb.away.last.map { at($0.start) } ?? 0
        let x = BlockClimb.labelStart(start, width: MomentLabel.width(text), clock: clock == nil ? nil : end - wide / 2...end + wide / 2, room: 16...max(17, width - 16))
        return ZStack(alignment: .topLeading) {
            ForEach(climb.away.indices, id: \.self) { index in
                let span = climb.away[index]
                Capsule().fill(sky.away)
                    .frame(width: max(12, at(span.end) - at(span.start)), height: 11)
                    .offset(x: at(span.start), y: layout.horizon - 3)
            }
            MomentLabel(text).offset(x: x, y: layout.horizon + 17)
            if let clock { MomentLabel(clock).offset(x: end - wide / 2, y: layout.horizon + 17) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "\(place), away for \(gone).", comment: "Read aloud. A site or an app, then minutes and seconds: x.com, away for 1:42.")
                            + (clock.map { " " + String(localized: "The session ends at \($0).", comment: "Read aloud") } ?? ""))
    }

    // MARK: - Words

    private func words(_ layout: MomentLayout, _ context: BlockContext?) -> some View {
        let words = context.map { words($0) }
        return VStack(alignment: .leading, spacing: 14) {
            Text(words?.big ?? place)
                .font(.system(size: layout.bigText, weight: .heavy).monospacedDigit())
                .kerning(-layout.bigText * 0.02)
                .lineLimit(1)
                .minimumScaleFactor(0.4)
            Text(words?.line ?? message.motivational)
                .font(.system(size: 23, weight: .semibold))
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("block")).maxY } action: { wordsEnd = $0 }
        .frame(maxWidth: min(820, layout.size.width * 0.62), alignment: .leading)
        .padding(.leading, layout.edge)
        .padding(.top, layout.top)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .coordinateSpace(.named("block"))
    }

    private func words(_ context: BlockContext) -> BlockWords {
        BlockWords(place: place, session: context.sessionLabel, preset: preset, into: Int(context.into / 60), timeLeft: context.timeLeft,
                   endsAt: context.endsAt, isTabPaused: message.host != nil && stage.steady("tab", message.isTabPaused))
    }

    // MARK: - Ways out

    private func controls(_ layout: MomentLayout, _ context: BlockContext?, now: Date) -> some View {
        let isAsking = stage.isConfirming && context != nil
        return VStack(alignment: .leading, spacing: 14) {
            MomentButtons { isSmall in
                if isAsking {
                    button(String(localized: "Keep going"), .go, key: esc, isSmall) { stage.isConfirming = false }
                        .keyboardShortcut(.cancelAction)
                    button(String(localized: "End the session"), .plain, isSmall, action: message.onEndSession)
                } else {
                    button(stage.steady("app", message.backToAppName).map { String(localized: "Back to \($0)") } ?? String(localized: "Back to work"), .go, key: esc, isSmall,
                           action: message.onBackToWork)
                        .keyboardShortcut(.cancelAction)
                    button(String(localized: "\(place) is for work", comment: "Button. A site or an app: x.com is for work"), .quiet, wait: policy.forWorkWaitSeconds,
                           now: now, isSmall, action: message.onAllowForSession)
                        .help("Stop nudging about \(place) until this session ends.")
                    if policy.allowsPass {
                        button(String(localized: "\(passMinutes) minutes on \(place)", comment: "Button. A site or an app: 2 minutes on x.com"), .quiet,
                               key: String(localized: "return", comment: "Name of the Return key"), wait: policy.passWaitSeconds, now: now, isSmall, action: message.onOverride)
                            .keyboardShortcut(.defaultAction)
                            .help(Text("Opens \(place) for \(passMinutes) minutes. The time counts as drift.", comment: "Plural on minutes: 1 minute / 2 minutes"))
                    } else if context != nil {
                        button(String(localized: "End early", comment: "Button: end the session before its time. It asks first"), .quiet, isSmall) { stage.isConfirming = true }
                            .accessibilityHint("Asks before ending the session")
                    }
                }
            }
            Text(context.map { isAsking ? BlockWords.end($0.sessionLabel, minutes: max(1, Int($0.elapsed / 60))) : words($0).foot } ?? " ")
                .font(.system(size: 15))
                .lineLimit(2)
        }
        .padding(.top, 30)
        .padding(.horizontal, layout.edge)
        .frame(height: max(160, layout.size.height * 0.25))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .disabled(stage.isLeaving)
    }

    private var esc: String { String(localized: "esc", comment: "Name of the Escape key") }

    private func button(_ title: String, _ look: MomentButton.Look, key: String? = nil, wait: Int = 0, now: Date = .now, _ isSmall: Bool,
                        action: @escaping () -> Void) -> MomentButton {
        MomentButton(title: title, look: look, key: key, wait: wait, secondsLeft: MomentText.secondsLeft(wait: wait, shownAt: message.shownAt, now: now),
                     sky: sky, isSmall: isSmall, action: action)
    }
}

/// The way that's left: a pale climb with a dashed top.
private struct BlockAhead: View, Equatable {
    let climb: BlockClimb
    let sky: RidgeSky
    let layout: MomentLayout

    /// Where they are on the shore moves every second; this needn't be drawn again for that.
    static func == (a: BlockAhead, b: BlockAhead) -> Bool {
        a.climb.ahead == b.climb.ahead && a.climb.heights.count == b.climb.heights.count && a.climb.window == b.climb.window && a.sky == b.sky && a.layout == b.layout
    }

    var body: some View {
        Canvas { context, size in
            let shape = RidgePicture.Shape(size: size, window: climb.window, horizon: layout.horizon, rise: layout.rise, step: BlockClimb.step)
            let first = max(0, climb.heights.count - 1)
            context.fill(shape.area(climb.ahead, from: first), with: .color(sky.mountain.opacity(0.16)))
            context.stroke(shape.edge(climb.ahead, from: first), with: .color(sky.ink), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [7, 7]))
        }
        .accessibilityHidden(true)
    }
}
