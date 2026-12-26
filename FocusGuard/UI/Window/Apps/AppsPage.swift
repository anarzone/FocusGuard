import SwiftUI

/// Apps & Sites: the last days with the moments of the app being looked at lit
/// up, every app and site with what it counts as, and beside it the one thing
/// worth saying or changing about the one that's picked.
struct AppsPage: View {
    @Bindable var appState: AppState
    @Bindable var model: AppsPageModel
    @Binding var mode: AppsMode

    @State private var search = ""
    @State private var filter: Classification?
    @State private var pointer = AppsPointer()
    @State private var newRule: NewRuleDraft?
    @State private var risen = 1.0
    @FocusState private var focus: Field?
    enum Field { case page, search }

    @AppStorage(WindowDefaultsKey.appsSorted, store: UITestMode.defaults) private var appsSorted = false
    @Environment(\.isOnScreen) private var isOnScreen
    @ReduceMotion private var reduceMotion

    private var report: RidgeReport? { appState.day }
    private var clock: (TimeInterval) -> String {
        let start = model.lately?.start ?? .now
        return { menuClock(start.addingTimeInterval($0)) }
    }

    /// What's beside the list: the one picked, or the next to sort.
    private var looked: AppsItem? {
        switch model.picked {
        // One without a rule that nothing knows any more: back to sorting.
        case .item(let key): return model.item(key) ?? model.asked
        case .rule:          return nil
        case nil:            return model.asked
        }
    }
    private var isAsked: Bool {
        guard case .item(let key) = model.picked else { return true }
        return model.item(key) == nil
    }
    private var pickedRule: RuleItem? {
        guard case .rule(let id) = model.picked else { return nil }
        return model.rules.first { $0.id == id }
    }

    var body: some View {
        GeometryReader { room in
            let besideWidth = min(430, max(340, room.size.width * 0.34))
            VStack(spacing: 0) {
                AppsBand(appState: appState, model: model, pointer: pointer, looked: looked?.id, risen: risen, clock: clock)
                    .frame(height: min(236, max(200, room.size.height * 0.33)))
                HStack(alignment: .top, spacing: 36) {
                    AppsList(appState: appState, model: model, mode: $mode, search: $search, filter: $filter, pointer: pointer,
                             newRule: { newRule = $0 }, focus: $focus, slot: room.size.width - besideWidth > 700 ? 92 : 78)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    WindowScrollless { beside.padding(.bottom, 24) }
                        .frame(width: besideWidth)
                }
                .padding(.horizontal, 28)
                .padding(.top, 18)
            }
        }
        .background(Theme.windowBackground)
        .overlay(alignment: .bottom) { toast }
        .background { keys }
        .task {
            focus = .page
            rise(from: 0)
            appState.refreshDay()
            await model.load(appState)
        }
        .onReceive(NotificationCenter.default.publisher(for: .activityTotalsChanged)) { _ in model.totalsChanged(appState) }
        .repeating(every: .seconds(60), while: isOnScreen, id: 0) {
            appState.refreshDay()
            await model.load(appState)
        }
        .onChange(of: mode, initial: true) {
            // "Sort now", from the day's page: what's left to sort, and nothing else.
            guard mode == .sort else { return }
            model.start(.worth)
            mode = .used
        }
        .onChange(of: model.hasAnswered) { if model.hasAnswered { appsSorted = true } }
        // Something was changed with a click: the keys go to the page again.
        .onChange(of: model.toast) { if model.toast != nil { focus = .page } }
        .onChange(of: model.lately) { rise(from: 0.9) }
        .sheet(item: $newRule, onDismiss: { focus = .page }) { draft in
            NewRuleSheet(appState: appState, draft: draft) { model.added($0, appState) }
        }
    }

    private func rise(from height: Double) {
        guard !reduceMotion else { return risen = 1 }
        risen = height
        withAnimation(.spring(response: 0.7, dampingFraction: 0.8)) { risen = 1 }
    }

    private func key(_ characters: String) -> KeyPress.Result {
        guard newRule == nil, focus != .search else { return .ignored }
        let picks: [String: Classification] = ["1": .focus, "2": .neutral, "3": .distraction]
        if characters == " " {
            guard model.picked == nil, let asked = model.asked else { return .ignored }
            model.skip(asked)
            return .handled
        }
        guard let c = picks[characters] else { return .ignored }
        if let rule = pickedRule { model.change(rule, to: c, appState) } else if let looked, !looked.perVideo { model.sort(looked, as: c, appState) } else { return .ignored }
        return .handled
    }

    /// Where the keys go while nobody types. Behind the page, not around it: a
    /// page that takes the keyboard keeps a click from ever reaching the search.
    private var keys: some View {
        Color.clear
            .focusable()
            .focusEffectDisabled()
            .focused($focus, equals: .page)
            .onKeyPress(characters: CharacterSet(charactersIn: "123 ")) { key($0.characters) }
            .onKeyPress(.escape) {
                guard model.picked != nil else { return .ignored }
                model.picked = nil
                return .handled
            }
            .accessibilityHidden(true)
            .background { undoKey }
    }

    /// ⌘Z takes back the last change, long after its note is gone.
    @ViewBuilder private var undoKey: some View {
        if model.canUndo, focus != .search {
            Button("Undo") { model.takeBack(appState) }.keyboardShortcut("z", modifiers: .command).opacity(0).accessibilityHidden(true)
        }
    }

    // MARK: - Beside the list

    @ViewBuilder private var beside: some View {
        if let rule = pickedRule {
            AppsRuleDetail(appState: appState, model: model, rule: rule)
        } else if let looked {
            AppsDetail(appState: appState, model: model, item: looked, isAsked: isAsked, known: report?.known, clock: clock,
                       newRule: { newRule = $0 })
        } else if model.hasLoaded {
            AppsAllSorted(model: model)
        }
    }

    @ViewBuilder private var toast: some View {
        if let toast = model.toast {
            WindowToast(text: toast.text, undo: toast.canUndo && model.canUndo ? { model.takeBack(appState) } : nil)
                .padding(.bottom, 20)
        }
    }
}

/// The app under the pointer in the list. Only the picture reads it, so moving
/// over the rows doesn't build the list again.
@MainActor
@Observable
final class AppsPointer {
    private(set) var key: String?
    func entered(_ key: String) { self.key = key }
    func left(_ key: String) { if self.key == key { self.key = nil } }
}

/// The last days over the page, and what's said about the app looked at.
private struct AppsBand: View {
    @Bindable var appState: AppState
    @Bindable var model: AppsPageModel
    let pointer: AppsPointer
    /// Beside the list right now.
    let looked: String?
    let risen: Double
    let clock: (TimeInterval) -> String
    @Environment(\.colorScheme) private var scheme

    private var sky: RidgeSky { RidgeSky.at(hour: Calendar.current.component(.hour, from: .now), dark: scheme == .dark) }
    private var lit: String? { pointer.key ?? looked }

    var body: some View {
        ZStack(alignment: .topLeading) {
            AppsDaysPicture(lately: model.lately, onlyToday: model.range == .today, key: lit, usual: appState.day?.usual ?? [],
                            window: window, sky: sky, risen: risen, clock: clock)
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text("Apps & Sites").font(.system(size: 30, weight: .heavy)).kerning(-0.6).lineLimit(1).fixedSize()
                    .accessibilityAddTraits(.isHeader)
                Text(caption).font(.system(size: 14, weight: .medium).monospacedDigit()).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                ranges
            }
            .padding(.leading, 28)
            .padding(.trailing, 20)
            .padding(.top, 62)
        }
        .foregroundStyle(sky.ink)
    }

    private var window: ClosedRange<TimeInterval> {
        let base = appState.day?.shown() ?? 4 * 3600...14 * 3600
        let days = model.lately?.days.values.map { $0 } ?? []
        let last = days.compactMap(\.stretches.last?.end).max() ?? base.upperBound, first = days.compactMap(\.stretches.first?.start).min() ?? base.lowerBound
        return min(base.lowerBound, max(0, first - 1800))...max(base.upperBound, last + 1800)
    }

    private var caption: String {
        guard let lit, let item = model.item(lit) else { return AppsPageWords.total(model.items, range: model.range) }
        guard item.row.seconds >= 60 else { return "\(item.name) · \(AppsPageWords.notUsed(model.range))" }
        return "\(item.name) · \(model.range.spent(DayPanelWords.duration(item.row.seconds)))"
    }

    private var ranges: some View {
        HStack(spacing: 2) {
            ForEach(AppsRange.allCases) { range in
                let on = model.range == range
                Button { Task { await model.show(range, appState) } } label: {
                    Text(range.brief).font(.system(size: 13, weight: .semibold)).foregroundStyle(on ? sky.bottom : sky.ink)
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, 14).frame(height: 28)
                        .background(Capsule().fill(on ? sky.ink : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(range.title)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(.white.opacity(sky == .night ? 0.12 : 0.38)))
    }
}

extension AppsRange {
    /// On a button.
    var brief: String {
        switch self {
        case .today: return String(localized: "Today")
        case .week:  return String(localized: "7 days", comment: "Button: the last 7 days")
        case .month: return String(localized: "30 days", comment: "Button: the last 30 days")
        }
    }
}

/// What just happened, with the way back, over the bottom of a page.
struct WindowToast: View {
    let text: String
    let undo: (() -> Void)?

    var body: some View {
        HStack(spacing: 14) {
            Text(text).font(.system(size: 13, weight: .medium)).foregroundStyle(.white).lineLimit(1).truncationMode(.middle)
            if let undo {
                Button("Undo", action: undo)
                    .buttonStyle(.plain)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(DayButton.ink)
                    .padding(.horizontal, 14).frame(height: 28)
                    .background(Capsule().fill(.white))
            }
        }
        .padding(.leading, 18).padding(.trailing, undo == nil ? 18 : 10).frame(height: 44)
        .background(Capsule().fill(DayButton.dark).shadow(color: .black.opacity(0.25), radius: 12, y: 4))
        .padding(.horizontal, 28)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

// MARK: - The picture

/// The last days, or only today, with an app's moments lit up behind the
/// mountains: when it's used, and what it does to them.
private struct AppsDaysPicture: View {
    let lately: RidgeLately?
    let onlyToday: Bool
    let key: String?
    let usual: [Float]
    let window: ClosedRange<TimeInterval>
    let sky: RidgeSky
    let risen: Double
    let clock: (TimeInterval) -> String

    private var dates: [Date] { onlyToday ? lately?.today.map { [$0] } ?? [] : lately?.dates ?? [] }
    private static let horizon = 0.8
    /// Where the title ends.
    private static let title: CGFloat = 100

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { room in
                // The mountains and the light behind them end under the page's title.
                let shore = room.size.height * Self.horizon, peak = max(0.2, min(0.42, (shore - Self.title) / max(1, shore) / 1.04))
                HStack(spacing: 0) {
                    if dates.isEmpty { picture(RidgeDay(day: .now), date: .now, peak: peak) }
                    ForEach(dates, id: \.self) { date in picture(lately?.days[date] ?? RidgeDay(day: date), date: date, peak: peak) }
                }
            }
            // A strip of its own: a deep drop would run through the names.
            names.frame(height: 24).background(sky.water)
        }
        .accessibilityHidden(true)
    }

    private func picture(_ day: RidgeDay, date: Date, peak: Double) -> some View {
        RidgePicture(day: day, usual: usual, window: window, risen: risen, goalReached: day.worked >= FocusGoal.seconds(on: date), sky: sky,
                     lights: lights(date), horizon: Self.horizon, peak: peak, softness: onlyToday ? 2 : 8)
    }

    /// Looks a few minutes apart are one light: apart, each would be drawn
    /// wider than it was.
    private func lights(_ date: Date) -> [RidgeTrace.Span] {
        guard let key, let spans = lately?.spans[key]?[date] else { return [] }
        let gap: TimeInterval = onlyToday ? 5 * 60 : 25 * 60
        var merged: [RidgeTrace.Span] = []
        for span in spans.sorted(by: { $0.start < $1.start }) {
            if let last = merged.last, span.start - last.end <= gap { merged[merged.count - 1].end = max(last.end, span.end) } else { merged.append(span) }
        }
        return merged.filter { $0.end - $0.start >= (onlyToday ? 20 : 60) }
    }

    @ViewBuilder private var names: some View {
        if onlyToday { hours } else {
            HStack(spacing: 0) {
                ForEach(dates, id: \.self) { date in
                    Text(date == lately?.today ? String(localized: "Today") : date.formatted(.dateTime.weekday(.abbreviated)))
                        .font(.system(size: 12, weight: .semibold)).frame(maxWidth: .infinity).padding(.bottom, 4)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var hours: some View {
        GeometryReader { room in
            let first = (window.lowerBound / 7200).rounded(.up) * 7200, length = max(1, window.upperBound - window.lowerBound)
            ForEach(Array(stride(from: first, to: window.upperBound - 900, by: 7200)), id: \.self) { hour in
                Text(clock(hour)).font(.system(size: 12, weight: .semibold).monospacedDigit()).fixedSize()
                    .position(x: max(26, CGFloat((hour - window.lowerBound) / length) * room.size.width), y: room.size.height / 2 - 2)
            }
        }
    }
}
