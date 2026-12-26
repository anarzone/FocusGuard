import AppKit
import SwiftUI

/// Owns the NSStatusItem and a borderless NSWindow that hosts the SwiftUI
/// rich menu. We use a plain NSWindow rather than NSPopover so we don't get
/// the popover tail pointing at the status item, and rather than NSPanel so we
/// avoid the activation-policy quirks NSPanel hits in accessory apps.
///
/// The status item is a template glyph whose shape carries the state (see
/// `StatusGlyphState`), plus — during a session or break — the minutes left
/// as a calm "24m" label (see `StatusLabel`), never a ticking mm:ss. It
/// redraws when state changes and at the next change time alone brings
/// (`StatusItemSchedule`), so outside a session it doesn't wake at all.
///
/// Dismissal: NSEvent global + local monitors close the window on any click
/// outside our content. Same pattern Ice / Bartender / Stats use.
@MainActor
final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem
    private let popoverWindow: PopoverWindow
    private let glyphProvider: () -> StatusGlyphState
    private let labelProvider: () -> StatusLabel?
    private let minuteProvider: () -> Int?
    /// Seconds until the item changes by itself (see `StatusItemSchedule`).
    private let changeDelayProvider: () -> TimeInterval?
    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?
    /// One-shot, for the next change that comes with time alone.
    private var tickTimer: Timer?
    private var defaultsObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var animationTimer: Timer?
    private var renderedGlyph: StatusGlyphState?
    /// When the menu last closed — so the mouse-up of a click that closed it
    /// doesn't immediately reopen it.
    private var lastClosedAt: Date?
    /// Running minute of the session at the last render, for the minute pulse.
    private var renderedMinute: Int?
    private var renderedLabel: StatusLabel??   // double optional: nil = not rendered yet

    init<Content: View>(
        glyphProvider: @escaping () -> StatusGlyphState,
        labelProvider: @escaping () -> StatusLabel? = { nil },
        minuteProvider: @escaping () -> Int? = { nil },
        changeDelayProvider: @escaping () -> TimeInterval? = { nil },
        @ViewBuilder content: () -> Content
    ) {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.popoverWindow = PopoverWindow(content: content())
        self.glyphProvider = glyphProvider
        self.labelProvider = labelProvider
        self.minuteProvider = minuteProvider
        self.changeDelayProvider = changeDelayProvider
        super.init()
        configureStatusItem()
        observeChanges()
        // "Show time in the menu bar" lives in UserDefaults, which isn't observed.
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshGlyph() }
        }
        // A minute may have turned while the Mac slept.
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshGlyph() }
        }
    }

    deinit {
        if let m = globalClickMonitor { NSEvent.removeMonitor(m) }
        if let m = localClickMonitor  { NSEvent.removeMonitor(m) }
        if let o = defaultsObserver { NotificationCenter.default.removeObserver(o) }
        if let o = wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(o) }
        tickTimer?.invalidate()
        animationTimer?.invalidate()
    }

    /// Wakes for the next change that comes with time alone: the label's
    /// next minute, the shield's next fill step, a drift outlasting its
    /// silence window, a pass's next second. Nothing runs outside a session,
    /// a break or a recap; never a 1 Hz poll.
    private func scheduleNextRefresh() {
        tickTimer?.invalidate()
        tickTimer = nil
        guard let delay = changeDelayProvider() else { return }
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshGlyph() }
        }
        // Late by a tenth at most: a minute's label may flip half a second late.
        timer.tolerance = min(0.5, delay / 10)
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    /// Re-render the moment session, break or drift state changes; changes
    /// that come with time alone are scheduled (`scheduleNextRefresh`).
    private func observeChanges() {
        withObservationTracking {
            _ = glyphProvider()
            _ = labelProvider()
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.refreshGlyph()
                self?.observeChanges()
            }
        }
    }

    private func refreshGlyph() {
        render()
        scheduleNextRefresh()
    }

    private func render() {
        let state = glyphProvider()
        let label = labelProvider()
        let mark = minuteProvider()
        let pulse = GlyphAnimation.shouldPulse(previousMinute: renderedMinute, minute: mark, state: state)
        renderedMinute = mark
        guard state != renderedGlyph || renderedLabel != .some(label) || pulse,
              let button = statusItem.button else { return }
        if state != renderedGlyph || pulse {
            let frames: [GlyphStyle]
            if Motion.isReduced {
                frames = []
            } else if pulse {
                frames = GlyphAnimation.pulse(from: renderedGlyph, to: state)
            } else {
                frames = GlyphAnimation.frames(from: renderedGlyph, to: state)
            }
            play(frames, for: state)
        }
        renderedGlyph = state
        renderedLabel = .some(label)

        if let label {
            button.imagePosition = .imageLeading
            button.attributedTitle = Self.title(for: label)
            button.setAccessibilityLabel("\(state.accessibilityLabel), \(label.accessibilityText)")
        } else {
            button.imagePosition = .imageOnly
            button.attributedTitle = NSAttributedString(string: "")
            button.setAccessibilityLabel(state.accessibilityLabel)
        }
    }

    /// The label after the glyph, in the bar's own text colour. A pass gets
    /// an orange dot in front ("● x.com 1:52"): orange never carries text.
    static func title(for label: StatusLabel) -> NSAttributedString {
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        let text = NSMutableAttributedString(string: " ")
        if label.showsDot {
            let dot = NSTextAttachment()
            dot.image = passDot
            dot.bounds = CGRect(x: 0, y: (font.capHeight - 6) / 2, width: 6, height: 6)
            text.append(NSAttributedString(attachment: dot))
            text.append(NSAttributedString(string: " "))
        }
        text.append(NSAttributedString(string: label.text))
        text.addAttributes([
            .font: font,
            .foregroundColor: label.dimmed ? NSColor.secondaryLabelColor : NSColor.labelColor,
        ], range: NSRange(location: 0, length: text.length))
        return text
    }

    /// 6 pt orange dot, a little brighter on a dark menu bar.
    private static let passDot = NSImage(size: NSSize(width: 6, height: 6), flipped: false) { rect in
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? NSColor(srgbRed: 1, green: 146 / 255, blue: 48 / 255, alpha: 1)    // #FF9230
                : NSColor(srgbRed: 1, green: 141 / 255, blue: 40 / 255, alpha: 1)    // #FF8D28
        }.setFill()
        NSBezierPath(ovalIn: rect).fill()
        return true
    }

    /// Plays a one-off glyph animation, ending on the still glyph. A new
    /// state change mid-animation cancels it and starts from there.
    private func play(_ frames: [GlyphStyle], for state: StatusGlyphState) {
        animationTimer?.invalidate()
        animationTimer = nil
        guard let button = statusItem.button else { return }
        guard !frames.isEmpty else {
            button.image = StatusGlyph.templateImage(for: state)
            return
        }
        var index = 0
        let timer = Timer(timeInterval: 1 / GlyphAnimation.framesPerSecond, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self, let button = self.statusItem.button else { timer.invalidate(); return }
                if index < frames.count {
                    button.image = StatusGlyph.templateImage(for: state, style: frames[index])
                    index += 1
                } else {
                    button.image = StatusGlyph.templateImage(for: state)
                    timer.invalidate()
                    if self.animationTimer === timer { self.animationTimer = nil }
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        animationTimer = timer
    }

    // MARK: - Status item

    private func configureStatusItem() {
        guard let button = statusItem.button else { return }
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(toggle(_:))
        refreshGlyph()
    }

    @objc private func toggle(_ sender: Any?) {
        if popoverWindow.isVisible {
            close()
        } else if let closed = lastClosedAt, Date().timeIntervalSince(closed) < 0.3 {
            // This click already closed the menu on mouse-down (a click
            // monitor got there first); don't reopen it on mouse-up.
            return
        } else {
            show()
        }
    }

    /// Where the status item is on screen; nil until it has a window.
    var statusItemFrame: NSRect? {
        guard let button = statusItem.button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    /// Whether a click landed on the status item. Checked by screen position
    /// because `event.window` isn't reliably the status bar's window — e.g.
    /// when FocusGuard isn't the active app — and treating the icon as
    /// "outside" made a second click close the menu and instantly reopen it.
    private func isOnStatusItem(_ event: NSEvent) -> Bool {
        if let window = event.window, window === statusItem.button?.window { return true }
        guard let button = statusItem.button, let window = button.window else { return false }
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        return frame.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation)
    }

    // MARK: - Show / close

    private func show() {
        guard let button = statusItem.button,
              let buttonWindow = button.window else { return }

        // First, so the menu lays out on fresh numbers; its clock and
        // reloads run only while it's open.
        OnScreen.shared.menuScreen = (buttonWindow.screen ?? NSScreen.main)?.visibleFrame
        OnScreen.shared.setMenu(true)
        popoverWindow.recomputeContentSize()

        // Menus hang from the item's leading edge, just under the menu bar.
        let buttonFrameInWindow = button.convert(button.bounds, to: nil)
        let buttonScreenFrame = buttonWindow.convertToScreen(buttonFrameInWindow)
        let panelSize = popoverWindow.frame.size
        var origin = NSPoint(
            x: buttonScreenFrame.minX - 6,
            y: buttonScreenFrame.minY - panelSize.height - 5
        )
        // Keep on-screen with an 8pt margin.
        let screenFrame = (buttonWindow.screen ?? NSScreen.main)?.visibleFrame
        popoverWindow.anchor = (preferredX: origin.x, screen: screenFrame)
        // A pane left open on the left last time keeps the column in place.
        origin.x -= popoverWindow.leadingExtension
        if let f = screenFrame {
            origin.x = PopoverWindow.clampedX(origin.x, width: panelSize.width, in: f)
            origin.y = max(f.minY + 8, origin.y)
        }
        popoverWindow.setFrameOrigin(origin)

        // Show without activating our app — the user's previous app keeps focus.
        popoverWindow.orderFrontRegardless()
        statusItem.button?.highlight(true)

        installMonitors()
    }

    func close() {
        if popoverWindow.isVisible { lastClosedAt = Date() }
        popoverWindow.orderOut(nil)
        statusItem.button?.highlight(false)
        teardownMonitors()
        OnScreen.shared.setMenu(false)
    }

    // MARK: - Click monitoring

    private func installMonitors() {
        if globalClickMonitor == nil {
            globalClickMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
            ) { [weak self] event in
                Task { @MainActor in
                    guard let self, !self.isOnStatusItem(event) else { return }
                    self.close()
                }
            }
        }
        if localClickMonitor == nil {
            localClickMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
            ) { [weak self] event in
                guard let self else { return event }
                // Don't close on clicks inside our popover, its sheets, or on the status item.
                if event.window === self.popoverWindow || event.window?.sheetParent === self.popoverWindow {
                    return event
                }
                if self.isOnStatusItem(event) { return event }
                Task { @MainActor in self.close() }
                return event
            }
        }
    }

    private func teardownMonitors() {
        if let m = globalClickMonitor { NSEvent.removeMonitor(m); globalClickMonitor = nil }
        if let m = localClickMonitor  { NSEvent.removeMonitor(m); localClickMonitor  = nil }
    }
}

// MARK: - Left panes

/// How much the menu reaches left of its main column (a pane open on the
/// left, plus the gap). The window grows leftward by this much, so the
/// column stays under the status item.
struct MenuLeadingExtensionKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

// MARK: - PopoverWindow

/// Borderless floating window hosting the SwiftUI menu on Liquid Glass
/// (regular variant, as menus and popovers use) with an 18pt radius, falling
/// back to the menu material before macOS 26. Follows the SwiftUI tree's size
/// while open, keeping its top edge pinned under the menu bar.
private final class PopoverWindow: NSWindow {
    static let cornerRadius: CGFloat = 18
    /// Where the panel wants its left edge (under the status item) and the
    /// screen it must stay on. Side panes widen it; near the right edge of
    /// the screen it grows leftward instead of running off.
    var anchor: (preferredX: CGFloat, screen: NSRect?)?

    static func clampedX(_ x: CGFloat, width: CGFloat, in screen: NSRect, margin: CGFloat = 8) -> CGFloat {
        max(screen.minX + margin, min(screen.maxX - width - margin, x))
    }
    private let hosting: NSHostingController<AnyView>

    init<Content: View>(content: Content) {
        self.hosting = NSHostingController(rootView: AnyView(EmptyView()))
        self.hosting.sizingOptions = [.preferredContentSize]

        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 600),
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        hosting.rootView = AnyView(
            content
                .fixedSize(horizontal: false, vertical: true)
                // Size and left extension arrive together, so opening a pane on
                // the left resizes and shifts the window in one step.
                .backgroundPreferenceValue(MenuLeadingExtensionKey.self) { leading in
                    Color.clear.onGeometryChange(for: Placement.self) { proxy in
                        Placement(size: proxy.size, leadingExtension: leading)
                    } action: { [weak self] placement in
                        self?.fit(placement)
                    }
                }
                // Pinned to the top-left: if the window and the content are
                // ever a frame apart in size, the content must not be centered
                // in the window, which reads as the menu dropping and coming back.
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        )

        self.level = .popUpMenu
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.titlebarAppearsTransparent = true
        self.isMovable = false
        self.isReleasedWhenClosed = false
        self.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        self.animationBehavior = .utilityWindow

        hosting.view.translatesAutoresizingMaskIntoConstraints = false

        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = Self.cornerRadius
            glass.contentView = hosting.view
            self.contentView = glass
        } else {
            let effect = NSVisualEffectView()
            effect.material = .menu
            effect.blendingMode = .behindWindow
            effect.state = .active
            effect.wantsLayer = true
            effect.layer?.cornerRadius = Self.cornerRadius
            effect.layer?.cornerCurve = .continuous
            effect.layer?.masksToBounds = true
            effect.addSubview(hosting.view)
            NSLayoutConstraint.activate([
                hosting.view.topAnchor.constraint(equalTo: effect.topAnchor),
                hosting.view.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
                hosting.view.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
                hosting.view.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            ])
            self.contentView = effect
        }
    }

    /// Borderless windows return false by default — opt in so SwiftUI text
    /// fields inside sheets we present can take focus.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Re-fit the window to the SwiftUI tree's current intrinsic size.
    func recomputeContentSize() {
        hosting.view.layoutSubtreeIfNeeded()
        let fitting = hosting.view.fittingSize
        if fitting.width > 0 && fitting.height > 0 {
            self.setContentSize(fitting)
        }
    }

    struct Placement: Equatable {
        var size: CGSize
        var leadingExtension: CGFloat
    }

    /// How far left of the anchor the window starts: a pane open on the
    /// menu's left. See `MenuLeadingExtensionKey`.
    private(set) var leadingExtension: CGFloat = 0

    /// Phase changes (start, drift, end) change the menu's height while it's
    /// open, and side panes change its width; the top edge stays pinned, and
    /// a pane on the left grows the window leftward.
    private func fit(_ placement: Placement) {
        leadingExtension = placement.leadingExtension
        let size = placement.size
        guard size.width > 0, size.height > 0 else { return }
        let top = frame.maxY
        var x = frame.minX
        if let anchor, let screen = anchor.screen {
            x = Self.clampedX(anchor.preferredX - leadingExtension, width: size.width, in: screen)
        }
        let target = NSRect(x: x, y: top - size.height, width: size.width, height: size.height)
        guard target != frame else { return }
        setFrame(target, display: isVisible, animate: false)
    }
}
