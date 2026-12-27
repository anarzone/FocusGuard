import AppKit
import SwiftUI

/// Owns one borderless window per `NSScreen`. When `present(...)` is
/// called, all windows are brought up at `.screenSaver` level (above
/// the normal app layer but below the Dock alert level), filling each
/// screen edge-to-edge and joining all Spaces.
///
/// A drift block has these ways out, each distinct: back to work (no pass),
/// "it's for work" (an exception for this site for the rest of the session),
/// a 2-minute pass if the preset allows one (`onOverride`), and on Strict,
/// ending the session early. Each waits as long as the preset says. A
/// daily-limit block has back to work, starting a session, and while the
/// preset allows it, a few more minutes (`onExtraTime`).

/// Why the block screen is up, and what it offers.
enum BlockReason: Equatable {
    /// A drift in a session outlasted the preset's threshold.
    case drift(OverridePolicy)
    /// A daily limit ran out.
    case dailyLimit(LimitBlock)
}

/// A daily limit that ran out, as the block screen shows it.
struct LimitBlock: Equatable {
    let limitID: UUID
    /// "youtube.com", or the app's name.
    let name: String
    /// Today's allowance in minutes, extra time included.
    let minutesToday: Int
    /// How extra time works on this preset.
    let extraTime: OverridePolicy.ExtraTime
    /// Extra-time grants left today.
    let extraLeft: Int
}

/// What the block screen shows.
struct BlockRequest: Equatable {
    let appName: String
    let bundleId: String
    /// Without "www.".
    let host: String?
    let reason: BlockReason

    init(appName: String, bundleId: String, host: String?, reason: BlockReason) {
        self.appName = appName
        self.bundleId = bundleId
        self.host = host
        self.reason = reason
    }

    init(snapshot: ActivitySnapshot, reason: BlockReason) {
        self.init(appName: snapshot.appName, bundleId: snapshot.bundleIdentifier,
                  host: Self.displayHost(snapshot.url), reason: reason)
    }

    /// "x.com" for "https://www.x.com/home".
    static func displayHost(_ url: String?) -> String? {
        guard let host = url.flatMap({ URL(string: $0)?.host?.lowercased() }) else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

/// Boundary so the engines can be tested without spawning real NSWindows.
/// The escalation engine and the daily limits share one block screen.
@MainActor
protocol BlockOverlayPresenting: AnyObject {
    var isPresenting: Bool { get }
    /// What's on screen; nil when nothing is.
    var current: BlockRequest? { get }
    /// Called only when the user takes the 2-minute pass.
    var onOverride: (() -> Void)? { get set }
    /// Called when the user takes extra time on a daily limit, with its id.
    var onExtraTime: ((UUID) -> Void)? { get set }
    func present(_ request: BlockRequest)
    func dismiss()
}

@MainActor
class BlockOverlayController: BlockOverlayPresenting {
    private(set) var current: BlockRequest?
    /// Puts the screen up on every display and returns how to take it down. Tests put nothing up.
    private let show: (OverlayMessage) -> ((Exit) -> Void)?
    private var takeDown: ((Exit) -> Void)?
    private weak var stage: BlockStage?

    enum Exit {
        /// Back to work: the session's climb goes on to the top first. What's
        /// under the screen has the keys and clicks by then.
        case back
        case other
    }

    init(show: @escaping (OverlayMessage) -> ((Exit) -> Void)? = BlockOverlayController.cover) { self.show = show }

    var isPresenting: Bool { current != nil }

    var onOverride: (() -> Void)?
    var onExtraTime: ((UUID) -> Void)?
    /// Live session details for the screen; set by AppState.
    /// The date is when they left, once the screen knows it.
    var contextProvider: ((Date?) -> BlockContext?)?
    /// Name of the app "Back to …" returns to, if known; set by AppState.
    var backToAppProvider: (() -> String?)?
    /// Switch back to the last focused app; set by AppState.
    var onBackToWork: (() -> Void)?
    /// "It's for work": exempt this site/app for the session; set by AppState.
    var onAllowForSession: (() -> Void)?
    /// The screen came up; set by AppState (pauses the tab behind it).
    var onPresent: ((BlockRequest) -> Void)?
    /// The screen let the site through: a pass, "It's for work" or extra
    /// time; set by AppState (puts the paused tab back).
    var onLetThrough: (() -> Void)?
    /// Whether the site's tab behind the screen is paused; set by AppState.
    var tabPausedProvider: (() -> Bool)?
    /// Whether "Start 50 minutes of focus" can start one now (no session
    /// or break running); set by AppState.
    var canStartSessionProvider: (() -> Bool)?
    /// Today's numbers for a daily limit; set by AppState.
    var limitStatusProvider: ((UUID) -> LimitStatus?)?
    /// The usual session length, for "Start 50 minutes of focus"; set by AppState.
    var sessionMinutesProvider: (() -> Int)?
    /// The day before this session, for the hills behind it; set by AppState.
    var hillsProvider: (() async -> [Float]?)?
    /// "End early", once confirmed (Strict); set by AppState.
    var onEndSession: (() -> Void)?
    /// "Start 50 minutes of focus" on a daily limit; set by AppState.
    var onStartFocus: ((Int) -> Void)?
    /// "Edit limit" / "Change for tomorrow"; set by AppState.
    var onEditLimits: (() -> Void)?

    func present(_ request: BlockRequest) {
        guard !isPresenting else { return }

        let stage = BlockStage()
        /// A way out: the screen goes first, then `act`. Only one is ever
        /// taken: the screen still has the keys while it fades.
        func way(_ exit: Exit = .other, _ act: @escaping (BlockOverlayController) -> Void) -> () -> Void {
            { [weak self] in
                guard let self, !stage.isLeaving else { return }
                dismiss(exit)
                act(self)
            }
        }
        let message = OverlayMessage(
            request: request,
            stage: stage,
            shownAt: .now,
            motivational: MotivationalMessages.random(),
            context: { [weak self] left in self?.contextProvider?(left) },
            backToAppName: { [weak self] in self?.backToAppProvider?() },
            isTabPaused: { [weak self] in self?.tabPausedProvider?() ?? false },
            canStartSession: { [weak self] in self?.canStartSessionProvider?() ?? false },
            limitStatus: { [weak self] in
                guard case .dailyLimit(let limit) = request.reason else { return nil }
                return self?.limitStatusProvider?(limit.limitID)
            },
            sessionMinutes: { [weak self] in self?.sessionMinutesProvider?() ?? 50 },
            onOverride: way {
                $0.onOverride?()
                $0.onLetThrough?()
            },
            onBackToWork: way(.back) { $0.onBackToWork?() },
            onAllowForSession: way {
                $0.onAllowForSession?()
                $0.onLetThrough?()
            },
            onExtraTime: way {
                guard case .dailyLimit(let limit) = request.reason else { return }
                $0.onExtraTime?(limit.limitID)
                $0.onLetThrough?()
            },
            onEndSession: way { $0.onEndSession?() },
            onStartFocus: { minutes in way { $0.onStartFocus?(minutes) }() },
            onEditLimits: way { $0.onEditLimits?() }
        )
        guard let shown = show(message) else { return }
        current = request
        self.stage = stage
        takeDown = { exit in
            stage.isLeaving = true
            if case .drift = request.reason, exit == .back {
                stage.isGoingBack = true
                shown(.back)
            } else {
                shown(.other)
            }
        }
        onPresent?(request)
        guard case .drift = request.reason else { return }
        Task { [weak self] in
            if let hills = await self?.hillsProvider?(), !stage.isLeaving { stage.hills = hills }
        }
    }

    /// Takes the screen down. Doesn't grant a pass: only the "2 minutes on …"
    /// button does that, via `onOverride`.
    func dismiss() { dismiss(.other) }

    private func dismiss(_ exit: Exit) {
        guard isPresenting else { return }
        current = nil
        takeDown?(exit)
        takeDown = nil
    }

    /// For a test copy: the screen in a state it takes a click to get to.
    func rehearse(asks: Bool, goesBackAfter delay: Duration?) {
        guard UITestMode.isOn else { return }
        stage?.isConfirming = asks
        guard let delay else { return }
        Task {
            try? await Task.sleep(for: delay)
            dismiss(.back)
        }
    }

    // MARK: - Windows

    static func cover(_ message: OverlayMessage) -> ((Exit) -> Void)? {
        let windows = (MomentWindow.quietFrame.map { [$0] } ?? NSScreen.screens.map(\.frame)).map { window(over: $0, message) }
        // The main screen's copy takes the keys, so esc and return work there.
        guard let main = windows.first(where: { $0.screen == NSScreen.main }) ?? windows.first else { return nil }
        for window in windows where window !== main { window.comeUp(takesKeys: false) }
        main.comeUp()
        return { exit in
            for window in windows { window.leave(after: exit == .back ? BlockOverlayView.climbs : 0, over: exit == .back ? 0.45 : 0.25) }
        }
    }

    private static func window(over frame: NSRect, _ message: OverlayMessage) -> MomentWindow {
        let window = MomentWindow(covering: frame, level: .screenSaver, behavior: [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary])
        switch message.request.reason {
        case .drift(let policy):
            window.contentView = MomentHost(rootView: BlockOverlayView(message: message, policy: policy))
        case .dailyLimit(let limit):
            // Blur whatever was on screen, then the SwiftUI content on top.
            let blur = NSVisualEffectView(frame: NSRect(origin: .zero, size: frame.size))
            blur.material = .fullScreenUI
            blur.blendingMode = .behindWindow
            blur.state = .active
            blur.autoresizingMask = [.width, .height]
            let host = MomentHost(rootView: LimitOverlayView(message: message, limit: limit))
            host.frame = blur.bounds
            host.autoresizingMask = [.width, .height]
            blur.addSubview(host)
            window.contentView = blur
        }
        window.setFrame(frame, display: true)
        return window
    }
}

// MARK: - Message payload

struct OverlayMessage {
    let request: BlockRequest
    let stage: BlockStage
    /// When the screen came up; every button's wait counts from it.
    let shownAt: Date
    let motivational: String
    let context: (Date?) -> BlockContext?
    let backToAppName: () -> String?
    let isTabPaused: () -> Bool
    let canStartSession: () -> Bool
    let limitStatus: () -> LimitStatus?
    let sessionMinutes: () -> Int
    let onOverride: () -> Void
    let onBackToWork: () -> Void
    let onAllowForSession: () -> Void
    let onExtraTime: () -> Void
    let onEndSession: () -> Void
    let onStartFocus: (Int) -> Void
    let onEditLimits: () -> Void

    var appName: String { request.appName }
    var bundleId: String { request.bundleId }
    var host: String? { request.host }
}
