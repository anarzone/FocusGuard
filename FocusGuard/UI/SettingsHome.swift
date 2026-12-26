import SwiftData
import SwiftUI

/// Settings, simply: the four things worth changing, and a door to each of
/// the detailed pages, which are all still there.
struct SettingsHome: View {
    @Bindable var appState: AppState
    /// Opens one of the detailed pages.
    let open: (SettingsPane) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("Settings")
                    .font(.system(size: 30, weight: .heavy)).kerning(-0.6)
                    .foregroundStyle(Theme.primaryText)
                    .accessibilityAddTraits(.isHeader)
                HStack(alignment: .top, spacing: 44) {
                    VStack(alignment: .leading, spacing: 30) {
                        SettingsGoal(usual: appState.day?.known.usualDay)
                        VStack(alignment: .leading, spacing: 10) {
                            DayTitle(String(localized: "When I wander off in a session"))
                            WanderChoices(appState: appState)
                        }
                        if FeatureFlags.music { SettingsMusic(appState: appState) }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    VStack(alignment: .leading, spacing: 30) {
                        SettingsTaught(appState: appState)
                        everythingElse
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.automatic)
    }

    private var everythingElse: some View {
        VStack(alignment: .leading, spacing: 8) {
            DayTitle(String(localized: "Everything else"))
            VStack(spacing: 0) {
                ForEach(SettingsPane.allCases) { pane in SettingsDoor(pane: pane) { open(pane) } }
            }
            // The rows' own padding hangs out, so their text lines up with the title.
            .padding(.horizontal, -10)
        }
    }
}

/// A detailed page of Settings, and what's in it.
private struct SettingsDoor: View {
    let pane: SettingsPane
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: pane.glyph)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.focus)
                    .frame(width: 20)
                Text(pane.label).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.primaryText)
                    .fixedSize()
                Text(pane.inside).font(.system(size: 12)).foregroundStyle(Theme.secondaryText).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.tertiaryText)
            }
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(hovering ? Theme.control : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(pane.label)
        .accessibilityHint(pane.inside)
    }
}

extension SettingsPane {
    /// What's in it, in a few words.
    var inside: String {
        switch self {
        case .general:       return String(localized: "Open at login, Dock, menu bar, appearance")
        case .sessions:      return String(localized: "Names, usual length, breaks, calls")
        case .blocking:      return String(localized: "What gets put away, and how")
        case .limits:        return String(localized: "A little of a site each day")
        case .notifications: return String(localized: "Morning plan, wrap-ups, sounds")
        case .integrations:  return String(localized: "Calendar, tasks, Slack, your AI tools")
        case .privacy:       return String(localized: "What's kept, exports, erasing")
        case .pro:           return String(localized: "Your plan and licence")
        case .about:         return String(localized: "Version, help, feedback")
        }
    }
}

// MARK: - The goal

/// The daily goal, beside what a day of theirs usually comes to.
struct SettingsGoal: View {
    let usual: TimeInterval?
    @AppStorage(SettingsKeys.Goal.dailyFocusMinutes) private var minutes = GoalDefaults.dailyFocusMinutes

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                DayTitle(String(localized: "Daily goal"))
                Text(usual.map { String(localized: "You usually work \(DayPanelWords.duration($0)) a day.", comment: "A duration") }
                    ?? String(localized: "How much focused work makes a good day."))
                    .font(.system(size: 13)).foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                step("minus", String(localized: "Lower the daily goal"), by: -15).disabled(minutes <= FocusGoal.range.lowerBound)
                Text(FocusGoal.format(minutes: minutes))
                    .font(.system(size: 18, weight: .bold).monospacedDigit()).foregroundStyle(Theme.primaryText)
                    .frame(minWidth: 76)
                step("plus", String(localized: "Raise the daily goal"), by: 15).disabled(minutes >= FocusGoal.range.upperBound)
            }
        }
    }

    private func step(_ symbol: String, _ label: String, by amount: Int) -> some View {
        Button { minutes = min(FocusGoal.range.upperBound, max(FocusGoal.range.lowerBound, minutes + amount)) } label: {
            Image(systemName: symbol).font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.primaryText)
                .frame(width: 34, height: 34).background(Circle().fill(Theme.control)).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: - Wandering off

/// The three things that can happen, and for the third how firmly. Shared by
/// Settings and the menu's Quick settings.
struct WanderChoices: View {
    @Bindable var appState: AppState
    /// In the menu: smaller, without the timings.
    var isCompact = false

    @State private var showsTimings = false
    /// The preset under the pointer: what it does, before picking it.
    @State private var considered: DriftResponse?
    // Not the real app's, in a test copy.
    @AppStorage(SettingsKeys.showNotifications, store: UITestMode.defaults) private var showsCards = true
    @AppStorage(SettingsKeys.Escalation.notificationsEnabled, store: UITestMode.defaults) private var nudges = true

    private var engine: EscalationEngine { appState.escalationEngine }

    var body: some View {
        let locked = appState.isStrictLocked
        VStack(alignment: .leading, spacing: 2) {
            choice(.leaveAlone, String(localized: "Leave me alone"), String(localized: "It only shows in your day."))
            choice(.tellOnce, String(localized: "Tell me once"), String(localized: "One card, half a minute in, while going back still saves your stretch."))
            choice(.stepIn, String(localized: "Hold the site"), engine.strictMode ? String(localized: "It's put away as soon as you drift.") : String(localized: "A nudge first, then it's put away."))
            if engine.wander == .stepIn { howFirmly.padding(.leading, isCompact ? 28 : 34).padding(.trailing, 10).padding(.bottom, 8) }
            if engine.wander == .tellOnce, !showsCards || !nudges { cardsAreOff }
            if let coach = engine.coachInstead() {
                note(String(localized: "Right now your weekly coach's rule comes first: \(coach.title).", comment: "A preset: Gentle, Standard or Strict"))
            } else if locked {
                note(String(localized: "Strict stays on until this session ends."))
            }
        }
        .disabled(locked)
        .opacity(locked ? 0.6 : 1)
        .padding(.horizontal, -10)
        .sheet(isPresented: $showsTimings) { DriftTimingsSheet(appState: appState) }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: isCompact ? 11 : 12)).foregroundStyle(Theme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10).padding(.top, 4)
    }

    /// The one card can't come while notifications or nudges are off.
    private var cardsAreOff: some View {
        HStack(spacing: 10) {
            Text("Notifications are off, so the card can't come.")
                .font(.system(size: isCompact ? 11 : 12)).foregroundStyle(Theme.distractionInk)
                .fixedSize(horizontal: false, vertical: true)
            Button("Turn on") {
                showsCards = true
                nudges = true
            }
            .buttonStyle(.capsule(.secondary, height: 26))
        }
        .padding(.leading, isCompact ? 35 : 38).padding(.trailing, 10).padding(.vertical, 4)
    }

    private func choice(_ wander: WanderOff, _ title: String, _ detail: String) -> some View {
        let on = engine.wander == wander
        return Button { appState.setWanderOff(wander) } label: {
            HStack(alignment: .top, spacing: isCompact ? 9 : 12) {
                Circle()
                    .strokeBorder(on ? Theme.focus : Theme.tertiaryText, lineWidth: on ? 5 : 1.5)
                    .frame(width: 16, height: 16)
                    .padding(.top, isCompact ? 0 : 1)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: isCompact ? 13 : 15, weight: .semibold)).foregroundStyle(Theme.primaryText)
                    Text(detail).font(.system(size: isCompact ? 11 : 13)).foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, isCompact ? 6 : 9)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(on ? Theme.control : .clear))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityValue(detail)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var howFirmly: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 4) {
                ForEach(DriftResponse.allCases) { response in
                    let on = engine.picked == response
                    Button { appState.setDriftResponse(response) } label: {
                        Text(response.title)
                            .font(.system(size: isCompact ? 12 : 13, weight: .semibold))
                            .foregroundStyle(on ? .white : Theme.primaryText)
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .padding(.horizontal, isCompact ? 10 : 14)
                            .frame(height: isCompact ? 26 : 30)
                            .background(Capsule().fill(on ? DayButton.dark : Theme.control))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .onHover { inside in
                        if inside { considered = response } else if considered == response { considered = nil }
                    }
                    .accessibilityHint(SettingsSessionsPane.summary(response))
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.top, 8)
            Text((considered ?? engine.picked).map(SettingsSessionsPane.summary) ?? String(localized: "You've tuned the timings by hand. Pick a preset to go back to one."))
                .font(.system(size: isCompact ? 11 : 12)).foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                // As tall as the longest, so nothing moves under the pointer.
                .frame(minHeight: isCompact ? 28 : 32, alignment: .topLeading)
            if !isCompact { Button("Fine-tune the timings…") { showsTimings = true }.buttonStyle(.textLink) }
        }
    }
}

// MARK: - Music

/// The playlist a session starts with, picked in place.
struct SettingsMusic: View {
    @Bindable var appState: AppState
    @State private var showsMusic = false

    private var music: FocusMusic { appState.music }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                DayTitle(String(localized: "Music with my sessions"))
                Text(music.selected.map { String(localized: "It starts with a session, in \($0.service.name).", comment: "Spotify or Apple Music") }
                    ?? String(localized: "Nothing starts by itself."))
                    .font(.system(size: 13)).foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Menu {
                ForEach(music.playlists) { playlist in
                    Button {
                        music.select(playlist.uri)
                        music.player(for: playlist.service).requestPermission()
                    } label: {
                        if music.selectedURI == playlist.uri { Label(playlist.title, systemImage: "checkmark") } else { Text(playlist.title) }
                    }
                }
                if music.selectedURI != nil {
                    Divider()
                    Button("No music") { music.select(nil) }
                }
                Divider()
                Button("Find a playlist…") { showsMusic = true }
            } label: {
                HStack(spacing: 6) {
                    Text(music.selected?.title ?? String(localized: "No music")).lineLimit(1).truncationMode(.tail)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.secondaryText)
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.primaryText)
                .padding(.horizontal, 14)
                .frame(maxWidth: 210)
                .frame(height: 34)
                .background(Capsule().fill(Theme.control))
                .contentShape(Capsule())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Music with my sessions")
            .accessibilityValue(music.selected?.title ?? String(localized: "No music"))
            .popover(isPresented: $showsMusic, arrowEdge: .trailing) {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    MusicPane(music: music, now: context.date, inSession: appState.sessionManager.currentSession != nil) { showsMusic = false }
                }
                .frame(height: 520).padding(8)
            }
        }
    }
}

// MARK: - What it was taught

/// What the user has said about apps and sites, newest first, each with a way
/// to take it back.
struct SettingsTaught: View {
    @Bindable var appState: AppState

    struct Item: Identifiable, Equatable {
        let key: String
        let isSite: Bool
        let name: String
        /// Nil: it was to be left as it is.
        let classification: Classification?
        var id: String { "\(isSite)\(key)\(classification == nil)" }

        var text: String {
            switch classification {
            case .focus:       return String(localized: "\(name) is work", comment: "What the user taught: an app or a site")
            case .neutral:     return String(localized: "\(name) doesn't count either way", comment: "What the user taught: an app or a site is neither work nor a distraction")
            case .distraction: return String(localized: "\(name) pulls me away", comment: "What the user taught: an app or a site is a distraction")
            case nil:          return String(localized: "\(name) stays as it is", comment: "What the user taught: don't ask about this app or site")
            }
        }
    }

    /// What was just forgotten, and the way back.
    private struct Forgotten { let item: Item, undo: Classifier.SortUndo? }

    static let shown = 4
    @State private var items: [Item] = []
    @State private var showsAll = false
    @State private var forgotten: Forgotten?
    @State private var refused: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                DayTitle(String(localized: "What you've taught it"))
                Spacer(minLength: 0)
                if items.count > Self.shown {
                    Button(showsAll ? String(localized: "Show fewer") : String(localized: "Show all \(items.count)")) { showsAll.toggle() }.buttonStyle(.textLink)
                }
            }
            if items.isEmpty, forgotten == nil {
                Text("Nothing yet. Click an app in your day to say what it is to you.")
                    .font(.system(size: 13)).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(showsAll ? items : Array(items.prefix(Self.shown))) { item in
                HStack(spacing: 10) {
                    Text(item.text).font(.system(size: 14)).foregroundStyle(Theme.primaryText).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    DayPill(title: String(localized: "Forget", comment: "Button: forget what the user said about an app or a site"), quiet: true) { forget(item) }
                        .accessibilityLabel("Forget \(item.name)")
                }
                .frame(height: 34)
            }
            if let forgotten {
                HStack(spacing: 10) {
                    Text("\(forgotten.item.name) is back to how it was.", comment: "An app or a site")
                        .font(.system(size: 13)).foregroundStyle(Theme.secondaryText).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    DayPill(title: String(localized: "Undo")) { undo(forgotten) }
                }
                .frame(height: 34)
            }
            if let refused { Text(refused).font(.system(size: 12)).foregroundStyle(Theme.secondaryText) }
        }
        .onAppear(perform: load)
    }

    private func load() { items = Self.items(in: appState.container.mainContext, memory: RidgeMemory.load()) }

    /// - Note: a rule the user made has 200 or more; FocusGuard's own and
    ///   smart categories' have less (`RuleSource`).
    static func items(in context: ModelContext, memory: RidgeMemory) -> [Item] {
        let descriptor = FetchDescriptor<AppRule>(predicate: #Predicate { $0.priority >= 200 }, sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        let rules = (try? context.fetch(descriptor)) ?? []
        let taught = rules.compactMap { rule -> Item? in
            guard rule.matchKind == .bundleId || rule.matchKind == .host else { return nil }
            let isSite = rule.matchKind == .host
            return Item(key: rule.pattern, isSite: isSite, name: isSite ? rule.pattern : DayWindowModel.appName(rule.pattern), classification: rule.classification)
        }
        let left = memory.leftAlone.sorted().map { key in
            let isSite = NSWorkspace.shared.urlForApplication(withBundleIdentifier: key) == nil && key.contains(".")
            return Item(key: key, isSite: isSite, name: isSite ? key : DayWindowModel.appName(key), classification: nil)
        }
        return left + taught
    }

    private func forget(_ item: Item) {
        refused = nil
        if item.classification == nil {
            var memory = RidgeMemory.load()
            memory.forget(item.key)
            memory.save()
            forgotten = Forgotten(item: item, undo: nil)
        } else if let undo = appState.classifier.forget(item.key, isSite: item.isSite) {
            // Smart categories had sorted it before the user did: their rule is back.
            if let record = appState.smartCategories.record(for: item.key) { appState.smartCategories.restore(record) }
            forgotten = Forgotten(item: item, undo: undo)
        } else {
            forgotten = nil
            refused = String(localized: "\(item.name) stays blocked until this Strict session ends.", comment: "An app or a site")
        }
        changed()
    }

    private func undo(_ forgotten: Forgotten) {
        if let undo = forgotten.undo {
            guard appState.classifier.undo(undo) else {
                refused = String(localized: "\(forgotten.item.name) stays blocked until this Strict session ends.", comment: "An app or a site")
                return
            }
        } else {
            var memory = RidgeMemory.load()
            memory.leaveAlone(forgotten.item.key)
            memory.save()
        }
        self.forgotten = nil
        changed()
    }

    private func changed() {
        load()
        NotificationCenter.default.post(name: .activityTotalsChanged, object: nil)
        appState.refreshDay(force: true)
    }
}
