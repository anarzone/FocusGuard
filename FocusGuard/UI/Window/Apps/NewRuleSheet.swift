import AppKit
import SwiftData
import SwiftUI

/// What the New rule sheet opens with.
struct NewRuleDraft: Identifiable {
    let id = UUID()
    var kind: RuleMatchKind = .host
    var pattern = ""
    /// For an app rule: its bundle id and name.
    var app: (bundleId: String, name: String)?
    var classification: Classification = .distraction
    /// What it's about was settled before the sheet: typing doesn't change it.
    var isKindPicked = false

    init() {}

    /// A rule for this app or site.
    init(item: AppsItem) {
        if let host = item.row.host {
            kind = .host
            pattern = host
        } else {
            kind = .bundleId
            app = (item.row.bundleId, item.name)
        }
        classification = item.row.classification
        isKindPicked = true
    }

    /// The kind stays as it's picked, whatever is typed.
    init(kind: RuleMatchKind) {
        self.kind = kind
        isKindPicked = true
    }

    /// A rule for whatever was typed: an address, or words in a title.
    init(typed text: String) {
        kind = RuleGuess.kind(text) ?? .titleRegex
        pattern = text
    }

    /// A rule for windows with these words in their title.
    init(titles text: String) {
        kind = .titleRegex
        pattern = text
        isKindPicked = true
    }

    /// A rule for part of this site, ready for its path.
    init(partOf item: AppsItem) {
        kind = .urlPrefix
        pattern = "\(item.target)/"
        classification = .distraction
        isKindPicked = true
    }
}

/// What kind of thing was typed, so nobody has to pick it first.
enum RuleGuess {
    /// Nil: too little to tell.
    static func kind(_ text: String) -> RuleMatchKind? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        // A pasted page means its site; "youtube.com/shorts", typed, that part of it.
        if NewRuleSheet.prefix(text) != nil, !text.contains("://"), !text.contains("?"), !text.contains("#") { return .urlPrefix }
        if !text.contains(" "), let host = DailyLimitsEngine.siteTarget(text), host.contains("."), !host.hasSuffix(".") { return .host }
        return text.contains(" ") ? .titleRegex : nil
    }

    /// The address in what was typed: a site, or a part of one.
    static func address(_ text: String) -> (pattern: String, kind: RuleMatchKind)? {
        switch kind(text) {
        case .host:      return DailyLimitsEngine.siteTarget(text).map { ($0, .host) }
        case .urlPrefix: return NewRuleSheet.prefix(text).map { ($0, .urlPrefix) }
        default:         return nil
        }
    }
}

/// New rule: App, Site, Part of a site or Window title, what it counts
/// as, and (for apps and sites) a daily limit.
struct NewRuleSheet: View {
    @Bindable var appState: AppState
    let onSaved: (Saved) -> Void

    /// What was made, and how to take it back.
    struct Saved {
        let pattern: String
        let kind: RuleMatchKind
        /// As it's said: the app's name, the address, or the words in the title.
        let name: String
        let classification: Classification
        let undo: Classifier.SortUndo
    }

    @Environment(\.dismiss) private var dismiss
    @State private var kind: RuleMatchKind
    @State private var pattern: String
    @State private var app: (bundleId: String, name: String)?
    @State private var classification: Classification
    @State private var withLimit = false
    @State private var limitMinutes = 30
    @State private var preview: RuleMatchPreview.Result?
    @State private var problem: String?
    @State private var recentApps: [UsageRow] = []
    /// Once picked by hand, what's typed doesn't change it.
    @State private var pickedKind: Bool
    @FocusState private var fieldFocused: Bool

    init(appState: AppState, draft: NewRuleDraft, onSaved: @escaping (Saved) -> Void) {
        self._appState = Bindable(wrappedValue: appState)
        self.onSaved = onSaved
        _kind = State(initialValue: draft.kind)
        _pattern = State(initialValue: draft.pattern)
        _app = State(initialValue: draft.app)
        _classification = State(initialValue: draft.classification)
        _pickedKind = State(initialValue: draft.isKindPicked)
    }

    private static let kinds: [(RuleMatchKind, String)] = [
        (.bundleId, String(localized: "App", comment: "An application, as opposed to a website")),
        (.host, String(localized: "Site", comment: "A website, as opposed to an app")),
        (.urlPrefix, String(localized: "Part of a site")),
        (.titleRegex, String(localized: "Window title")),
    ]

    private var canLimit: Bool { kind == .bundleId || kind == .host }
    private var limitAllowed: Bool { LimitGate.canAdd(existing: appState.limits.statuses.count) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New rule")
                .font(.system(size: 20, weight: .bold)).kerning(-0.3)
                .foregroundStyle(Theme.primaryText)
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: 6) {
                label(String(localized: "Match", comment: "Noun: what kind of thing a rule matches"))
                Picker("Match", selection: Binding(get: { kind }, set: { kind = $0; pickedKind = true })) {
                    ForEach(Self.kinds, id: \.0) { Text($0.1).tag($0.0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            VStack(alignment: .leading, spacing: 6) {
                label(fieldTitle)
                if kind == .bundleId {
                    appPicker
                } else {
                    TextField(placeholder, text: $pattern)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, design: kind == .titleRegex ? .default : .monospaced))
                        .autocorrectionDisabled()
                        .focused($fieldFocused)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.windowCard))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(fieldFocused ? Theme.focus.opacity(0.6) : Theme.hairline, lineWidth: fieldFocused ? 2 : 0.5))
                        .onSubmit(save)
                }
                if let meant {
                    DayPill(title: String(localized: "\(meant.name), the app", comment: "Button: the user typed an app's name; make the rule about the app")) {
                        app = (meant.bundleId, meant.name)
                        kind = .bundleId
                    }
                }
                Text(previewLine)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
            }

            VStack(alignment: .leading, spacing: 6) {
                label(String(localized: "Counts as"))
                HStack(spacing: 8) {
                    ForEach([Classification.focus, .neutral, .distraction], id: \.self) { c in
                        countsAs(c)
                    }
                }
            }

            if canLimit {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            label(String(localized: "Daily limit"))
                            Text(limitAllowed ? "Allow a little each day, then pause it" : "Free keeps one daily limit; this would be another, a Pro feature")
                                .font(.system(size: 11)).foregroundStyle(Theme.secondaryText)
                        }
                        Spacer(minLength: 8)
                        if withLimit { LimitStepper(minutes: limitMinutes) { limitMinutes = $0 } }
                        Toggle("Daily limit", isOn: $withLimit)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .disabled(!limitAllowed)
                    }
                    if !limitAllowed && appState.sessionManager.currentSession == nil {
                        LockedProRow(feature: .unlimitedLimits, title: String(localized: "Daily limits for any site"),
                                     detail: String(localized: "Pro sets a daily limit for every app and site."),
                                     systemImage: "hourglass",
                                     onTrialStarted: { withLimit = true })
                    }
                }
            }

            if classification == .distraction, kind == .urlPrefix || kind == .host {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle").foregroundStyle(Theme.focus)
                    Text("Tracking and the pause screen work on every plan. To stop these pages loading at all, turn on Block in the browser (Pro) in Settings › Blocking.")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 12))
                .foregroundStyle(Theme.bodyText)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.focus.opacity(0.07)))
            }

            if let problem {
                Label(problem, systemImage: "exclamationmark.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.destructive)
            }

            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(.capsule(.secondary, height: 32))
                    .keyboardShortcut(.cancelAction)
                Button("Add rule", action: save)
                    .buttonStyle(.capsule(.primary, height: 32))
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isValid)
            }
        }
        .padding(EdgeInsets(top: 22, leading: 24, bottom: 20, trailing: 24))
        .frame(width: 500)
        .background(Theme.windowBackground)
        .task {
            let now = Date.now
            recentApps = MenuInsightsBuilder.usageRows(context: appState.container.mainContext,
                                                       from: AppsRange.month.start(now: now), to: now, limit: 120)
                .filter { $0.host == nil }
        }
        .task(id: "\(kind.rawValue)|\(pattern)|\(app?.bundleId ?? "")") {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            preview = RuleMatchPreview.preview(kind: kind, pattern: kind == .bundleId ? (app?.bundleId ?? "") : pattern,
                                               context: appState.container.mainContext)
        }
        // "youtube.com/shorts" is part of a site: nobody has to say so first.
        .onChange(of: pattern) { if !pickedKind, kind != .bundleId, let guess = RuleGuess.kind(pattern) { kind = guess } }
        .onChange(of: kind) { problem = nil; if !canLimit { withLimit = false } }
        .onAppear { fieldFocused = kind != .bundleId }
    }

    // MARK: - Pieces

    /// The app whose name was typed.
    private var meant: UsageRow? {
        let text = cleanPattern
        guard kind != .bundleId, text.count >= 3 else { return nil }
        return recentApps.first { $0.name.lowercased().hasPrefix(text.lowercased()) }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.primaryText)
    }

    private var fieldTitle: String {
        switch kind {
        case .bundleId:   return String(localized: "App", comment: "An application, as opposed to a website")
        case .host:       return String(localized: "Site", comment: "A website, as opposed to an app")
        case .urlPrefix:  return String(localized: "Address starts with")
        case .titleRegex: return String(localized: "Window title contains")
        }
    }

    private var placeholder: String {
        switch kind {
        case .host:       return "x.com"
        case .urlPrefix:  return "youtube.com/shorts"
        case .titleRegex: return String(localized: "PR #", comment: "Placeholder: example text a window title might contain")
        case .bundleId:   return ""
        }
    }

    private var previewLine: String {
        guard let preview else {
            switch kind {
            case .host:       return String(localized: "Covers the whole site.")
            case .urlPrefix:  return String(localized: "Wins over a rule for the whole site.")
            case .titleRegex: return String(localized: "Any app whose window title has this text. Case doesn't matter.")
            case .bundleId:   return String(localized: "Pick one you've used, or any app on this Mac.")
            }
        }
        if preview.visits == 0 { return String(localized: "No matches in the last 7 days yet.") }
        return String(localized: "Matched \(preview.visits) visits in the last 7 days, \(WindowFormat.hm(preview.seconds)) in total.", comment: "Plural on visits: 1 visit / 2 visits")
    }

    private var appPicker: some View {
        Menu {
            ForEach(recentApps) { row in
                Button(row.name) { app = (row.bundleId, row.name) }
            }
            if !recentApps.isEmpty { Divider() }
            Button("Other app…") { chooseApp() }
        } label: {
            HStack(spacing: 8) {
                if let app {
                    WindowItemIcon(name: app.name, bundleId: app.bundleId, host: nil, size: 18)
                    Text(app.name).foregroundStyle(Theme.primaryText)
                } else {
                    Text("Choose an app").foregroundStyle(Theme.secondaryText)
                }
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9)).foregroundStyle(Theme.secondaryText)
            }
            .font(.system(size: 13))
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.windowCard))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
    }

    private func countsAs(_ c: Classification) -> some View {
        let picked = classification == c
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button { classification = c } label: {
            HStack(spacing: 6) {
                Circle().fill(CategoryChip.dot(c)).frame(width: 7, height: 7)
                Text(AppsPageWords.answer(c)).font(.system(size: 13, weight: picked ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(Theme.primaryText)
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .background(shape.fill(picked ? CategoryChip.dot(c).opacity(0.14) : Theme.windowCard))
            .overlay(shape.strokeBorder(picked ? CategoryChip.dot(c) : Theme.hairline, lineWidth: picked ? 2 : 0.5))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url,
              let bundleId = Bundle(url: url)?.bundleIdentifier else { return }
        app = (bundleId, FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""))
    }

    // MARK: - Saving

    private var cleanPattern: String {
        pattern.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isValid: Bool {
        switch kind {
        case .bundleId:   return app != nil
        case .host:       return DailyLimitsEngine.siteTarget(cleanPattern) != nil
        case .urlPrefix:  return Self.prefix(cleanPattern) != nil
        case .titleRegex: return !cleanPattern.isEmpty
        }
    }

    /// "youtube.com/shorts" from what was typed, without the scheme or "www.".
    static func prefix(_ input: String) -> String? {
        var text = input.lowercased()
        if let range = text.range(of: "://") { text = String(text[range.upperBound...]) }
        if text.hasPrefix("www.") { text = String(text.dropFirst(4)) }
        // Rules look at the path; "?v=abc" would never match.
        if let end = text.firstIndex(where: { $0 == "?" || $0 == "#" }) { text = String(text[..<end]) }
        while text.hasSuffix("/") { text.removeLast() }
        let parts = text.split(separator: "/", maxSplits: 1)
        guard parts.count == 2, parts[0].contains("."), !parts[1].isEmpty, !text.contains(" ") else { return nil }
        return text
    }

    private func save() {
        guard isValid else { return }
        let pattern: String, name: String
        switch kind {
        case .bundleId:
            guard let app else { return }
            (pattern, name) = (app.bundleId, app.name)
        case .host:
            guard let host = DailyLimitsEngine.siteTarget(cleanPattern) else { return }
            (pattern, name) = (host, host)
        case .urlPrefix:
            guard let prefix = Self.prefix(cleanPattern) else { return }
            (pattern, name) = (prefix, prefix)
        case .titleRegex:
            (pattern, name) = (TitleRule.pattern(containing: cleanPattern), cleanPattern)
        }
        guard let undo = appState.classifier.sort(pattern, kind, as: classification) else {
            problem = String(localized: "Strict keeps blocked apps and sites blocked until this session ends.")
            return
        }
        if canLimit, withLimit, limitAllowed {
            _ = appState.limits.addLimit(target: pattern, isSite: kind == .host, name: name, minutes: limitMinutes)
        }
        onSaved(Saved(pattern: pattern, kind: kind, name: name, classification: classification, undo: undo))
        dismiss()
    }
}
