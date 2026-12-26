import AppKit
import SwiftUI

/// Apps & sites beside the menu: the next one to sort or the one picked, then
/// everything used today in the page's three columns. The one looked at lights
/// up in the day's picture next to it. What smart categories did is behind the
/// sparkles.
struct AppsMenuPane: View {
    @Bindable var appState: AppState
    @Bindable var model: AppsPageModel
    let pointer: AppsPointer
    let onOpenMain: (MainTab) -> Void
    let dismiss: () -> Void
    let close: () -> Void
    var entitlements: Entitlements = .shared

    @State private var showsSmart = false
    @State private var search = ""
    @State private var filter: Classification?
    /// The card's, kept when the last one is answered: the list under it
    /// mustn't move while they're still clicking.
    @State private var cardHeight: CGFloat?
    @FocusState private var isSearching: Bool
    @AppStorage(WindowDefaultsKey.appsSorted, store: UITestMode.defaults) private var appsSorted = false
    @Environment(\.isOnScreen) private var isOnScreen

    private var smart: SmartCategories { appState.smartCategories }
    private var words: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// What the list may take: the card over it and the search under it stay
    /// in view on a small screen too.
    private var listHeight: CGFloat { max(130, min(276, (NSScreen.main?.visibleFrame.height ?? 800) - 480)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsSmart {
                AppsMenuSmart(appState: appState, model: model, back: { showsSmart = false }, pick: { key in
                    model.picked = .item(key)
                    showsSmart = false
                }, close: close)
            } else {
                header
                if let banner = appState.smartShown.flatMap({ $0.isOn ? $0.banner : nil }) { news(banner) }
                card
                list
                bottom
            }
        }
        .background { keys }
        .background(KeyWindowRequester())
        .task { model.start(.worth) }
        .onChange(of: OnScreen.shared.menuShownAt) { model.reopened() }
        // What's typed is looked for everywhere, not in one column.
        .onChange(of: words.isEmpty) { if !words.isEmpty { filter = nil } }
        .onReceive(NotificationCenter.default.publisher(for: .activityTotalsChanged)) { _ in model.totalsChanged(appState) }
        .repeating(every: .seconds(20), while: isOnScreen, id: 0) { await model.load(appState) }
        .onChange(of: model.hasAnswered) { if model.hasAnswered { appsSorted = true } }
        // Something was changed with a click: the keys are the card's again.
        .onChange(of: model.toast) { if model.toast != nil { isSearching = false } }
    }

    private var header: some View {
        PaneTitle(title: String(localized: "Apps & sites"), close: close) {
            if FeatureFlags.smartCategories {
                let waiting = appState.smartShown?.needsYou.count ?? 0
                HStack(spacing: 5) {
                    if waiting > 0 {
                        Text(waiting, format: .number).font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(Theme.secondaryText)
                            .help("Guesses that wait for your yes").accessibilityLabel("Guesses that wait for your yes: \(waiting)")
                    }
                    RoundIconButton(systemImage: "sparkles", label: String(localized: "Smart suggestions")) { showsSmart = true }
                }
            }
        }
    }

    /// "Sorted 19 of 21 new apps and sites", until it's been seen.
    private func news(_ banner: SmartBanner) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "sparkles").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.focus).accessibilityHidden(true)
            Text(banner.text).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.primaryText).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(String(localized: "See", comment: "Button: show what was sorted")) {
                smart.closeBanner()
                showsSmart = true
            }
            .buttonStyle(.textLink)
            Button(action: smart.closeBanner) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.secondaryText).frame(width: 18, height: 18).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, 2)
    }

    // MARK: - The one it's about

    @ViewBuilder private var card: some View {
        if let looked = model.looked {
            AppsMenuCard(appState: appState, model: model, item: looked, isAsked: model.isAsking, known: appState.day?.known, open: { show(looked) })
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardHeight = $0 }
        } else if model.hasLoaded {
            allSorted
        }
    }

    private var allSorted: some View {
        let queue = model.queue
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: model.skippedCount == 0 ? "checkmark.circle.fill" : "arrow.uturn.right.circle.fill")
                    .font(.system(size: 17)).foregroundStyle(Theme.focus).accessibilityHidden(true)
                Text(AppsAllSorted.title(model)).font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.primaryText).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if model.canUndo, model.toast == nil { undoLast }
            }
            Text(AppsAllSorted.text(model)).font(.system(size: 12)).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
            if model.skippedCount > 0 { again(String(localized: "Go through them again"), model.pass) }
            if !queue.guesses.isEmpty, model.pass != .guesses {
                again(String(localized: "Go through its guesses (\(queue.guesses.count))", comment: "How many apps and sites it has a guess about"), .guesses)
            }
            if !queue.small.isEmpty, model.pass != .small {
                again(String(localized: "Sort those \(queue.small.count) too", comment: "Plural on the number of apps and sites"), .small)
            }
        }
        .appsMenuCard(height: cardHeight)
    }

    private func again(_ title: String, _ pass: AppsQueue.Pass) -> some View {
        Button(title) { model.start(pass) }.buttonStyle(.textLink)
    }

    private var undoLast: some View {
        Button("Undo last") { model.takeBack(appState) }.buttonStyle(.textLink).help("Or press ⌘Z")
    }

    /// The window has the rest: a daily limit, rules, other ranges.
    private func show(_ item: AppsItem) {
        dismiss()
        onOpenMain(.apps)
        // A window just made listens a moment later.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { NotificationCenter.default.post(name: .showInApps, object: item) }
    }

    // MARK: - Today

    private var shown: [AppsItem] {
        model.items.filter { (filter == nil || $0.row.classification == filter) && (words.isEmpty || $0.name.localizedCaseInsensitiveContains(words)) }
    }

    private var list: some View {
        let shown = shown, widths = Self.widths
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                title(nil, String(localized: "Today", comment: "Heading over the apps used today"), of: model.items.count)
                Spacer(minLength: 4)
                ForEach(Array(AppsSlots.order.enumerated()), id: \.element) { index, c in
                    title(c, AppsPageWords.short(c), of: model.items.filter { $0.row.classification == c }.count).frame(width: widths[index])
                }
            }
            .frame(height: 26)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 0.5) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Filter")
            if shown.isEmpty {
                nothing.frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) { ForEach(shown) { item in row(item, widths) } }
                }
                .scrollIndicators(.automatic)
                .frame(height: min(CGFloat(shown.count) * AppsMenuRow.height, listHeight))
            }
        }
        // The rows' own padding hangs out, so their text lines up with the rest.
        .padding(.horizontal, -6)
    }

    private func row(_ item: AppsItem, _ widths: [CGFloat]) -> some View {
        AppsMenuRow(item: item, isLocked: appState.isStrictLocked && item.row.classification == .distraction, isLooked: model.looked?.id == item.id, widths: widths,
                    hover: { $0 ? pointer.entered(item.id) : pointer.left(item.id) },
                    pick: {
                        model.picked = .item(item.id)
                        isSearching = false
                    }, sort: { model.sort(item, as: $0, appState) })
    }

    /// As wide as the words are, in whichever language.
    private static let widths: [CGFloat] = AppsSlots.order.map { c in
        let word = AppsPageWords.short(c) as NSString
        return ceil(word.size(withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .bold)]).width) + 12
    }

    private func title(_ c: Classification?, _ words: String, of count: Int) -> some View {
        let on = filter == c
        return Button { filter = on ? nil : c } label: {
            Text(verbatim: "\(words) \(count)").font(.system(size: 11, weight: on ? .bold : .medium).monospacedDigit())
                .foregroundStyle(on ? Theme.primaryText : Theme.secondaryText)
                .lineLimit(1).minimumScaleFactor(0.75)
                .padding(.horizontal, c == nil ? 6 : 1).frame(height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// What they said about an address before, though it wasn't used today.
    private func said(_ address: (pattern: String, kind: RuleMatchKind)) -> Classification? {
        model.rules.first { $0.kind == address.kind && $0.pattern == address.pattern }?.classification
    }

    @ViewBuilder private var nothing: some View {
        if let address = RuleGuess.address(words) {
            VStack(alignment: .leading, spacing: 6) {
                Text("What is \(address.pattern) to you?", comment: "A site").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                AppsChoices(name: address.pattern, current: said(address), isCompact: true) { add(address, as: $0) }
            }
            .padding(.horizontal, 6).padding(.top, 8)
        } else {
            Text(!words.isEmpty ? String(localized: "Nothing matches. To add a site, type its address, like reddit.com.") : filter != nil ? String(localized: "Nothing here.") : model.hasLoaded ? AppsRange.today.nothingTracked : "")
                .font(.system(size: 12)).foregroundStyle(Theme.secondaryText).padding(.horizontal, 6)
        }
    }

    private func add(_ address: (pattern: String, kind: RuleMatchKind), as c: Classification) {
        model.add(address.pattern, address.kind, as: c, appState)
        search = ""
    }

    // MARK: - Under it

    private var bottom: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Theme.secondaryText)
                TextField("Search, or add a site", text: $search)
                    .textFieldStyle(.plain).font(.system(size: 12))
                    .focused($isSearching)
                    // Return on a site nothing is known about: a distraction, as before.
                    .onSubmit { if shown.isEmpty, let address = RuleGuess.address(words), said(address) == nil { add(address, as: .distraction) } }
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(Theme.tertiaryText) }
                        .buttonStyle(.plain).accessibilityLabel("Clear the search")
                }
            }
            .padding(.horizontal, 11).frame(height: 30)
            .background(Capsule().fill(Theme.control))
            .onTapGesture {
                NSApp.activate(ignoringOtherApps: true)
                isSearching = true
            }
            HStack(spacing: 8) {
                Text(model.toast?.text ?? String(localized: "What you change counts for earlier days too."))
                    .font(.system(size: 11)).foregroundStyle(model.toast == nil ? Theme.secondaryText : Theme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let toast = model.toast, toast.canUndo, model.canUndo {
                    DayPill(title: String(localized: "Undo")) { model.takeBack(appState) }
                }
            }
            // As tall with a button as without: nothing moves under the pointer.
            .frame(minHeight: 32)
            .padding(.horizontal, 2)
        }
    }

    /// ⌘Z is the session goal's while there's something typed in it to undo.
    private static func undoTyping() -> Bool {
        guard let text = NSApp.keyWindow?.firstResponder as? NSTextView, let undo = text.undoManager, undo.canUndo else { return false }
        undo.undo()
        return true
    }

    /// 1, 2 and 3 as on the page, and F, N and D as they were here. A text
    /// field in use has them first.
    private var keys: some View {
        ZStack {
            if !isSearching, !showsSmart {
                ForEach(Array(AppsSlots.order.enumerated()), id: \.element) { index, c in
                    ForEach([Character("\(index + 1)"), ["f", "n", "d"][index]], id: \.self) { key in
                        Button("") { if let looked = model.looked, !looked.perVideo { model.sort(looked, as: c, appState) } }.keyboardShortcut(KeyEquivalent(key), modifiers: [])
                    }
                }
                Button("") { if model.isAsking, let asked = model.asked { model.skip(asked) } }.keyboardShortcut(.space, modifiers: [])
                if model.canUndo { Button("") { if !Self.undoTyping() { model.takeBack(appState) } }.keyboardShortcut("z", modifiers: .command) }
            }
        }
        .opacity(0)
        .accessibilityHidden(true)
    }
}

private extension View {
    func appsMenuCard(height: CGFloat? = nil) -> some View {
        padding(12)
            .frame(maxWidth: .infinity, minHeight: height, alignment: height == nil ? .topLeading : .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.cardBackground))
    }
}

// MARK: - The card

/// "Is Slack work?", or the one picked: how long today, what it does to the
/// day, and the three answers.
private struct AppsMenuCard: View {
    @Bindable var appState: AppState
    @Bindable var model: AppsPageModel
    let item: AppsItem
    let isAsked: Bool
    let known: RidgeKnown?
    let open: () -> Void

    private var isLocked: Bool { appState.isStrictLocked && item.row.classification == .distraction }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                AppGlyph(kind: item.isSite ? .generic : AppGlyph.kind(forBundleId: item.row.bundleId, name: item.name),
                         bundleId: item.isSite ? nil : item.row.bundleId, host: item.row.host, size: 34)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    // The whole name, never cut short: long ones wrap.
                    Text(isAsked ? String(localized: "Is \(item.name) work?", comment: "An app or a site") : item.name)
                        .font(.system(size: 15, weight: .bold)).kerning(-0.2).foregroundStyle(Theme.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text(AppsPageWords.today(item)).font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.secondaryText)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
                if !isAsked {
                    RoundIconButton(systemImage: "xmark", label: String(localized: "Back to sorting", comment: "Button: stop looking at one app")) { model.picked = nil }
                }
            }
            if item.perVideo { PerVideoPill(height: 46) } else {
                AppsChoices(name: item.name, current: isAsked || item.source == .none ? nil : item.row.classification,
                            guess: isAsked ? (item.source == .none ? item.suggestion?.suggested : item.row.classification) : nil,
                            isLocked: isLocked, isCompact: true) { model.sort(item, as: $0, appState) }
            }
            // Always as tall, however much there is to say: neither the answers
            // nor the list below may move from one app to the next.
            about.frame(height: 46, alignment: .topLeading)
            actions
        }
        .appsMenuCard()
    }

    /// Why it's sorted like that or what it looks like, then what it does to
    /// the day. Three lines; the rest is under the pointer.
    private var about: some View {
        let facts = AppsPageWords.facts(ended: known?.ended(by: item.id), mostly: nil, clock: { _ in "" })
        let lead = item.suggestion.map { item.source == .smart ? String(localized: "Sorted for you.") : AppsCategoryWords.looksLike($0.suggested) }
        let reason = item.suggestion?.reason ?? (isAsked ? nil : AppsPageWords.source(item, narrower: model.hasNarrowerRule(item)))
        let rest = [reason, facts].compactMap { $0 }.map { $0.hasSuffix(".") || $0.hasSuffix("…") ? $0 : $0 + "." }.joined(separator: " ")
        return (Text(lead.map { $0 + " " } ?? "").fontWeight(.semibold).foregroundStyle(Theme.primaryText) + Text(rest))
            .font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
            .lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
            .help([lead, rest].compactMap { $0 }.joined(separator: " "))
    }

    private var actions: some View {
        HStack(spacing: 10) {
            if isAsked {
                link(String(localized: "Skip")) { model.skip(item) }.help("Or press space")
                link(String(localized: "Leave it", comment: "Button: don't sort this app or site")) { model.leave(item, appState) }
                    .help("It stays as it is, and it won't ask again")
                // Right after a change the way back is under the search.
                if model.canUndo, model.toast == nil {
                    link(String(localized: "Undo")) { model.takeBack(appState) }.help("Or press ⌘Z").accessibilityLabel("Undo last")
                }
                Spacer(minLength: 0)
                Text("\(model.progress.now) of \(model.progress.of)", comment: "The second of six apps to sort: 2 of 6")
                    .font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(Theme.secondaryText).fixedSize()
            } else {
                if let whole = item.widerRule {
                    link(String(localized: "Show it")) { model.picked = .item(whole) }
                } else if item.source == .smart {
                    link(String(localized: "Undo")) { model.refuseSmart(item, appState) }.disabled(isLocked)
                } else if item.source == .user, !item.perVideo {
                    link(String(localized: "Forget", comment: "Button: forget what the user said about an app or a site")) { model.forget(item, appState) }.disabled(isLocked)
                }
                Spacer(minLength: 0)
                link(String(localized: "Limit and rules…", comment: "Button: open this app in the window, for a daily limit or a rule"), open)
            }
        }
    }

    private func link(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondaryText).lineLimit(1).fixedSize().frame(height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - A row

/// An app or site with today's time, the part of it in sessions, and what it
/// is in one of three columns.
private struct AppsMenuRow: View {
    static let height: CGFloat = 40
    let item: AppsItem
    let isLocked: Bool
    let isLooked: Bool
    let widths: [CGFloat]
    let hover: (Bool) -> Void
    let pick: () -> Void
    let sort: (Classification) -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 0) {
            Button(action: pick) {
                HStack(spacing: 8) {
                    AppGlyph(kind: item.isSite ? .generic : AppGlyph.kind(forBundleId: item.row.bundleId, name: item.name),
                             bundleId: item.isSite ? nil : item.row.bundleId, host: item.row.host, size: 22)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(item.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.primaryText).lineLimit(1).truncationMode(.middle)
                        // Whole or not at all: "1h 25m" cut to "1h" would be wrong.
                        ViewThatFits(in: .horizontal) {
                            times(inSession: item.row.inSession >= 60, isSmart: item.isSmart)
                            times(inSession: item.row.inSession >= 60, isSmart: false)
                            times(inSession: false, isSmart: item.isSmart)
                            times(inSession: false, isSmart: false)
                        }
                        .font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.secondaryText).lineLimit(1)
                    }
                }
                .padding(.trailing, 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("\(item.name): \(AppsPageWords.today(item))")
            .accessibilityLabel("\(item.name), \(AppsPageWords.today(item))")
            .accessibilityValue(AppsPageWords.note(item))
            .accessibilityAddTraits(isLooked ? .isSelected : [])
            if item.perVideo {
                PerVideoPill(height: 24).frame(width: widths.reduce(0, +))
            } else {
                AppsSlots(name: item.name, current: item.row.classification, isSaid: item.source != .none, isLocked: isLocked, showsAll: isHovered || isLooked,
                          widths: widths, size: 11, sort: sort)
            }
        }
        .padding(.leading, 6)
        .frame(height: Self.height)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(isLooked ? Theme.control : isHovered ? Theme.rowHover : .clear))
        .onHover {
            isHovered = $0
            hover($0)
        }
        .accessibilityElement(children: .contain)
    }

    private func times(inSession: Bool, isSmart: Bool) -> some View {
        HStack(spacing: 3) {
            Text(DayPanelWords.duration(item.row.seconds)).fixedSize()
            if inSession {
                Image(systemName: "timer").font(.system(size: 9, weight: .semibold)).padding(.leading, 3)
                Text(DayPanelWords.duration(item.row.inSession)).fixedSize()
            }
            if isSmart { Image(systemName: "sparkle").font(.system(size: 8, weight: .semibold)).foregroundStyle(Theme.focus).padding(.leading, 2) }
        }
    }
}

// MARK: - Smart categories

/// What smart categories sorted on their own, each to undo, the guesses that
/// wait for a yes, and their two switches.
private struct AppsMenuSmart: View {
    @Bindable var appState: AppState
    @Bindable var model: AppsPageModel
    let back: () -> Void
    let pick: (String) -> Void
    let close: () -> Void
    var entitlements: Entitlements = .shared

    private var smart: SmartCategories { appState.smartCategories }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                RoundIconButton(systemImage: "chevron.left", label: String(localized: "Back"), action: back)
                Text("Smart suggestions").font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                RoundIconButton(systemImage: "xmark", label: String(localized: "Close \(String(localized: "Apps & sites"))"), action: close)
            }
            if !entitlements.isUnlocked(.smartCategories) {
                LockedProRow(feature: .smartCategories, title: String(localized: "Smart categories"),
                             detail: String(localized: "New apps and sites sorted on this Mac from how you use them, each with a reason. You can undo any of it."),
                             systemImage: "sparkles", onTrialStarted: { smart.turnOn() }, onUpgrade: openUpgrade)
            } else if !smart.isModelAvailable {
                SmartUnavailableCard(availability: smart.availability, sortByHand: back)
            } else {
                toggle(String(localized: "Sort new apps for me"), String(localized: "Worked out on this Mac, a few minutes after you first use them."),
                       Binding(get: { smart.isEnabled }, set: { smart.isEnabled = $0 }))
            }
            if entitlements.isUnlocked(.youtubePerVideo) {
                toggle(String(localized: "YouTube video by video"),
                       smart.isModelAvailable ? String(localized: "Talks and tutorials count as focus, the rest as distracting.") : OnDeviceAI.unavailableNote,
                       Binding(get: { smart.perVideo }, set: { on in
                           smart.setPerVideo(on)
                           Task { await model.load(appState) }
                       }))
                    .disabled(!smart.isModelAvailable && !smart.perVideo)
            } else {
                LockedProRow(feature: .youtubePerVideo, title: String(localized: "YouTube video by video"),
                             detail: String(localized: "Each video judged by its title on this Mac: talks and tutorials count as focus, the rest as distracting."),
                             systemImage: "play.rectangle", onTrialStarted: { smart.setPerVideo(true) }, onUpgrade: openUpgrade)
            }
            if entitlements.isUnlocked(.smartCategories), smart.isModelAvailable { did }
            if let toast = model.toast {
                HStack(spacing: 8) {
                    Text(toast.text).font(.system(size: 11)).foregroundStyle(Theme.primaryText).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if toast.canUndo, model.canUndo { DayPill(title: String(localized: "Undo")) { model.takeBack(appState) } }
                }
            }
        }
    }

    @ViewBuilder private var did: some View {
        let sorted = model.sortedForUser(appState), guesses = smart.needsYou.count
        if smart.isWorking {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Sorting new apps and sites…")
            }
            .font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
        }
        if guesses > 0 {
            VStack(alignment: .leading, spacing: 6) {
                Text("It has a guess about \(guesses) more, and isn't sure enough.", comment: "Plural on the number of apps and sites")
                    .font(.system(size: 13)).foregroundStyle(Theme.primaryText).fixedSize(horizontal: false, vertical: true)
                DayPill(title: String(localized: "Go through them")) {
                    model.start(.guesses)
                    back()
                }
            }
        }
        if !sorted.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text("Sorted for you").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.primaryText).accessibilityAddTraits(.isHeader)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) { ForEach(sorted) { item in row(item) } }
                }
                .scrollIndicators(.automatic)
                .frame(height: min(CGFloat(sorted.count) * 54, max(160, min(300, (NSScreen.main?.visibleFrame.height ?? 800) - 420))))
            }
        } else if guesses == 0, !smart.isWorking {
            Text("Nothing new to sort").font(.system(size: 13)).foregroundStyle(Theme.secondaryText)
        }
    }

    private func row(_ item: AppsItem) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Button { pick(item.id) } label: {
                HStack(alignment: .top, spacing: 8) {
                    AppGlyph(kind: item.isSite ? .generic : AppGlyph.kind(forBundleId: item.row.bundleId, name: item.name),
                             bundleId: item.isSite ? nil : item.row.bundleId, host: item.row.host, size: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(item.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.primaryText).lineLimit(1).truncationMode(.middle)
                            Circle().fill(CategoryChip.dot(item.row.classification)).frame(width: 6, height: 6)
                            Text(AppsPageWords.short(item.row.classification)).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.secondaryText).fixedSize()
                        }
                        Text(item.suggestion?.reason ?? "").font(.system(size: 11)).foregroundStyle(Theme.secondaryText).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Change it")
            Button("Undo") { model.refuseSmart(item, appState) }
                .buttonStyle(.textLink)
                .disabled(appState.isStrictLocked && item.row.classification == .distraction)
                .accessibilityLabel("Undo \(item.name)")
        }
        .frame(height: 52, alignment: .top)
    }

    private func toggle(_ title: String, _ detail: String, _ isOn: Binding<Bool>) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.primaryText)
                Text(detail).font(.system(size: 11)).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Toggle(title, isOn: isOn).labelsHidden().toggleStyle(.switch).tint(Theme.focusFill).controlSize(.mini)
        }
    }

    private func openUpgrade() {
        (NSApp.delegate as? AppDelegate)?.openMainWindow(tab: .settings)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            NotificationCenter.default.post(name: .presentWindowSheet, object: WindowSheet.upgrade(.smartCategories))
        }
    }
}
