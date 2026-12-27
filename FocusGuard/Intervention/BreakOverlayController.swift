import AppKit
import SwiftUI

/// The break's full screen, which comes up when a break starts. Unlike
/// `BlockOverlayController` (the distraction block) it can be hidden: the
/// break runs on in the menu bar, which stays visible above it. A break that
/// runs out while it's up ends on it, with an offer for the next session.
@MainActor
final class BreakOverlayController {
    private(set) var isPresenting = false
    let stage = BreakStage()

    /// The break is over and the screen says so.
    var isOffering: Bool { isPresenting && stage.phase == .over }

    /// What the buttons do; set by AppState.
    var onSkip: () -> Void = {}
    var onExtend: (Int) -> Void = { _ in }
    /// Another break, once this one is over.
    var onAnotherBreak: (Int) -> Void = { _ in }
    var onStartFocus: (Int) -> Void = { _ in }
    /// The offer is gone, whichever way.
    var onOfferEnded: () -> Void = {}
    /// The day as it is now; set by AppState.
    var readDay: () async -> BreakDay? = { nil }
    var blocking: () -> BreakCopy.Blocking = { .none }
    var nextMinutes: () -> Int = { 45 }

    /// The offer goes by itself after this long, like the card that says the same.
    static let offerLasts: Duration = .seconds(15 * 60)

    /// Puts the screen up and returns how to take it down. Tests put nothing up.
    private let show: (BreakOverlayView) -> (() -> Void)?
    private var takeDown: (() -> Void)?
    private var reading: Task<Void, Never>?
    private var waiting: Task<Void, Never>?

    init(show: @escaping (BreakOverlayView) -> (() -> Void)? = BreakOverlayController.cover) { self.show = show }

    func present(breakManager: BreakManager) {
        waiting?.cancel()
        if stage.phase != .resting { stage.phase = .resting }
        stage.blocking = blocking()
        // Already up: five more minutes, after the end.
        guard !isPresenting else { return }
        stage.day = nil
        takeDown = show(BreakOverlayView(
            breakManager: breakManager, stage: stage,
            onSkip: { [weak self] in
                self?.onSkip()
                self?.dismiss()
            },
            onMore: { [weak self] in
                guard let self else { return }
                if isOffering { onAnotherBreak(5) } else { onExtend(5) }
            },
            onClose: { [weak self] in self?.dismiss() },
            onStart: { [weak self] in
                guard let self else { return }
                // First, so that a card that waited knows a session runs.
                onStartFocus(stage.next)
                dismiss()
            }
        ))
        isPresenting = takeDown != nil
        if isPresenting { read() }
    }

    /// The break ran out. True when the screen is up and says so itself: then
    /// there's no card.
    func breakRanOut() -> Bool {
        guard isPresenting else { return false }
        stage.next = nextMinutes()
        stage.phase = .over
        read()
        waiting?.cancel()
        waiting = Task { [weak self] in
            try? await Task.sleep(for: Self.offerLasts, tolerance: .seconds(5))
            if !Task.isCancelled { self?.endOffer() }
        }
        return true
    }

    /// A session began some other way, or nobody answered.
    func endOffer() {
        if isOffering { dismiss() }
    }

    /// Takes the screen away. A break that's still running runs on.
    func dismiss() {
        guard isPresenting else { return }
        let wasOffering = isOffering
        waiting?.cancel()
        reading?.cancel()
        isPresenting = false
        takeDown?()
        takeDown = nil
        if wasOffering { onOfferEnded() }
    }

    private func read() {
        reading?.cancel()
        reading = Task { [weak self] in
            let day = await self?.readDay()
            guard !Task.isCancelled, let day else { return }
            self?.stage.day = day
        }
    }

    /// The main screen, all but the menu bar: the break's timer stays in sight.
    static func cover(_ view: BreakOverlayView) -> (() -> Void)? {
        let area = { (screen: NSScreen) in
            NSRect(x: screen.frame.minX, y: screen.frame.minY, width: screen.frame.width, height: screen.visibleFrame.maxY - screen.frame.minY)
        }
        guard let frame = MomentWindow.quietFrame ?? NSScreen.main.map(area) else { return nil }
        let window = MomentWindow(covering: frame, area: area, level: .floating, behavior: [.canJoinAllSpaces, .fullScreenAuxiliary])
        let host = MomentHost(rootView: view)
        window.contentView = host
        window.setFrame(frame, display: true)
        window.comeUp()
        return { window.leave() }
    }
}
