import SwiftUI

/// One app or site, beside the list: what it is to the user, what it does to
/// their days, and what else can be set for it. Asked about, it's the same
/// thing with the question on top and the next ones below.
struct AppsDetail: View {
    @Bindable var appState: AppState
    @Bindable var model: AppsPageModel
    let item: AppsItem
    let isAsked: Bool
    let known: RidgeKnown?
    let clock: (TimeInterval) -> String
    let newRule: (NewRuleDraft) -> Void

    private var isLocked: Bool { appState.isStrictLocked && item.row.classification == .distraction }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            // The answers stay where they are from one app to the next; what's
            // said about it comes under them.
            if item.perVideo { PerVideoPill(height: 40) } else {
                AppsChoices(name: item.name, current: isAsked || item.source == .none ? nil : item.row.classification,
                            guess: guess, isLocked: isLocked) { model.sort(item, as: $0, appState) }
                if let guess = item.suggestion, item.source == .none { SmartReasonLine(lead: AppsCategoryWords.looksLike(guess.suggested), reason: guess.reason) }
            }
            if let facts { Text(facts).font(.system(size: 14)).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true) }
            if isAsked { asking } else { settings }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            AppGlyph(kind: item.isSite ? .generic : AppGlyph.kind(forBundleId: item.row.bundleId, name: item.name),
                     bundleId: item.isSite ? nil : item.row.bundleId, host: item.row.host, size: 44)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(isAsked ? String(localized: "Is \(item.name) work?", comment: "An app or a site") : item.name)
                    .font(.system(size: 20, weight: .bold)).kerning(-0.3).foregroundStyle(Theme.primaryText)
                    .lineLimit(2).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(AppsPageWords.used(item, range: model.range)).font(.system(size: 13).monospacedDigit()).foregroundStyle(Theme.secondaryText)
            }
            Spacer(minLength: 0)
            if isAsked {
                Text("\(model.progress.now) of \(model.progress.of)", comment: "The second of six apps to sort: 2 of 6")
                    .font(.system(size: 13, weight: .medium).monospacedDigit()).foregroundStyle(Theme.secondaryText).padding(.top, 3)
            } else {
                Button { model.picked = nil } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.secondaryText)
                        .frame(width: 28, height: 28).background(Circle().fill(Theme.control)).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
        }
    }

    private var facts: String? {
        AppsPageWords.facts(ended: known?.ended(by: item.id), mostly: model.lately?.mostly(item.id), clock: clock)
    }

    /// Outlined on the buttons: a guess that's waiting, or FocusGuard's own to check.
    private var guess: Classification? {
        guard isAsked else { return nil }
        return item.source == .none ? item.suggestion?.suggested : item.row.classification
    }

    // MARK: Asked

    @ViewBuilder private var asking: some View {
        // Side by side, or one under the other where the words are longer.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                skip
                depends
                Spacer(minLength: 0)
                undoLast
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    skip
                    Spacer(minLength: 0)
                    undoLast
                }
                depends
            }
        }
        .padding(.horizontal, -10)
        if FeatureFlags.smartCategories, Entitlements.shared.isUnlocked(.smartCategories), !appState.smartCategories.isModelAvailable {
            Text("Smart suggestions: \(OnDeviceAI.unavailableNote).").font(.system(size: 12)).foregroundStyle(Theme.tertiaryText)
        }
        let next = Array(model.left.dropFirst())
        if !next.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Next").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.primaryText)
                HStack(spacing: 8) {
                    ForEach(next.prefix(8)) { item in
                        Button { model.picked = .item(item.id) } label: {
                            AppGlyph(kind: item.isSite ? .generic : AppGlyph.kind(forBundleId: item.row.bundleId, name: item.name),
                                     bundleId: item.isSite ? nil : item.row.bundleId, host: item.row.host, size: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(item.name)
                        .accessibilityLabel(item.name)
                    }
                    if next.count > 8 { Text(verbatim: "+\(next.count - 8)").font(.system(size: 13, weight: .medium).monospacedDigit()).foregroundStyle(Theme.secondaryText) }
                }
            }
            .padding(.top, 4)
        }
    }

    private var skip: some View {
        DayPill(title: String(localized: "Skip"), quiet: true) { model.skip(item) }.help("Or press space")
    }

    private var depends: some View {
        DayPill(title: String(localized: "It depends on the window…", comment: "Button: this app is work in some windows and not in others"), quiet: true) {
            newRule(item.isSite ? NewRuleDraft(partOf: item) : NewRuleDraft(titles: ""))
        }
    }

    @ViewBuilder private var undoLast: some View {
        if model.canUndo {
            DayPill(title: String(localized: "Undo last"), quiet: true) { model.takeBack(appState) }.help("Or press ⌘Z")
        }
    }

    // MARK: Picked

    @ViewBuilder private var settings: some View {
        source
        if FeatureFlags.smartCategories, item.row.host.map({ Classifier.host($0, matches: YouTubeVideos.host) }) == true {
            YouTubePerVideoSection(appState: appState, item: item) { Task { await model.load(appState) } }
        }
        Rectangle().fill(Theme.hairline).frame(height: 0.5)
        DailyLimitEditor(appState: appState, target: item.target, isSite: item.isSite, name: item.name)
        Rectangle().fill(Theme.hairline).frame(height: 0.5)
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(item.isSite ? "Part of the site" : "Only some windows").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.primaryText)
                Text(partOfIt)
                    .font(.system(size: 11)).foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button("Add a rule") { newRule(item.isSite ? NewRuleDraft(partOf: item) : NewRuleDraft(titles: "")) }.buttonStyle(.capsule(.secondary, height: 26))
        }
    }

    private var partOfIt: String {
        guard item.isSite else { return String(localized: "Sort windows by the words in their titles, in any app.") }
        return Classifier.host(item.target, matches: YouTubeVideos.host) ? String(localized: "Sort one part on its own, like \(item.target)/shorts.")
            : String(localized: "Sort one part on its own, by its address.")
    }

    private var source: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if let record = item.suggestion, item.source == .smart, item.widerRule == nil {
                SmartReasonLine(lead: String(localized: "Sorted for you."), reason: record.reason)
            } else {
                Text(AppsPageWords.source(item, narrower: model.hasNarrowerRule(item))).font(.system(size: 13)).foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if let whole = item.widerRule {
                Button("Show it") { model.picked = .item(whole) }.buttonStyle(.textLink)
            } else if item.source == .smart {
                Button("Undo") { model.refuseSmart(item, appState) }.buttonStyle(.textLink)
            } else if item.source == .user, !item.perVideo, item.ruleKind == .host || item.ruleKind == .bundleId {
                Button(String(localized: "Forget", comment: "Button: forget what the user said about an app or a site")) { model.forget(item, appState) }
                    .buttonStyle(.textLink)
                    .accessibilityLabel("Forget \(item.name)")
            }
        }
        .disabled(isLocked)
    }
}

/// Work, neither or a distraction, as three buttons with their keys.
struct AppsChoices: View {
    let name: String
    /// Filled. Nil: nothing said yet.
    let current: Classification?
    /// Outlined: what it looks like.
    var guess: Classification?
    var isLocked = false
    /// Beside the menu.
    var isCompact = false
    /// 1, 2 and 3 answer too, where that's so.
    var hasKeys = true
    let pick: (Classification) -> Void

    var body: some View {
        HStack(spacing: isCompact ? 6 : 8) {
            ForEach(Array(AppsSlots.order.enumerated()), id: \.element) { index, c in
                let on = c == current, shape = RoundedRectangle(cornerRadius: isCompact ? 13 : 16, style: .continuous)
                Button { if !on { pick(c) } } label: {
                    VStack(spacing: 2) {
                        Text(isCompact ? AppsPageWords.short(c) : AppsPageWords.answer(c)).font(.system(size: isCompact ? 13 : 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                        if hasKeys { Text(verbatim: "\(index + 1)").font(.system(size: 11, weight: .medium).monospacedDigit()).opacity(0.75) }
                    }
                    .foregroundStyle(on ? CategoryControl.ink(c) : Theme.primaryText)
                    .padding(.horizontal, isCompact ? 5 : 8)
                    .frame(maxWidth: .infinity)
                    .frame(height: !hasKeys ? 34 : isCompact ? 46 : 56)
                    .background(shape.fill(on ? CategoryControl.fill(c) : Theme.control))
                    .overlay(shape.strokeBorder(guess == c && !on ? Theme.focus : .clear, lineWidth: 2))
                    .contentShape(shape)
                }
                .buttonStyle(.plain)
                .disabled(isLocked && !on)
                .opacity(isLocked && !on ? 0.5 : 1)
                .accessibilityLabel(AppsPageWords.answer(c))
                .accessibilityHint(hasKeys ? String(localized: "Key \(String(index + 1))") : "")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .help(isLocked ? "Strict keeps it distracting until the session ends" : "")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("What \(name) is to you")
    }
}

/// A rule about part of a site, or about words in window titles.
struct AppsRuleDetail: View {
    @Bindable var appState: AppState
    @Bindable var model: AppsPageModel
    let rule: RuleItem
    @State private var preview: RuleMatchPreview.Result?

    private var isLocked: Bool { appState.isStrictLocked && rule.classification == .distraction }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(rule.title).font(.system(size: 20, weight: .bold)).kerning(-0.3).foregroundStyle(Theme.primaryText)
                        .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    Text(AppsPageWords.note(rule)).font(.system(size: 13)).foregroundStyle(Theme.secondaryText)
                }
                Spacer(minLength: 0)
                Button { model.picked = nil } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.secondaryText)
                        .frame(width: 28, height: 28).background(Circle().fill(Theme.control)).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            AppsChoices(name: rule.title, current: rule.classification, isLocked: isLocked) { model.change(rule, to: $0, appState) }
            Text(matched).font(.system(size: 13)).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
            if rule.source != .builtIn {
                DayPill(title: String(localized: "Delete rule")) { model.remove(rule, appState) }.disabled(isLocked)
            }
        }
        .task(id: rule.pattern) {
            preview = RuleMatchPreview.preview(kind: rule.kind, pattern: rule.kind == .titleRegex ? TitleRule.readable(rule.pattern) : rule.pattern,
                                               context: appState.container.mainContext)
        }
    }

    private var matched: String {
        guard let preview, preview.visits > 0 else { return String(localized: "No matches in the last 7 days yet.") }
        return String(localized: "Matched \(preview.visits) visits in the last 7 days, \(WindowFormat.hm(preview.seconds)) in total.", comment: "Plural on visits: 1 visit / 2 visits")
    }
}

/// Nothing left worth asking about, and what can still be gone through.
struct AppsAllSorted: View {
    @Bindable var model: AppsPageModel

    var body: some View {
        let queue = model.queue
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: model.skippedCount == 0 ? "checkmark.circle.fill" : "arrow.uturn.right.circle.fill").font(.system(size: 22)).foregroundStyle(Theme.focus).accessibilityHidden(true)
                DayTitle(Self.title(model))
            }
            Text(Self.text(model))
                .font(.system(size: 14)).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                if model.skippedCount > 0 {
                    DayPill(title: String(localized: "Go through them again"), strong: true) { model.start(model.pass) }
                }
                if !queue.guesses.isEmpty, model.pass != .guesses {
                    DayPill(title: String(localized: "Go through its guesses (\(queue.guesses.count))", comment: "How many apps and sites it has a guess about")) { model.start(.guesses) }
                }
                if !queue.small.isEmpty, model.pass != .small {
                    DayPill(title: String(localized: "Sort those \(queue.small.count) too", comment: "Plural on the number of apps and sites")) { model.start(.small) }
                }
                if !queue.check.isEmpty, model.pass != .check {
                    DayPill(title: String(localized: "Check the \(queue.check.count) sorted for you", comment: "Plural on the number of apps and sites")) { model.start(.check) }
                }
            }
            .padding(.top, 4)
            if !model.items.isEmpty {
                Text("Click any app or site to change it or to give it a daily limit.")
                    .font(.system(size: 13)).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
        }
    }

    static func text(_ model: AppsPageModel) -> String {
        if model.items.isEmpty { return String(localized: "Apps and sites show up here as you use them.") }
        return model.skippedCount == 0 ? AppsPageWords.rest(model.queue) : String(localized: "They count as they did until you say.")
    }

    static func title(_ model: AppsPageModel) -> String {
        if model.skippedCount > 0 { return String(localized: "You skipped \(model.skippedCount)", comment: "Plural on the number of apps and sites") }
        return model.items.isEmpty ? String(localized: "Nothing to sort yet") : String(localized: "All sorted")
    }
}
