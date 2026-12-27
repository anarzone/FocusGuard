import SwiftUI

// The picture behind the screens that take over: the same sky, mountains and
// water as My day, on a whole screen. Mountains are drawn once; whatever moves
// is stretched, slid or faded, because drawing a whole screen many times a
// second is what a slow Mac can't keep up with.

/// Where things are, as shares of the screen.
struct MomentLayout: Equatable {
    let size: CGSize

    /// Where the water starts.
    var horizon: CGFloat { size.height * 0.75 }
    /// A mountain of height 1.
    var rise: CGFloat { size.height * 0.5375 }
    var edge: CGFloat { size.width * 0.056 }
    var top: CGFloat { size.height * 0.08 }
    var bigText: CGFloat { min(122, max(68, size.width * 0.092)) }
    var sunRadius: CGFloat { min(96, size.height * 0.12) }

    /// How far mountains of `height` may stretch, so that they end below words that end at `bottom`.
    func lift(under bottom: CGFloat, height: Float) -> CGFloat {
        guard height > 0.01, bottom > 0 else { return 1 }
        return min(1, max(0.25, (horizon - bottom - 44) / (CGFloat(height) * rise)))
    }
}

extension RidgeSky {
    /// The sun of this time of day; at night the moon.
    var disc: NSColor {
        self == .night ? NSColor(srgbRed: 0xF4 / 255, green: 0xEB / 255, blue: 0xD0 / 255, alpha: 1)
            : self == .gold ? NSColor(srgbRed: 1, green: 0xF8 / 255, blue: 0xE4 / 255, alpha: 1)
            : NSColor(srgbRed: 1, green: 0xC5 / 255, blue: 0x33 / 255, alpha: 1)
    }

    /// The light around it.
    var glow: NSColor {
        self == .night ? disc.withAlphaComponent(0.3)
            : self == .gold ? disc.withAlphaComponent(0.8)
            : NSColor(srgbRed: 1, green: 232 / 255, blue: 170 / 255, alpha: 0.75)
    }

    /// What the sky turns to as the sun goes down.
    var dusk: [Gradient.Stop] {
        self == .night
            ? [.init(color: Color(red: 6 / 255, green: 10 / 255, blue: 24 / 255).opacity(0.45), location: 0)]
            : [.init(color: Color(red: 222 / 255, green: 92 / 255, blue: 112 / 255).opacity(0.5), location: 0),
               .init(color: Color(red: 1, green: 158 / 255, blue: 128 / 255).opacity(0.42), location: 0.75)]
    }

    /// Time away, on the shore.
    var away: Color { self == .night ? Color(red: 1, green: 138 / 255, blue: 92 / 255) : RidgeSky.drift }

    /// Under a button that isn't the main one, and one that still waits.
    var button: Color { .white.opacity(self == .night ? 0.16 : 0.5) }
    var waitingButton: Color { .white.opacity(self == .night ? 0.07 : 0.24) }
}

/// Mountains on a whole screen, with their snow.
struct MomentRidge: View, Equatable {
    /// A value each `step`, 0 to 1.
    var heights: [Float]
    var step: TimeInterval = 60
    var window: ClosedRange<TimeInterval>
    /// Held long enough for snow: the peaks get it.
    var deep: [RidgeStretch] = []
    /// Where the snow goes by, when that's less than all of it.
    var snow: [Float]?
    let sky: RidgeSky
    let layout: MomentLayout

    var body: some View {
        Canvas { context, size in
            let shape = RidgePicture.Shape(size: size, window: window, horizon: layout.horizon, rise: layout.rise, step: step)
            let ridge = shape.area(heights)
            context.fill(ridge, with: .color(sky.mountain))
            var inside = context
            inside.clip(to: ridge)
            inside.fill(ridge.offsetBy(dx: -size.width * 0.027, dy: layout.rise * 0.107), with: .color(sky.shade))
            for stretch in deep {
                if let cap = shape.cap(snow ?? heights, stretch, tooth: size.width * 0.0095) { inside.fill(cap, with: .color(.white.opacity(0.95))) }
            }
        }
        .accessibilityHidden(true)
    }
}

/// The pale hills behind: a usual day.
struct MomentHills: View, Equatable {
    var heights: [Float]
    var window: ClosedRange<TimeInterval>
    let sky: RidgeSky
    let layout: MomentLayout

    var body: some View {
        Canvas { context, size in
            let shape = RidgePicture.Shape(size: size, window: window, horizon: layout.horizon, rise: layout.rise * 0.9)
            context.fill(shape.area(heights), with: .color(sky.far))
        }
        .accessibilityHidden(true)
    }
}

/// Everything below the mountains.
struct MomentWater: View {
    let sky: RidgeSky
    let layout: MomentLayout
    var isStill = false

    var body: some View {
        ZStack(alignment: .top) {
            sky.water
            MomentRipples(isStill: isStill)
        }
        .frame(height: layout.size.height - layout.horizon)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

/// A few words in the picture. VoiceOver leaves them out: the sentences say the same.
struct MomentLabel: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 17, weight: .semibold).monospacedDigit())
            .fixedSize()
            .accessibilityHidden(true)
    }

    static func width(_ text: String) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 17, weight: .semibold)]).width.rounded(.up)
    }
}

// MARK: - Buttons

/// The screens' buttons: one yellow, one white at most, the rest see-through.
/// One that still waits fills up as its seconds pass.
struct MomentButton: View {
    enum Look { case go, plain, quiet }

    let title: String
    var look: Look = .quiet
    /// The key that presses it too, as its cap says.
    var key: String?
    var wait = 0
    var secondsLeft = 0
    let sky: RidgeSky
    var isSmall = false
    let action: () -> Void
    /// Keys go to the app in front: the caps show only while that's this one.
    @Environment(\.controlActiveState) private var activity

    private var isWaiting: Bool { secondsLeft > 0 }
    private var ink: Color { look == .quiet ? sky.ink : RidgeSky.day.ink }

    var body: some View {
        Button(action: action) {
            HStack(spacing: isSmall ? 8 : 12) {
                Text(isWaiting ? String(localized: "\(title), in \(secondsLeft) s", comment: "On a button that opens in a few seconds: 2 minutes on x.com, in 4 s") : title)
                    .font(.system(size: isSmall ? 15 : 18, weight: look == .go ? .bold : .semibold).monospacedDigit())
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let key, !isWaiting, activity != .inactive || UITestMode.isQuiet {
                    Text(key)
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(ink.opacity(0.12)))
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(ink)
            .padding(.horizontal, isSmall ? 18 : 26)
            .frame(height: isSmall ? 46 : 56)
            .background { ground }
            .contentShape(Capsule())
        }
        .buttonStyle(MomentPress())
        .disabled(isWaiting)
        .accessibilityLabel(isWaiting ? String(localized: "\(title), available in \(secondsLeft) seconds", comment: "Plural on secondsLeft: 1 second / 2 seconds") : title)
    }

    @ViewBuilder private var ground: some View {
        switch look {
        case .go:    Capsule().fill(RidgeSky.sun)
        case .plain: Capsule().fill(.white)
        case .quiet:
            Capsule().fill(isWaiting ? sky.waitingButton : sky.button)
                .overlay(alignment: .leading) {
                    if isWaiting {
                        Rectangle().fill(sky.button)
                            .scaleEffect(x: 1 - CGFloat(secondsLeft) / CGFloat(max(1, wait)), anchor: .leading)
                            .animation(.linear(duration: 1), value: secondsLeft)
                    }
                }
                .clipShape(Capsule())
        }
    }
}

private struct MomentPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A row of buttons that gets smaller before it runs off a narrow screen.
struct MomentButtons<Content: View>: View {
    @ViewBuilder let content: (_ isSmall: Bool) -> Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { content(false) }.fixedSize()
            HStack(spacing: 10) { content(true) }.fixedSize()
            HStack(spacing: 8) { content(true) }
        }
    }
}
