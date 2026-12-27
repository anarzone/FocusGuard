import AppKit
import Foundation

/// Reads the active tab URL from a frontmost browser via AppleScript.
///
/// Why AppleScript and not the Accessibility API:
/// - Chromium browsers gate their AX tree behind `AXManualAccessibility` for
///   performance. Even with the flag set, the tree is brittle.
/// - Every browser ships an AppleScript dictionary with a stable
///   `active tab` / `current tab` accessor.
///
/// Threading: NSAppleScript blocks the calling thread for ~50–200ms. Running
/// it on the main actor every tracker tick caused visible UI hitches, so we
/// run scripts on a serial background queue and post the result back to the
/// main actor via `lastFetchedURL` (an in-memory cache the tracker reads).
/// A different address than before calls `onURLChange`, so the tracker
/// looks again at once instead of waiting for its next tick.
///
/// Cost: each read wakes the browser too. It's only a fallback, used while a
/// browser without the extension is in front, at most every `maxAge`
/// seconds unless the window's title just changed (a new tab or page).
///
/// Private windows: Chromium browsers and Arc say when the front window is
/// one, and that's kept beside the address (`isPrivateWindow`). Safari has no
/// way to tell a script, so its private windows look like any others.
///
/// Permission model: NSAppleEventsUsageDescription is set in Info.plist. macOS
/// prompts the first time we send to each browser. Denials are remembered in
/// UserDefaults, and a denied browser is only tried again every few minutes
/// (macOS doesn't prompt again; it just answers), so access granted later in
/// System Settings is picked up without a relaunch.
@MainActor
final class BrowserTabReader {
    nonisolated static let browserBundleIDs: Set<String> = [
        "com.google.Chrome",
        "com.google.Chrome.canary",
        "com.google.Chrome.beta",
        "com.brave.Browser",
        "com.brave.Browser.beta",
        "com.microsoft.edgemac",
        "com.microsoft.edgemac.Beta",
        "com.apple.Safari",
        "com.apple.SafariTechnologyPreview",
        "company.thebrowser.Browser",   // Arc
        "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera",
    ]

    nonisolated static func isBrowser(bundleIdentifier: String) -> Bool {
        browserBundleIDs.contains(bundleIdentifier)
    }

    // MARK: - In-memory snapshot

    /// Last fetched URL per browser bundle id. Updated from the background
    /// fetch queue once a script returns.
    private var fetchedURL: [String: String?] = [:]
    /// Browsers whose front window was private at the last fetch.
    private var privateWindows: Set<String> = []
    /// Background fetch in flight per bundle id. Prevents stacking calls.
    private var fetchInFlight: Set<String> = []
    /// Wall-clock time of last fetch attempt per bundle id (cache TTL).
    private var lastFetchAttempt: [String: Date] = [:]

    /// Called on the main actor when a fetch brings a different address.
    var onURLChange: (() -> Void)?

    /// Bundle ids the user denied automation access for. Persisted across launches.
    private var deniedAutomation: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: SettingsKeys.browserAutomationDenied) ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: SettingsKeys.browserAutomationDenied) }
    }
    /// When each denied browser was last refused, this launch.
    private var deniedAt: [String: Date] = [:]
    nonisolated static let deniedRetryInterval: TimeInterval = 5 * 60

    private let scriptQueue = AppleScriptQueue.shared

    // MARK: - Public API

    /// Returns the most recently fetched URL for this browser, kicking off a
    /// background refresh if the cache is older than `maxAge` (or `refresh`
    /// asks for one: the title changed). Non-blocking — the first call for a
    /// given browser returns nil; `onURLChange` fires when the script
    /// finishes ~100ms later with the URL.
    func currentURL(forBundleId bundleId: String, maxAge: TimeInterval = 2, refresh: Bool = false) -> String? {
        let now = Date()
        if deniedAutomation.contains(bundleId),
           !Self.shouldRetryDenied(lastDenied: deniedAt[bundleId], now: now) {
            return nil
        }

        let isStale: Bool
        if let last = lastFetchAttempt[bundleId] {
            isStale = refresh || now.timeIntervalSince(last) >= maxAge
        } else {
            isStale = true
        }

        if isStale && !fetchInFlight.contains(bundleId) {
            fetchInFlight.insert(bundleId)
            lastFetchAttempt[bundleId] = now
            scheduleFetch(forBundleId: bundleId)
        }
        return fetchedURL[bundleId] ?? nil
    }

    /// Whether the front window was private when the address was last read.
    func isPrivateWindow(forBundleId bundleId: String) -> Bool {
        privateWindows.contains(bundleId)
    }

    func resetAutomationDenials() {
        deniedAutomation = []
        deniedAt.removeAll()
        fetchedURL.removeAll()
        lastFetchAttempt.removeAll()
    }

    /// Whether to ask a denied browser again: once per launch, then every
    /// `deniedRetryInterval`.
    nonisolated static func shouldRetryDenied(lastDenied: Date?, now: Date,
                                              interval: TimeInterval = deniedRetryInterval) -> Bool {
        guard let lastDenied else { return true }
        return now.timeIntervalSince(lastDenied) >= interval
    }

    // MARK: - Background fetch

    private func scheduleFetch(forBundleId bundleId: String) {
        guard let appName = Self.appName(for: bundleId),
              let source = Self.scriptSource(for: bundleId, appName: appName) else {
            fetchInFlight.remove(bundleId)
            return
        }

        scriptQueue.async { [weak self] in
            let result = Self.runScript(source: source, bundleId: bundleId)
            DispatchQueue.main.async {
                guard let self else { return }
                self.fetchInFlight.remove(bundleId)
                let before = self.fetchedURL[bundleId] ?? nil
                let wasPrivate = self.privateWindows.contains(bundleId)
                self.privateWindows.remove(bundleId)
                switch result {
                case .url(let url, let isPrivate):
                    self.fetchedURL[bundleId] = url
                    if isPrivate { self.privateWindows.insert(bundleId) }
                    if self.deniedAutomation.contains(bundleId) {
                        self.deniedAutomation.remove(bundleId)
                        self.deniedAt[bundleId] = nil
                    }
                case .denied:
                    var denied = self.deniedAutomation
                    denied.insert(bundleId)
                    self.deniedAutomation = denied
                    self.deniedAt[bundleId] = Date()
                    self.fetchedURL[bundleId] = nil
                case .error:
                    self.fetchedURL[bundleId] = nil
                }
                if (self.fetchedURL[bundleId] ?? nil) != before || self.privateWindows.contains(bundleId) != wasPrivate {
                    self.onURLChange?()
                }
            }
        }
    }

    // MARK: - Script execution (off-main)

    private enum FetchResult {
        case url(String, isPrivate: Bool)
        case denied
        case error
    }

    /// Marked `nonisolated` so the background `scriptQueue` can call it without
    /// crossing the main-actor boundary. NSAppleScript is callable from any
    /// thread; this method touches no actor state of BrowserTabReader.
    nonisolated private static func runScript(source: String, bundleId: String) -> FetchResult {
        guard !UITestMode.leavesOtherAppsAlone, let script = NSAppleScript(source: source) else { return .error }
        var error: NSDictionary?
        let descriptor = script.executeAndReturnError(&error)
        if let error {
            let code = (error[NSAppleScript.errorNumber] as? Int) ?? 0
            // -1743/-1744 = "Not authorized to send Apple events"
            if code == -1743 || code == -1744 {
                return .denied
            }
            return .error
        }
        let value = descriptor.stringValue ?? ""
        if value.hasPrefix(privateMark) { return .url(String(value.dropFirst(privateMark.count)), isPrivate: true) }
        return value.isEmpty ? .error : .url(value, isPrivate: false)
    }

    // MARK: - Static script generation

    private static func appName(for bundleId: String) -> String? {
        switch bundleId {
        case "com.google.Chrome":            return "Google Chrome"
        case "com.google.Chrome.canary":     return "Google Chrome Canary"
        case "com.google.Chrome.beta":       return "Google Chrome Beta"
        case "com.brave.Browser":            return "Brave Browser"
        case "com.brave.Browser.beta":       return "Brave Browser Beta"
        case "com.microsoft.edgemac":        return "Microsoft Edge"
        case "com.microsoft.edgemac.Beta":   return "Microsoft Edge Beta"
        case "com.apple.Safari":             return "Safari"
        case "com.apple.SafariTechnologyPreview": return "Safari Technology Preview"
        case "company.thebrowser.Browser":   return "Arc"
        case "com.vivaldi.Vivaldi":          return "Vivaldi"
        case "com.operasoftware.Opera":      return "Opera"
        default: return nil
        }
    }

    /// Put before the address when the window is private.
    nonisolated private static let privateMark = "private:"

    /// How a browser's script says the front window is private. Not at all
    /// for Safari; Arc has its own word.
    private static func privateCheck(for bundleId: String) -> String? {
        if bundleId.hasPrefix("com.apple.Safari") { return nil }
        if bundleId == "company.thebrowser.Browser" { return "incognito of front window" }
        return "mode of front window is not \"normal\""
    }

    static func scriptSource(for bundleId: String, appName: String) -> String? {
        let isSafari = bundleId.hasPrefix("com.apple.Safari")
        let tabAccessor = isSafari ? "current tab" : "active tab"
        let check = privateCheck(for: bundleId).map {
            "try\n        if \($0) then set windowMark to \"\(privateMark)\"\n    end try"
        } ?? ""
        return """
            tell application "\(appName)"
                if (count of windows) is 0 then return ""
                set windowMark to ""
                \(check)
                try
                    return windowMark & (URL of \(tabAccessor) of front window)
                on error
                    return ""
                end try
            end tell
        """
    }
}
