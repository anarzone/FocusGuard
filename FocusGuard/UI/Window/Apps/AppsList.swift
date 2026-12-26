import SwiftUI

/// Every app and site used, or every rule, each with what it counts as in one
/// of three columns. The columns' titles count them, and show only theirs.
struct AppsList: View {
    @Bindable var appState: AppState
    @Bindable var model: AppsPageModel
    @Binding var mode: AppsMode
    @Binding var search: String
    @Binding var filter: Classification?
    let pointer: AppsPointer
    let newRule: (NewRuleDraft) -> Void
    var focus: FocusState<AppsPage.Field?>.Binding
    /// A column's width.
    let slot: CGFloat

    private var smart: SmartCategories? { AppsSitesPage.smart(appState) }
    private var words: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            top
            if mode != .rules, let smart, smart.isOn, let banner = smart.banner {
                SmartBannerBar(banner: banner, onReview: {
                    // Those it asks about may not have been used today.
                    if model.range == .today { Task { await model.show(.week, appState) } }
                    model.start(.worth)
                }, onClose: smart.closeBanner)
            }
            ScrollView {
                // The titles scroll along, pinned: outside, a scroll bar would
                // push the columns out from under them.
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                    Section {
                        if mode == .rules { ruleRows } else { itemRows }
                    } header: {
                        columns.background(Theme.windowBackground)
                    }
                }
                .padding(.bottom, 64)
            }
            .scrollIndicators(.automatic)
            // The rows' own padding hangs out, so their text lines up with the title.
            .padding(.horizontal, -10)
        }
    }

    // MARK: Over the list

    private var top: some View {
        HStack(spacing: 8) {
            WindowSwitch(options: [(AppsMode.used, String(localized: "Used", comment: "Tab: the apps and sites that were used")),
                                   (.rules, String(localized: "Rules", comment: "Tab: every rule about apps and sites"))],
                         selection: $mode, label: String(localized: "View", comment: "Noun, the name of the switch between Used and Rules"))
                .fixedSize()
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Theme.secondaryText)
                TextField("Search, or add a site", text: $search)
                    .textFieldStyle(.plain).font(.system(size: 13))
                    .focused(focus, equals: .search)
                    .onKeyPress(.escape) {
                        search = ""
                        focus.wrappedValue = .page
                        return .handled
                    }
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(Theme.tertiaryText) }
                        .buttonStyle(.plain).accessibilityLabel("Clear the search")
                }
            }
            .padding(.horizontal, 12).frame(height: 32)
            .background(Capsule().fill(Theme.control))
            DayPill(title: String(localized: "Add a rule…")) { newRule(NewRuleDraft()) }
        }
    }

    private static let last: CGFloat = 52

    private var columns: some View {
        let list = mode == .rules ? model.rules.map(\.classification) : model.items.map(\.row.classification)
        return HStack(spacing: 0) {
            header(nil, mode == .rules ? String(localized: "All \(list.count) rules") : String(localized: "All \(list.count)", comment: "Filter chip with how many items it shows"))
            Spacer(minLength: 8)
            ForEach(AppsSlots.order, id: \.self) { c in
                header(c, "\(AppsPageWords.short(c)) \(list.filter { $0 == c }.count)").frame(width: slot)
            }
            Color.clear.frame(width: Self.last, height: 1)
        }
        .padding(.horizontal, 4)
        .frame(height: 34)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 0.5).padding(.horizontal, 10) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Filter")
    }

    private func header(_ c: Classification?, _ title: String) -> some View {
        let on = filter == c
        return Button { filter = on ? nil : c } label: {
            Text(title).font(.system(size: slot < 90 ? 11 : 12, weight: on ? .bold : .medium).monospacedDigit())
                .foregroundStyle(on ? Theme.primaryText : Theme.secondaryText)
                .lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 6).frame(height: 24)
                .background(Capsule().fill(on && c != nil ? Theme.control : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: What was used

    private var shownItems: [AppsItem] {
        model.items.filter { (filter == nil || $0.row.classification == filter) && (words.isEmpty || $0.name.localizedCaseInsensitiveContains(words)) }
    }

    @ViewBuilder private var itemRows: some View {
        let shown = shownItems
        if shown.isEmpty, words.isEmpty, model.hasLoaded {
            nothing(filter == nil ? model.range.nothingTracked : String(localized: "Nothing here."))
        }
        ForEach(shown) { item in
            AppsRow(name: item.name, bundleId: item.row.bundleId, host: item.row.host, note: AppsPageWords.note(item), isSmart: item.isSmart,
                    time: DayPanelWords.duration(item.row.seconds), last: limit(item), current: item.row.classification, isSaid: item.source != .none, perVideo: item.perVideo,
                    isLocked: appState.isStrictLocked && item.row.classification == .distraction,
                    isPicked: model.picked == .item(item.id) || (model.picked == nil && model.asked?.id == item.id),
                    slot: slot, lastWidth: Self.last,
                    hover: { $0 ? pointer.entered(item.id) : pointer.left(item.id) },
                    pick: {
                        model.picked = .item(item.id)
                        focus.wrappedValue = .page
                    }, sort: { model.sort(item, as: $0, appState) })
        }
        if !words.isEmpty { adding(isKnown: shown.contains { $0.row.host == site }) }
    }

    private func limit(_ item: AppsItem) -> String? {
        appState.limits.statuses.first { $0.isSite == item.isSite && $0.target == item.target }.map(Self.limit)
    }
    private static func limit(_ status: LimitStatus) -> String {
        status.isPaused ? String(localized: "Paused") : String(localized: "\(status.minutes) min", comment: "Compact minutes")
    }

    /// The host in what was typed, when that's an address.
    private var site: String? { words.contains(" ") ? nil : DailyLimitsEngine.siteTarget(words) }

    /// What was typed isn't in the list: add it from here.
    @ViewBuilder private func adding(isKnown: Bool) -> some View {
        if let site, !isKnown, !words.contains("/") {
            VStack(alignment: .leading, spacing: 8) {
                Text("What is \(site) to you?", comment: "A site").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.primaryText)
                HStack(spacing: 8) {
                    ForEach(AppsSlots.order, id: \.self) { c in
                        DayPill(title: AppsPageWords.answer(c)) {
                            model.add(site: site, as: c, appState)
                            search = ""
                            focus.wrappedValue = .page
                        }
                    }
                }
            }
            .padding(10)
        } else if shownItems.isEmpty, mode != .rules {
            HStack(spacing: 10) {
                Text("Nothing matches.").font(.system(size: 13)).foregroundStyle(Theme.secondaryText)
                DayPill(title: String(localized: "Make a rule for “\(words)”…", comment: "What the user searched for")) { newRule(NewRuleDraft(typed: words)) }
            }
            .padding(10)
        }
    }

    private func nothing(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(Theme.secondaryText).padding(10)
    }

    // MARK: The rules

    @ViewBuilder private var ruleRows: some View {
        let shown = model.rules.filter {
            (filter == nil || $0.classification == filter)
                && (words.isEmpty || $0.title.localizedCaseInsensitiveContains(words) || $0.pattern.localizedCaseInsensitiveContains(words))
        }
        group(String(localized: "Yours", comment: "Heading: the rules the user made"), shown.filter { $0.source == .user },
              empty: words.isEmpty && filter == nil ? String(localized: "None yet. Say what an app or a site is to you, and it's kept here.") : nil)
        group(String(localized: "Sorted for you"), shown.filter { $0.source == .smart }, empty: nil)
        group(String(localized: "Built in", comment: "Heading: the rules FocusGuard comes with"), shown.filter { $0.source == .builtIn }, empty: nil)
        if shown.isEmpty, !words.isEmpty { adding(isKnown: false) }
        if shown.isEmpty, words.isEmpty, filter != nil { nothing(String(localized: "Nothing here.")) }
    }

    @ViewBuilder private func group(_ title: String, _ rules: [RuleItem], empty: String?) -> some View {
        if !rules.isEmpty || empty != nil {
            Text(title).font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.primaryText)
                .padding(.horizontal, 10).padding(.top, 14).padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
        }
        if rules.isEmpty, let empty { nothing(empty) }
        ForEach(rules) { rule in
            let isWhole = rule.kind == .host || rule.kind == .bundleId, isLocked = appState.isStrictLocked && rule.classification == .distraction
            AppsRow(name: rule.title, bundleId: rule.kind == .bundleId ? rule.pattern : nil, host: rule.host, note: AppsPageWords.note(rule), isTitle: rule.kind == .titleRegex,
                    time: nil, last: rule.limitMinutes.map { String(localized: "\($0) min", comment: "Compact minutes") },
                    current: rule.classification, isLocked: isLocked,
                    isPicked: isWhole ? model.picked == .item(rule.pattern) : model.picked == .rule(rule.id),
                    slot: slot, lastWidth: Self.last,
                    remove: rule.source == .builtIn ? nil : { remove(rule) },
                    hover: { inside in
                        guard isWhole else { return }
                        inside ? pointer.entered(rule.pattern) : pointer.left(rule.pattern)
                    }, pick: {
                        model.picked = isWhole ? .item(rule.pattern) : .rule(rule.id)
                        focus.wrappedValue = .page
                    }, sort: { model.change(rule, to: $0, appState) })
        }
    }

    private func remove(_ rule: RuleItem) {
        // Smart categories remember that it was taken back, and don't try again.
        if rule.source == .smart, let item = model.item(rule.pattern), item.suggestion != nil { model.refuseSmart(item, appState) } else { model.remove(rule, appState) }
    }
}

extension RuleItem {
    /// The site it's about, for its icon.
    var host: String? {
        switch kind {
        case .host:      return pattern
        case .urlPrefix: return pattern.split(separator: "/").first.map(String.init)
        default:         return nil
        }
    }
}

// MARK: - A row

private struct AppsRow: View {
    let name: String
    let bundleId: String?
    let host: String?
    let note: String
    var isSmart = false
    var isTitle = false
    let time: String?
    /// A daily limit, when there is one.
    let last: String?
    let current: Classification
    var isSaid = true
    var perVideo = false
    var isLocked = false
    let isPicked: Bool
    let slot: CGFloat
    let lastWidth: CGFloat
    var remove: (() -> Void)?
    let hover: (Bool) -> Void
    let pick: () -> Void
    let sort: (Classification) -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 0) {
            Button(action: pick) {
                HStack(spacing: 10) {
                    if isTitle {
                        Image(systemName: "text.magnifyingglass").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.secondaryText).frame(width: 24, height: 24)
                    } else {
                        AppGlyph(kind: host == nil ? AppGlyph.kind(forBundleId: bundleId ?? "", name: name) : .generic, bundleId: host == nil ? bundleId : nil, host: host, size: 24)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 8) {
                            Text(name).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                            if let time { Text(time).monospacedDigit().lineLimit(1).fixedSize() }
                        }
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.primaryText)
                        HStack(spacing: 4) {
                            if isSmart { Image(systemName: "sparkle").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.focus) }
                            Text(note).font(.system(size: 12)).foregroundStyle(Theme.secondaryText).lineLimit(1).truncationMode(.tail)
                        }
                    }
                }
                .padding(.trailing, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(note)
            .accessibilityLabel(time.map { "\(name), \($0)" } ?? name)
            .accessibilityValue(note)
            .accessibilityAddTraits(isPicked ? .isSelected : [])
            Group {
                if perVideo { PerVideoPill() } else {
                    AppsSlots(name: name, current: current, isSaid: isSaid, isLocked: isLocked, showsAll: isHovered || isPicked, slot: slot, sort: sort)
                }
            }
            .frame(width: slot * 3)
            ZStack { end }.frame(width: lastWidth, height: 26)
        }
        .padding(.leading, 10)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(isPicked ? Theme.control : isHovered ? Theme.rowHover : .clear))
        .onHover {
            isHovered = $0
            hover($0)
        }
        .accessibilityElement(children: .contain)
    }

    /// The limit, or a way to delete the rule while the pointer is on it.
    @ViewBuilder private var end: some View {
        if let remove, isHovered || last == nil {
            Button(action: remove) {
                Image(systemName: "trash").font(.system(size: 12)).foregroundStyle(isHovered ? Theme.secondaryText : .clear)
                    .frame(width: 30, height: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isLocked)
            .help(isLocked ? "Strict keeps blocked rules until the session ends" : "Delete rule")
            .accessibilityLabel("Delete rule \(name)")
        } else if let last {
            Text(last).font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.secondaryText).lineLimit(1).minimumScaleFactor(0.8)
                .help("Daily limit")
                .accessibilityLabel("Daily limit: \(last)")
        }
    }
}

/// Work, Neither, Distraction: what it is stands in its own column, so the
/// list can be read down. The other two show with the pointer on the row.
struct AppsSlots: View {
    static let order: [Classification] = [.focus, .neutral, .distraction]

    let name: String
    let current: Classification
    /// Nobody has said what it is yet: outlined, and clicked it's said.
    var isSaid = true
    /// Strict keeps a blocked app blocked until the session ends.
    var isLocked = false
    let showsAll: Bool
    let slot: CGFloat
    let sort: (Classification) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Self.order, id: \.self) { c in
                let on = c == current
                Button { if !on || !isSaid { sort(c) } } label: {
                    Text(AppsPageWords.short(c))
                        .font(.system(size: 12, weight: on ? .bold : .medium))
                        .foregroundStyle(on ? (isSaid ? CategoryControl.ink(c) : Theme.primaryText) : showsAll ? Theme.secondaryText : .clear)
                        .lineLimit(1).minimumScaleFactor(0.75)
                        .padding(.horizontal, 6)
                        .frame(width: slot - 4, height: 26)
                        .background(Capsule().fill(on && isSaid ? CategoryControl.fill(c) : showsAll && !isLocked && !on ? Theme.control : .clear))
                        .overlay(Capsule().strokeBorder(on && !isSaid ? CategoryChip.dot(c) : .clear, lineWidth: 1.5))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isLocked && !on)
                .frame(width: slot)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .help(isLocked ? "Strict keeps it distracting until the session ends" : "")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(name) counts as")
    }
}
