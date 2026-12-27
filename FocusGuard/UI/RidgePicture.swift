import SwiftUI

/// The colours of the picture. The sky follows the time of day; night has
/// lighter mountains, checked with the rest for colour-vision deficiency.
struct RidgeSky: Equatable {
    var top: Color
    var bottom: Color
    var far: Color
    var water: Color
    var mountain: Color
    var shade: Color
    var ink: Color
    var projects: [Color]

    static let drift = Color(red: 0xE8 / 255, green: 0x57 / 255, blue: 0x3A / 255)
    /// Bars of work beside the picture: the mountains' own colour.
    static let bar = Theme.focus
    static let sun = Color(red: 0xFF / 255, green: 0xC5 / 255, blue: 0x33 / 255)

    private static func hex(_ value: UInt32) -> Color {
        Color(red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
    }

    /// Blue by day, gold in the evening, dark at night, and always dark in
    /// dark mode: a bright sky at midnight would be a lamp in the face.
    static func at(hour: Int, dark: Bool) -> RidgeSky {
        if dark { return night }
        switch hour {
        case 6..<17:  return day
        case 17..<20: return gold
        default:      return night
        }
    }

    static let day = RidgeSky(top: hex(0x7CCBEB), bottom: hex(0xDDF2F4), far: hex(0xB7DFEA), water: hex(0x6BBAD6),
                              mountain: hex(0x22396A), shade: hex(0x182A52), ink: hex(0x10222E),
                              projects: [hex(0x22396A), hex(0x4FBFA6), hex(0xA23F82)])
    static let gold = RidgeSky(top: hex(0xFFC04D), bottom: hex(0xFFE9BD), far: hex(0xF6CF8B), water: hex(0xE9A94B),
                               mountain: hex(0x22396A), shade: hex(0x182A52), ink: hex(0x10222E), projects: day.projects)
    static let night = RidgeSky(top: hex(0x0E1830), bottom: hex(0x2C4A78), far: hex(0x36568A), water: hex(0x1C3557),
                                mountain: hex(0x6F98F5), shade: hex(0x5279D6), ink: hex(0xEAF2F8),
                                projects: [hex(0x6F98F5), hex(0x8CEBD6), hex(0xA8458C)])
}

/// The day as a mountain range over water. Mountains: the user, higher the
/// longer they held, white-topped from 25 minutes, gold once the goal is
/// reached. Water: their tools' work, and orange where an answer sat waiting.
struct RidgePicture: View, Animatable {
    let day: RidgeDay
    /// A usual day behind it. Empty until there's one.
    var usual: [Float] = []
    /// The part of the day shown, in seconds from its start.
    var window: ClosedRange<TimeInterval> = 6 * 3600...18 * 3600
    /// The minutes about to be started: drawn as a dashed climb from now.
    var preview = 0.0
    /// How far the mountains have risen, for opening: 0 to 1. They're drawn
    /// once and stretched: drawing them anew for every frame of it took the
    /// whole window off the screen on a virtual Mac.
    var risen = 1.0
    var goalReached = false
    var sky = RidgeSky.day
    /// Moments lit up behind the mountains.
    var lights: [RidgeTrace.Span] = []
    /// Projects by their colour, most work first.
    var projects: [String] = []
    /// Where the water starts, as a share of the height.
    var horizon = 0.72
    /// A mountain of height 1, as a share of the sky. Less leaves room for words.
    var peak = 0.94
    /// Minutes averaged on each side: more for a smaller picture.
    var softness = 1

    /// Only the climb is drawn again as it changes.
    var animatableData: Double {
        get { preview }
        set { preview = newValue }
    }

    var body: some View {
        ZStack {
            Canvas { context, size in drawBehind(context, shape(size), size) }
            Canvas { context, size in drawMountains(context, shape(size)) }
                // Never quite flat, so there's always something to stretch.
                .scaleEffect(x: 1, y: max(0.02, risen), anchor: UnitPoint(x: 0.5, y: horizon))
            Canvas { context, size in drawBefore(context, shape(size)) }
        }
        .clipped()
        .accessibilityHidden(true)
    }

    private func shape(_ size: CGSize) -> Shape {
        let water: CGFloat = horizon * size.height
        return Shape(size: size, window: window, horizon: water, rise: water * peak)
    }

    private var heights: [Float] { RidgeTrace.smoothed(day.trace.heights, by: softness) }

    /// The sky, the lake, what's lit up and a usual day.
    private func drawBehind(_ context: GraphicsContext, _ shape: Shape, _ size: CGSize) {
        context.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: shape.horizon)),
                     with: .linearGradient(Gradient(colors: [sky.top, sky.bottom]), startPoint: .zero, endPoint: CGPoint(x: 0, y: shape.horizon)))
        context.fill(Path(CGRect(x: 0, y: shape.horizon, width: size.width, height: size.height - shape.horizon)), with: .color(sky.water))
        for span in lights { context.fill(shape.light(span), with: .color(.white.opacity(sky == .night ? 0.22 : 0.55))) }
        if !usual.isEmpty { context.fill(shape.area(RidgeTrace.smoothed(usual, by: 14)), with: .color(sky.far)) }
    }

    private func drawMountains(_ context: GraphicsContext, _ shape: Shape) {
        let heights = heights
        guard !heights.isEmpty else { return }
        let ridge = shape.area(heights)
        context.fill(ridge, with: .color(sky.mountain))
        var inside = context
        inside.clip(to: ridge)
        inside.fill(ridge.offsetBy(dx: -shape.x(9 * 60) + shape.x(0), dy: shape.rise * 0.12), with: .color(sky.shade))
        for stretch in day.stretches where stretch.held >= RidgeRules.deep {
            if let cap = shape.cap(heights, stretch) { context.fill(cap, with: .color(goalReached ? RidgeSky.sun : .white.opacity(0.95))) }
        }
    }

    /// The water, the shore, and the climb about to be started.
    private func drawBefore(_ context: GraphicsContext, _ shape: Shape) {
        for (index, project) in projects.prefix(sky.projects.count).enumerated() {
            guard let work = day.trace.tools[project] else { continue }
            context.fill(shape.water(work), with: .color(sky.projects[index].opacity(0.55)))
        }
        for span in day.trace.sat { context.fill(shape.drop(span), with: .color(RidgeSky.drift)) }
        for span in day.trace.away { context.fill(shape.shore(span), with: .color(RidgeSky.drift)) }
        for span in day.trace.calls { context.fill(shape.shore(span), with: .color(.white)) }
        guard preview >= 1 else { return }
        let heights = heights, from = heights.last ?? 0
        let climb = shape.area([from] + RidgeTrace.preview(from: from, minutes: Int(preview)), from: max(0, heights.count - 1))
        context.fill(climb, with: .color(sky.mountain.opacity(0.2)))
        context.stroke(climb, with: .color(sky.ink), style: StrokeStyle(lineWidth: 1.25, dash: [4, 4]))
    }

    /// Times and heights to points.
    struct Shape {
        let size: CGSize
        let window: ClosedRange<TimeInterval>
        let horizon: CGFloat
        /// A mountain of height 1.
        let rise: CGFloat
        /// What one height stands for.
        var step: TimeInterval = 60
        private var depth: CGFloat { (size.height - horizon) * 0.8 }

        func x(_ seconds: TimeInterval) -> CGFloat {
            let length = max(1, window.upperBound - window.lowerBound)
            return CGFloat((seconds - window.lowerBound) / length) * size.width
        }

        private func y(_ height: Float) -> CGFloat { horizon - CGFloat(height) * rise }
        private func point(_ index: Int, _ height: Float) -> CGPoint { CGPoint(x: x(Double(index) * step), y: y(height)) }

        /// - Parameter first: the step the first value is for.
        func area(_ heights: [Float], from first: Int = 0) -> Path {
            Path { path in
                guard let last = heights.indices.last else { return }
                path.move(to: point(first, 0))
                for (index, height) in heights.enumerated() { path.addLine(to: point(first + index, height)) }
                path.addLine(to: point(first + last, 0))
                path.closeSubpath()
            }
        }

        /// The white top of a stretch: its peak, with a jagged edge below.
        /// - Parameter points: how wide half a tooth is.
        func cap(_ heights: [Float], _ stretch: RidgeStretch, tooth points: CGFloat = 4) -> Path? {
            let from = max(0, Int(stretch.start / step)), to = min(heights.count - 1, Int((stretch.end / step).rounded(.up)) + Int(480 / step))
            guard from < to, let peak = (from...to).max(by: { heights[$0] < heights[$1] }) else { return nil }
            // Points of a tooth, so it looks the same at any width.
            let tooth = max(1, Int((points / max(0.01, x(step) - x(0))).rounded())), low = heights[peak] - 0.15
            var left = peak, right = peak
            while left > from, heights[left - 1] > low { left -= 1 }
            while right < to, heights[right + 1] > low { right += 1 }
            guard left < right else { return nil }
            return Path { path in
                path.move(to: point(left, heights[left]))
                for minute in left...right { path.addLine(to: point(minute, heights[minute])) }
                for (index, minute) in stride(from: right, to: left, by: -tooth).enumerated() {
                    path.addLine(to: point(minute, min(heights[minute], low + (index.isMultiple(of: 2) ? -0.01 : 0.055))))
                }
                path.closeSubpath()
            }
        }

        /// Only the top edge.
        func edge(_ heights: [Float], from first: Int = 0) -> Path {
            Path { path in
                for (index, height) in heights.enumerated() {
                    if index == 0 { path.move(to: point(first, height)) } else { path.addLine(to: point(first + index, height)) }
                }
            }
        }

        /// The tools' work, downwards: full depth when one worked all along.
        func water(_ work: [Float]) -> Path {
            let values = RidgeTrace.smoothed(work, by: 1).map { CGFloat(min(1, $0 / 1.05)) * depth }
            func x(_ step: Double) -> CGFloat { self.x(step * RidgeTrace.toolStep) }
            return Path { path in
                guard let first = values.first, let last = values.last else { return }
                path.move(to: CGPoint(x: x(0), y: horizon))
                path.addLine(to: CGPoint(x: x(0), y: horizon + first))
                for index in values.indices.dropLast() {
                    path.addQuadCurve(to: CGPoint(x: x(Double(index) + 1), y: horizon + (values[index] + values[index + 1]) / 2),
                                      control: CGPoint(x: x(Double(index) + 0.5), y: horizon + values[index]))
                }
                path.addLine(to: CGPoint(x: x(Double(values.count)), y: horizon + last))
                path.addLine(to: CGPoint(x: x(Double(values.count)), y: horizon))
                path.closeSubpath()
            }
        }

        /// An answer that sat: deeper the longer it did.
        func drop(_ span: RidgeTrace.Span) -> Path {
            let middle = x((span.start + span.end) / 2), half = max(6, (x(span.end) - x(span.start)))
            let deep = min(depth, (size.height - horizon) * (0.25 + 0.06 * CGFloat((span.end - span.start) / 60)))
            return Path { path in
                path.move(to: CGPoint(x: middle - half, y: horizon))
                path.addCurve(to: CGPoint(x: middle, y: horizon + deep), control1: CGPoint(x: middle - half * 0.4, y: horizon),
                              control2: CGPoint(x: middle - half * 0.28, y: horizon + deep))
                path.addCurve(to: CGPoint(x: middle + half, y: horizon), control1: CGPoint(x: middle + half * 0.28, y: horizon + deep),
                              control2: CGPoint(x: middle + half * 0.4, y: horizon))
                path.closeSubpath()
            }
        }

        /// A column of light over a moment of the day.
        func light(_ span: RidgeTrace.Span) -> Path {
            let left = x(span.start), width = max(5, x(span.end) - left)
            return Path(roundedRect: CGRect(x: left, y: horizon - rise * 1.04, width: width, height: rise * 1.04), cornerRadius: 5)
        }

        /// Time away, as a line on the shore.
        func shore(_ span: RidgeTrace.Span) -> Path {
            let left = x(span.start), width = max(3, x(span.end) - left)
            return Path(roundedRect: CGRect(x: left, y: horizon - 2, width: width, height: 4), cornerRadius: 2)
        }
    }
}
