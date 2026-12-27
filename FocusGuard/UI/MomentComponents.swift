import AppKit
import SwiftUI

// Pieces shared by the full-screen moments: their window, their words, and
// what the daily limit's screen is made of. They follow the system's light or
// dark appearance.

/// Colours the moments use on top of their blurred backdrop.
enum MomentPalette {
    /// Laid over the blur, so the words read the same whatever was on screen.
    static let veil = dynamic(
        light: Theme.hex(0xF3F6F9).opacity(0.76),
        dark:  Theme.hex(0x0A1322).opacity(0.64)
    )
    static let tertiaryText = dynamic(
        light: Theme.hex(0x63717F),
        dark:  Color.white.opacity(0.55)
    )
    /// The dark label next to the dot in the place pill.
    static let pillLabel = dynamic(
        light: Theme.hex(0x33434F),
        dark:  Color.white.opacity(0.85)
    )
    static let pillFill = dynamic(
        light: Theme.hex(0xE8573A).opacity(0.12),
        dark:  Theme.hex(0xE8573A).opacity(0.22)
    )
    static let pillStroke = dynamic(
        light: Theme.hex(0xC23E22).opacity(0.4),
        dark:  Theme.hex(0xFF8A6B).opacity(0.5)
    )
    static let ringTrack = dynamic(light: .black.opacity(0.07), dark: .white.opacity(0.10))
    /// Secondary capsules and the inline confirm.
    static let quietFill = dynamic(light: .black.opacity(0.06), dark: .white.opacity(0.10))
    static let quietStroke = dynamic(light: .black.opacity(0.10), dark: .white.opacity(0.18))

    static func dynamic(light: Color, dark: Color) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(dark) : NSColor(light)
        })
    }
}

/// A borderless full-screen window that still takes keys, so esc and return
/// reach the buttons.
final class MomentWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    /// A quiet test copy covers nobody's screen: one window of a made-up size
    /// (`-FocusGuardUITestScreen 1024x674`), behind the desktop picture.
    static var quietFrame: NSRect? {
        guard UITestMode.isQuiet else { return nil }
        let asked = (UserDefaults.standard.string(forKey: "FocusGuardUITestScreen") ?? "").split(separator: "x").compactMap { Double($0) }
        return NSRect(origin: .zero, size: asked.count == 2 ? NSSize(width: asked[0], height: asked[1]) : NSSize(width: 1280, height: 800))
    }

    private var following: NSObjectProtocol?

    /// - Parameter area: the part of a display it covers. It follows when displays come, go or change their size.
    init(covering frame: NSRect, area: @escaping (NSScreen) -> NSRect = \.frame, level: NSWindow.Level, behavior: NSWindow.CollectionBehavior) {
        super.init(contentRect: frame, styleMask: [.borderless, .fullSizeContentView], backing: .buffered, defer: false)
        self.level = level
        collectionBehavior = behavior
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        // AppKit would let go of it while the button that closes it is still at work.
        isReleasedWhenClosed = false
        // ⌘H would take it away while the app still thinks that it's up.
        canHide = false
        guard Self.quietFrame == nil else { return }
        following = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let screen = self.screen ?? NSScreen.main else { return }
                self.setFrame(area(screen), display: true)
            }
        }
    }

    /// Puts it in front, with the keys if `takesKeys`. Never in a quiet test copy.
    func comeUp(takesKeys: Bool = true) {
        guard !UITestMode.isQuiet else {
            level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)
            collectionBehavior = []
            ignoresMouseEvents = true
            return orderFrontRegardless()
        }
        guard takesKeys else { return orderFrontRegardless() }
        makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Fades away over `seconds`, `delay` from now. Clicks go to what's under it from the start.
    func leave(after delay: TimeInterval = 0, over seconds: TimeInterval = 0.25) {
        ignoresMouseEvents = true
        // The button that asked for it finishes first.
        DispatchQueue.main.asyncAfter(deadline: .now() + (Motion.isReduced ? 0 : delay)) { [self] in
            guard seconds > 0, !Motion.isReduced else { return gone() }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = seconds
                animator().alphaValue = 0
            } completionHandler: { [self] in
                MainActor.assumeIsolated { gone() }
            }
        }
    }

    private func gone() {
        if let following { NotificationCenter.default.removeObserver(following) }
        following = nil
        orderOut(nil)
        close()
    }
}

/// What fills a `MomentWindow`. Its buttons work on the first click, whichever app is in front.
final class MomentHost<Content: View>: NSHostingView<Content> {
    required init(rootView: Content) {
        super.init(rootView: rootView)
        // The window decides the size, not what's in it.
        sizingOptions = []
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Words and numbers the moments share.
enum MomentText {
    /// "18:24", or "1:05:09" past an hour.
    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds).rounded(.up))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// "19:40" in the user's own time format.
    static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    /// Seconds left before a button with this wait opens, counted from when
    /// the screen came up. Every screen of a multi-display Mac counts from
    /// the same moment, so they open together.
    static func secondsLeft(wait: Int, shownAt: Date, now: Date) -> Int {
        max(0, wait - Int(max(0, now.timeIntervalSince(shownAt))))
    }

    /// The preset an override policy belongs to.
    static func preset(for policy: OverridePolicy) -> DriftResponse {
        DriftResponse.allCases.first { $0.overridePolicy == policy } ?? .standard
    }
}

// MARK: - Buttons

/// The moments' 44 pt capsules: one primary (indigo, white text), quiet
/// grey ones, ghosts with no fill for buttons that are still waiting, and
/// links for a way out that asks first.
struct MomentButtonStyle: ButtonStyle {
    enum Kind { case primary, quiet, ghost, link, destructive }
    var kind: Kind
    var height: CGFloat = 44

    func makeBody(configuration: Configuration) -> some View {
        MomentButtonBody(configuration: configuration, kind: kind, height: height)
    }
}

private struct MomentButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: MomentButtonStyle.Kind
    let height: CGFloat
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(.system(size: height >= 40 ? 15 : 13, weight: kind == .primary || kind == .destructive ? .semibold : .regular))
            .foregroundStyle(ink)
            .lineLimit(1)
            .padding(.horizontal, kind == .ghost || kind == .link ? 18 : 22)
            .frame(height: height)
            .background {
                switch kind {
                case .primary:
                    Capsule().fill(Theme.focusFill)
                        .shadow(color: Theme.focusFill.opacity(0.3), radius: 11, y: 8)
                case .quiet:
                    Capsule().fill(MomentPalette.quietFill)
                        .overlay(Capsule().strokeBorder(MomentPalette.quietStroke, lineWidth: 0.5))
                case .destructive:
                    Capsule().fill(Theme.destructiveTint)
                case .ghost, .link:
                    Color.clear
                }
            }
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
    }

    private var ink: Color {
        switch kind {
        case .primary:     return .white
        case .destructive: return Theme.destructive
        case .quiet:       return isEnabled ? Theme.primaryText : Theme.secondaryText
        case .ghost:       return isEnabled ? Theme.primaryText : MomentPalette.tertiaryText
        case .link:        return Theme.link
        }
    }
}

/// A button that opens after `wait` seconds, with a small ring counting the
/// seconds down. Until then it's dimmed and does nothing.
struct MomentWaitingButton: View {
    let title: String
    let secondsLeft: Int
    let wait: Int
    /// How it looks while it waits, and once it's open.
    var waiting: MomentButtonStyle.Kind = .ghost
    var open: MomentButtonStyle.Kind = .quiet
    let action: () -> Void

    var body: some View {
        Button {
            if secondsLeft == 0 { action() }
        } label: {
            HStack(spacing: 8) {
                if secondsLeft > 0 { MomentCountdownRing(left: secondsLeft, total: wait) }
                Text(title)
            }
        }
        .buttonStyle(MomentButtonStyle(kind: secondsLeft > 0 ? waiting : open))
        .disabled(secondsLeft > 0)
        .accessibilityLabel(secondsLeft == 0 ? title : String(localized: "\(title), available in \(secondsLeft) seconds", comment: "Plural on secondsLeft: 1 second / 2 seconds"))
    }
}

/// The ring on a button that isn't open yet, with the seconds left.
struct MomentCountdownRing: View {
    let left: Int
    let total: Int

    var body: some View {
        ZStack {
            Circle().stroke(MomentPalette.ringTrack, lineWidth: 2)
            Circle().trim(from: 0, to: CGFloat(left) / CGFloat(max(1, total)))
                .stroke(MomentPalette.tertiaryText, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(left)")
                .font(.system(size: 9, weight: .semibold).monospacedDigit())
                .foregroundStyle(Theme.secondaryText)
        }
        .frame(width: 20, height: 20)
        .accessibilityHidden(true)
    }
}

// MARK: - Place pill

/// What you drifted to, or what ran out: its icon, its name, and an orange
/// dot with a dark label ("Drifted 1:42"). Orange never carries the text.
struct MomentPlacePill: View {
    let request: BlockRequest
    let status: String

    private var place: String { request.host ?? request.appName }

    var body: some View {
        HStack(spacing: 10) {
            AppGlyph(kind: request.host == nil ? AppGlyph.kind(forBundleId: request.bundleId, name: request.appName) : .generic,
                     bundleId: request.host == nil ? request.bundleId : nil, host: request.host, size: 24)
            Text(place)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.primaryText)
            HStack(spacing: 6) {
                Circle().fill(Theme.distraction).frame(width: 8, height: 8)
                Text(status)
                    .font(.system(size: 14).monospacedDigit())
                    .foregroundStyle(MomentPalette.pillLabel)
            }
        }
        .lineLimit(1)
        .padding(.leading, 5)
        .padding(.trailing, 14)
        .padding(.vertical, 5)
        .background(Capsule().fill(MomentPalette.pillFill))
        .overlay(Capsule().strokeBorder(MomentPalette.pillStroke, lineWidth: 0.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(place), \(status)")
    }
}

// MARK: - Footer

/// The quiet line at the bottom of a moment: an icon, the preset and what
/// it means here, and sometimes a link.
struct MomentFooter: View {
    let systemImage: String
    var iconColor: Color = Theme.focus
    let text: String
    var link: (title: String, action: () -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 12))
                .foregroundStyle(iconColor)
                .accessibilityHidden(true)
            Text(text)
            if let link {
                Button(link.title, action: link.action)
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.link)
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(Theme.secondaryText)
        .lineLimit(1)
    }
}
