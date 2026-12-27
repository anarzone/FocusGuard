import AppKit
import SwiftUI
import SwiftData

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var appState: AppState!
    private var menuBarController: MenuBarController?
    private let onboarding = OnboardingWindowController()
    private var mainWindow: NSWindow?
    private var menuWindow: NSWindow?
    /// Tracks whether the user has interacted with the app since launch.
    /// Used to decide whether the main window should auto-open on first launch
    /// (Finder click) vs stay hidden (login startup).
    private var didShowMainWindow = false

    /// Read in `applicationWillFinishLaunching`, while the launch Apple
    /// event is still the current one.
    private var launchedAsLoginItem = false
    /// `focusguard://` links that arrived before AppState was up.
    private var pendingRoutes: [FocusGuardURL] = []

    func applicationWillFinishLaunching(_ notification: Notification) {
        launchedAsLoginItem = Self.isLoginItemLaunch(
            NSAppleEventManager.shared().currentAppleEvent,
            loginItemEnabled: LoginItemController.isEnabled,
            systemUptime: ProcessInfo.processInfo.systemUptime
        ) || UserDefaults.standard.bool(forKey: Self.quietStart)
    }

    /// `-quietStart YES`: back in the menu bar without a window, as at login.
    /// An update that installs itself doesn't take the screen.
    private static let quietStart = "quietStart"

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The unit-test bundle is injected into this same app as its test host,
        // so this runs during `xcodebuild test`. A headless CI runner can't host
        // the menu bar, a main window, or `.regular` Dock activation — bringing
        // them up makes the host "never finish bootstrapping" and abort. Tests
        // construct the pieces they need directly, so do nothing here under test.
        if NSClassFromString("XCTestCase") != nil { return }

        appState = AppState()
        // The UI tests' copy: straight into the window, with no menu bar
        // item or onboarding beside the real app's.
        if UITestMode.isOn {
            if UserDefaults.standard.bool(forKey: "FocusGuardUITestLight") { NSApp.appearance = NSAppearance(named: .aqua) }
            if UserDefaults.standard.bool(forKey: "FocusGuardUITestDark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
            UITestMode.enterPhase(appState)
            if UITestMode.opensMenu { openMenuWindow() } else { openMainWindow(tab: .home) }
            UITestMode.enterMoment(appState)
            return
        }
        AppAppearance.applyStored()
        // Starts the trial's reminder and end-of-trial timer.
        Entitlements.shared.refresh()
        menuBarController = MenuBarController(
            glyphProvider: { [appState = appState!] in appState.statusGlyphState },
            labelProvider: { [appState = appState!] in appState.statusLabel() },
            minuteProvider: { [appState = appState!] in appState.sessionMinuteMark() },
            changeDelayProvider: { [appState = appState!] in appState.statusItemChangeDelay() }
        ) { [weak self, appState = appState!] in
            MenuBarView(
                permissions: appState.permissions,
                appState: appState,
                onOpenMain: { tab in self?.openMainWindow(tab: tab) },
                dismiss: { self?.menuBarController?.close() }
            )
        }
        appState?.island?.statusItemFrame = { [weak self] in self?.menuBarController?.statusItemFrame }
        appState?.island?.restoreWaiting()

        // Apply the persisted "Show in Dock" preference. When enabled the
        // app stays in .regular policy so the Dock icon is always visible —
        // user can launch FocusGuard from the Dock without needing the menu
        // bar at all.
        if (UserDefaults.standard.object(forKey: SettingsKeys.showInDock) as? Bool ?? true) {
            NSApp.setActivationPolicy(.regular)
        }

        // Listen for changes to the toggle so it takes effect immediately
        // without a relaunch.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applyDockPreference),
            name: UserDefaults.didChangeNotification,
            object: nil
        )

        // If the user explicitly launched us (Finder double-click, Spotlight,
        // brew install + open), surface the Home window. If we were started
        // by login items we stay quiet so the menu bar item is the only sign.
        NotificationCenter.default.addObserver(forName: .showOnboarding, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, let appState = self.appState else { return }
                self.onboarding.show(appState: appState, startAt: .permissions)
            }
        }

        NotificationCenter.default.addObserver(forName: .openMainWindowFromExtension, object: nil, queue: .main) { [weak self] note in
            let tab = note.object as? MainTab
            Task { @MainActor in self?.openMainWindow(tab: tab) }
        }

        // People who already have sessions on record were onboarded by the
        // old flow; don't greet them as new.
        if !OnboardingState.isCompleted,
           Persistence.fetchCount(appState.container.mainContext, FetchDescriptor<Session>()) > 0 {
            OnboardingState.isCompleted = true
        }

        if !launchedAsLoginItem {
            if OnboardingState.isCompleted {
                openMainWindow(tab: .home)
            } else {
                onboarding.show(appState: appState)
            }
        }

        pendingRoutes.forEach(appState.open)
        pendingRoutes = []
    }

    /// `focusguard://` links (see `FocusGuardURL`), from the paused-tab page.
    func application(_ application: NSApplication, open urls: [URL]) {
        let routes = urls.compactMap(FocusGuardURL.init)
        guard let appState else {
            pendingRoutes += routes
            return
        }
        routes.forEach(appState.open)
    }

    @objc private func applyDockPreference() {
        let pref = (UserDefaults.standard.object(forKey: SettingsKeys.showInDock) as? Bool ?? true)
        let current = NSApp.activationPolicy()
        if pref && current != .regular {
            NSApp.setActivationPolicy(.regular)
        } else if !pref && current == .regular && mainWindow == nil {
            // Only drop the Dock icon when the user has explicitly opted out
            // AND the main window isn't open (otherwise we'd hide the Dock
            // icon mid-session, which is weird).
            NSApp.setActivationPolicy(.accessory)
        }
    }

    /// Whether macOS started us as a login item. Login items get an
    /// open-application Apple event flagged `keyAELaunchedAsLogInItem`;
    /// Finder, Dock, Spotlight and `open` don't set it. (Checking for a
    /// launchd parent doesn't work: every app launched from Finder has one.)
    /// Fallback: launch-at-login is on and the Mac booted moments ago.
    static func isLoginItemLaunch(_ event: NSAppleEventDescriptor?,
                                  loginItemEnabled: Bool,
                                  systemUptime: TimeInterval) -> Bool {
        if let event,
           event.eventID == AEEventID(kAEOpenApplication),
           event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem) {
            return true
        }
        return loginItemEnabled && systemUptime < 180
    }

    func applicationWillTerminate(_ notification: Notification) {
        appState?.tracker.flush()
        appState?.extensionBridge.stop()
        DecisionLog.shared.save()
    }

    /// Fired when the user clicks the app in Finder or Dock while it's already
    /// running. With LSUIElement the app has no Dock icon, so this most often
    /// means the user double-clicked /Applications/FocusGuard.app — they want
    /// the UI to come up. Default behavior is "do nothing"; we override to
    /// open the main window on the Home tab.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openMainWindow()
        return false   // we handled the reopen ourselves
    }

    /// Opens (or brings to front) the standalone window, on `tab` if one is
    /// asked for (otherwise where it was, or Today when it's new).
    /// Created lazily; kept alive after close so reopening is instant.
    /// Switches the app to `.regular` activation policy so it shows in the
    /// Dock and Cmd+Tab. Closing the window switches back to `.accessory`,
    /// which hides the Dock icon — the app stays running in the menu bar.
    /// The menu's panel in a window of its own, for the click tests: their
    /// copy has no status item to open it from.
    private func openMenuWindow() {
        if !UITestMode.isQuiet { NSApp.setActivationPolicy(.regular) }
        OnScreen.shared.setMenu(true)
        let panel = MenuBarView(permissions: appState.permissions, appState: appState, onOpenMain: { [weak self] in self?.openMainWindow(tab: $0) }).fixedSize()
        let window = NSWindow(contentViewController: NSHostingController(rootView: panel))
        window.title = "Menu"
        window.isReleasedWhenClosed = false
        // At the left: it grows to the right as panes open, and what's past the
        // edge of a small screen can't be clicked.
        if let visible = NSScreen.main?.visibleFrame { window.setFrameTopLeftPoint(NSPoint(x: visible.minX + 8, y: visible.maxY)) }
        bringForward(window)
        menuWindow = window
    }

    private func bringForward(_ window: NSWindow?) {
        guard UITestMode.isQuiet else {
            window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        // It can't be activated at all this way, whatever its buttons ask for.
        NSApp.setActivationPolicy(.prohibited)
        window?.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)
        window?.orderFrontRegardless()
    }

    func openMainWindow(tab: MainTab? = nil) {
        // Show in Dock + Cmd+Tab while a window is up.
        if !UITestMode.isQuiet { NSApp.setActivationPolicy(.regular) }

        if mainWindow == nil {
            let view = MainWindowView(appState: appState, initialTab: tab ?? .home)
            let hosting = NSHostingController(rootView: view)
            // The window sets the size and the pages fill it (they scroll or
            // truncate). Letting the content set a minimum as well crashed on
            // short windows: AppKit keeps a window on its screen, which can
            // put it below that minimum, and auto layout never settles.
            hosting.sizingOptions = []
            let size = MainWindowSize.fitting(visible: NSScreen.main?.visibleFrame)
            hosting.preferredContentSize = size

            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.contentViewController = hosting
            window.title = "FocusGuard"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            // An empty unified toolbar makes the title bar taller, so the
            // traffic lights sit inside the inset sidebar panel with room
            // around them instead of against its top edge. It has no items,
            // so clicks still reach the page header beside it.
            window.toolbar = NSToolbar(identifier: "MainWindowToolbar")
            window.toolbarStyle = .unified
            window.titlebarSeparatorStyle = .none
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.minSize = MainWindowSize.minimum
            window.center()
            // The click tests' Macs can have screens narrower than the window
            // (1024 points): their copy sits at the left edge, sidebar in view.
            if UITestMode.isOn, let visible = NSScreen.main?.visibleFrame {
                window.setFrameTopLeftPoint(NSPoint(x: visible.minX, y: visible.maxY))
            }

            // When the user clicks the red traffic light, drop the Dock icon
            // and go back to accessory mode. The app stays alive through the
            // menu bar item.
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(mainWindowWillClose(_:)),
                name: NSWindow.willCloseNotification,
                object: window
            )

            // Its clocks and reloads run only while it can be seen.
            // Behind the desktop it never can, and is looked at all the same.
            if !UITestMode.isQuiet { OnScreen.shared.follow(window) }
            mainWindow = window
        } else if let tab {
            // Already open: switch tabs in place, whatever the user last picked.
            NotificationCenter.default.post(name: .selectMainTab, object: tab)
        }

        // Now, not when the occlusion notice arrives: the page shows fresh
        // numbers and loads at once.
        OnScreen.shared.setWindow(true)
        bringForward(mainWindow)
        didShowMainWindow = true
    }

    @objc private func mainWindowWillClose(_ note: Notification) {
        // If the user has opted into a persistent Dock icon, keep the
        // .regular activation policy on window close. Otherwise drop back to
        // .accessory: hides the Dock icon, app keeps running via the menu
        // bar item only.
        if (UserDefaults.standard.object(forKey: SettingsKeys.showInDock) as? Bool ?? true) { return }
        DispatchQueue.main.async {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    /// We're a menu-bar-resident app — closing any window (main, break overlay,
    /// session-end sheet) must never terminate the process. The menu bar item
    /// is the canonical "running" indicator. Without this returning false a
    /// stray break-overlay close was quitting the app on Tahoe.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }
}
