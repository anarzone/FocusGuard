import AppKit
import SwiftUI

// What never stops moving on the screens that take over. macOS moves these
// layers by itself, so a break costs the app next to nothing while it lasts.

/// The sun: it breathes, 4 seconds in and 6 out, and goes where it's told.
struct MomentSun: NSViewRepresentable {
    /// From the top left.
    let center: CGPoint
    let radius: CGFloat
    let sky: RidgeSky
    var breathes = false
    /// Inside it while it breathes. Nil: nothing.
    var words: Words?
    var isStill = false

    struct Words: Equatable {
        let breatheIn: String
        let breatheOut: String
    }

    func makeNSView(context: Context) -> MomentSunView { MomentSunView() }
    func updateNSView(_ view: MomentSunView, context: Context) { view.show(self) }
}

final class MomentSunView: NSView {
    private let path = CALayer(), breath = CALayer(), glow = CAGradientLayer(), halo = CALayer(), disc = CALayer()
    private let breatheIn = CATextLayer(), breatheOut = CATextLayer()
    private var sun: MomentSun?
    /// What the layers show. Nil until there's room to show it in.
    private var shown: MomentSun?
    /// Where it was last sent.
    private var sent: CGPoint?

    /// One breath, and the share of it that goes in.
    static let cycle: TimeInterval = 10
    static let inhale = 0.4

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = CALayer()
        wantsLayer = true
        layer?.addSublayer(path)
        path.addSublayer(breath)
        glow.type = .radial
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        for each in [glow, halo, disc] { breath.addSublayer(each) }
        for text in [breatheIn, breatheOut] {
            text.alignmentMode = .center
            text.foregroundColor = NSColor(RidgeSky.day.ink).cgColor
            path.addSublayer(text)
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        // Its place counts from the top, a layer's from the bottom.
        guard let sun, bounds.height > 0 else { return }
        if shown == nil { show(sun) } else { place(sun, gently: false) }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        for text in [breatheIn, breatheOut] { text.contentsScale = window?.backingScaleFactor ?? 2 }
    }

    func show(_ next: MomentSun) {
        sun = next
        guard bounds.height > 0 else { return }
        let before = shown
        shown = next
        if before.map({ $0.radius != next.radius || $0.sky != next.sky }) ?? true { shape(next) }
        if before?.words != next.words { write(next) }
        if before.map({ $0.breathes != next.breathes || $0.isStill != next.isStill }) ?? true { breathe(next.breathes && !next.isStill) }
        place(next, gently: before != nil && !next.isStill)
    }

    private func still(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    private func shape(_ sun: MomentSun) {
        still {
            func round(_ layer: CALayer, _ radius: CGFloat, _ alpha: CGFloat) {
                layer.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
                layer.cornerRadius = radius
                layer.backgroundColor = sun.sky.disc.withAlphaComponent(alpha).cgColor
            }
            round(disc, sun.radius, 1)
            round(halo, sun.radius * 1.27, 0.22)
            let far = sun.radius * 2.4
            glow.bounds = CGRect(x: 0, y: 0, width: far * 2, height: far * 2)
            glow.colors = [1, 0.8, 0].map { sun.sky.glow.withAlphaComponent(sun.sky.glow.alphaComponent * $0).cgColor }
            glow.locations = [0, 0.42, 1]
        }
    }

    private func write(_ sun: MomentSun) {
        still {
            let size = sun.radius * 0.23, font = NSFont.systemFont(ofSize: size, weight: .semibold)
            for (layer, words) in [(breatheIn, sun.words?.breatheIn), (breatheOut, sun.words?.breatheOut)] {
                // One in another language can be longer: it has to stay on the sun.
                let wide = ((words ?? "") as NSString).size(withAttributes: [.font: font]).width, fits = min(1, sun.radius * 1.55 / max(1, wide))
                layer.string = words ?? ""
                layer.font = font
                layer.fontSize = size * fits
                layer.contentsScale = window?.backingScaleFactor ?? 2
                layer.bounds = CGRect(x: 0, y: 0, width: sun.radius * 2, height: size * fits * 1.3)
                layer.isHidden = words == nil
            }
        }
        breathe(sun.breathes && !sun.isStill)
    }

    private func place(_ sun: MomentSun, gently: Bool) {
        let to = CGPoint(x: sun.center.x, y: bounds.height - sun.center.y)
        guard to != sent else { return }
        let far = sent.map { hypot($0.x - to.x, $0.y - to.y) } ?? 0
        sent = to
        guard gently else { return still { path.position = to } }
        CATransaction.begin()
        // A second at a time, so it never stands still; a longer way takes a moment more.
        CATransaction.setAnimationDuration(far > 20 ? 1.4 : 1)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: far > 20 ? .easeInEaseOut : .linear))
        path.position = to
        CATransaction.commit()
    }

    private func breathe(_ on: Bool) {
        for layer in [breath, breatheIn, breatheOut] { layer.removeAllAnimations() }
        still { breatheOut.opacity = 0 }
        guard on else { return }
        // By the clock, so words and light stay together.
        let phase = Date.now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.cycle)
        func run(_ layer: CALayer, _ key: String, _ values: [Double], _ times: [Double], _ curve: CAMediaTimingFunctionName) {
            let animation = CAKeyframeAnimation(keyPath: key)
            animation.values = values
            animation.keyTimes = times.map { NSNumber(value: $0) }
            animation.timingFunctions = Array(repeating: CAMediaTimingFunction(name: curve), count: values.count - 1)
            animation.duration = Self.cycle
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
            animation.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
            animation.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - phase
            layer.add(animation, forKey: "breath")
        }
        run(breath, "transform.scale", [0.84, 1.1, 0.84], [0, Self.inhale, 1], .easeInEaseOut)
        run(breatheIn, "opacity", [0, 1, 1, 0, 0], [0, 0.04, 0.36, 0.4, 1], .linear)
        run(breatheOut, "opacity", [0, 0, 1, 1, 0], [0, 0.4, 0.44, 0.95, 1], .linear)
    }
}

/// A few lines of light on the water, moving a little.
struct MomentRipples: NSViewRepresentable {
    var isStill = false

    func makeNSView(context: Context) -> MomentRipplesView { MomentRipplesView() }
    func updateNSView(_ view: MomentRipplesView, context: Context) { view.isStill = isStill }
}

final class MomentRipplesView: NSView {
    private let lines = CAShapeLayer()
    var isStill = false { didSet { if isStill != oldValue { move() } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = CALayer()
        wantsLayer = true
        lines.strokeColor = NSColor.white.withAlphaComponent(0.26).cgColor
        lines.lineWidth = 2
        lines.lineCap = .round
        layer?.addSublayer(lines)
        move()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        // At the right, where there are no buttons: from, to and how deep, as shares.
        let spans: [(CGFloat, CGFloat, CGFloat)] = [(0.752, 0.845, 0.26), (0.828, 0.961, 0.45), (0.79, 0.822, 0.6), (0.875, 0.93, 0.81)]
        let path = CGMutablePath()
        for (from, to, deep) in spans {
            path.move(to: CGPoint(x: from * bounds.width, y: (1 - deep) * bounds.height))
            path.addLine(to: CGPoint(x: to * bounds.width, y: (1 - deep) * bounds.height))
        }
        lines.path = path
    }

    private func move() {
        lines.removeAllAnimations()
        guard !isStill else { return }
        let animation = CABasicAnimation(keyPath: "transform.translation.x")
        animation.fromValue = -14
        animation.toValue = 14
        animation.duration = 7
        animation.autoreverses = true
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 20)
        lines.add(animation, forKey: "ripple")
    }
}
