import AppKit
import SwiftUI

// What My day shows of a month, and of a day's sessions.

/// A month as one landscape, a mountain a day: as high as the day's work, with
/// a golden top when its goal was reached, and below the water what went to
/// distractions. Click one to open that day.
struct DayMonthPicture: View {
    let month: RidgeWeek
    let sky: RidgeSky
    let risen: Double
    let horizon: Double
    let open: (Date) -> Void

    @State private var hovered: Date?

    var body: some View {
        GeometryReader { room in
            let width = room.size.width / CGFloat(max(1, month.dates.count))
            ZStack(alignment: .topLeading) {
                RidgePicture(day: RidgeDay(day: month.today), sky: sky, horizon: horizon)
                Canvas { context, size in draw(context, size, width) }
                    .scaleEffect(x: 1, y: max(0.02, risen), anchor: UnitPoint(x: 0.5, y: horizon))
                    .accessibilityHidden(true)
                HStack(spacing: 0) {
                    ForEach(month.dates, id: \.self) { date in
                        let day = month.days[date]
                        Button { open(date) } label: {
                            Rectangle().fill(hovered == date ? sky.ink.opacity(0.1) : .clear)
                                .overlay(alignment: .bottom) { foot(date, day: day, width: width) }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        // Not `disabled`: that greys the numbers as well.
                        .allowsHitTesting(day != nil)
                        .onHover { inside in if inside, day != nil { hovered = date } else if hovered == date { hovered = nil } }
                        .accessibilityLabel(day == nil ? date.formatted(.dateTime.day().month(.wide)) : words(date))
                    }
                }
                // Under the title and its buttons.
                .padding(.top, DayWindow.underHeadline)
                if let hovered, let index = month.dates.firstIndex(of: hovered) {
                    let left = width * (CGFloat(index) + 0.5)
                    DayTag(text: words(hovered), sky: sky)
                        .alignmentGuide(.leading) { left > room.size.width * 0.6 ? $0.width - left - width / 2 : left < 120 ? -8 : $0.width / 2 - left }
                        .offset(y: DayWindow.underHeadline)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    /// "Thursday 10: 5h 10m, 92% focus rate".
    private func words(_ date: Date) -> String {
        InsightsWords.day(date, month.days[date], isBest: false, name: date.formatted(.dateTime.weekday(.wide).day()))
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, _ width: CGFloat) {
        let water = size.height * horizon, days = month.read
        let most = max(days.map(\.worked).max() ?? 0, FocusGoal.dailySeconds * 1.25), away = max(days.map(\.away).max() ?? 0, 3600)
        for (index, date) in month.dates.enumerated() {
            guard let day = month.days[date] else { continue }
            let left = CGFloat(index) * width, middle = left + width * 0.56
            if day.worked >= 60 {
                let height = water * 0.5 * day.worked / most, top = water - height, foot = width * 0.6
                let start = CGPoint(x: middle - foot, y: water), peak = CGPoint(x: middle, y: top)
                // Up in a bow and down steeply, as the day's own mountains go.
                let up = CGPoint(x: middle - foot * 0.55, y: water - height * 0.82)
                var hill = Path()
                hill.move(to: start)
                hill.addQuadCurve(to: peak, control: up)
                hill.addQuadCurve(to: CGPoint(x: middle + foot, y: water), control: CGPoint(x: middle + foot * 0.34, y: water - height * 0.42))
                hill.closeSubpath()
                context.fill(hill, with: .color(sky.mountain))
                // The side away from the sun.
                var shade = Path()
                shade.move(to: start)
                shade.addQuadCurve(to: peak, control: up)
                shade.addQuadCurve(to: CGPoint(x: middle + foot * 0.3, y: water), control: CGPoint(x: middle + foot * 0.05, y: water - height * 0.5))
                shade.closeSubpath()
                context.fill(shade, with: .color(sky.shade))
                if day.worked >= FocusGoal.seconds(on: date) {
                    var cap = context
                    cap.clip(to: hill)
                    let snow = top + max(9, height * 0.17), step = width * 0.14
                    var gold = Path()
                    gold.move(to: CGPoint(x: middle - width, y: top - 2))
                    gold.addLine(to: CGPoint(x: middle + width, y: top - 2))
                    for (n, x) in stride(from: middle + width, through: middle - width, by: -step).enumerated() { gold.addLine(to: CGPoint(x: x, y: snow + (n % 2 == 0 ? 0 : 5))) }
                    gold.closeSubpath()
                    cap.fill(gold, with: .color(RidgeSky.sun))
                }
            }
            if day.away >= 60 {
                let depth = (size.height - water) * 0.42 * day.away / away
                var drop = Path()
                drop.move(to: CGPoint(x: middle - width * 0.2, y: water))
                drop.addQuadCurve(to: CGPoint(x: middle, y: water + depth), control: CGPoint(x: middle - width * 0.03, y: water + depth * 0.3))
                drop.addQuadCurve(to: CGPoint(x: middle + width * 0.2, y: water), control: CGPoint(x: middle + width * 0.03, y: water + depth * 0.3))
                drop.closeSubpath()
                context.fill(drop, with: .color(RidgeSky.drift))
            }
        }
    }

    private func foot(_ date: Date, day: RidgeDay?, width: CGFloat) -> some View {
        let isToday = date == month.today, isWeekend = Calendar.current.isDateInWeekend(date)
        return VStack(spacing: 1) {
            Text(date.formatted(.dateTime.weekday(.narrow))).font(.system(size: 10, weight: .medium)).opacity(0.75)
            Text(date.formatted(.dateTime.day())).font(.system(size: 13, weight: isToday ? .heavy : .semibold).monospacedDigit())
        }
        .lineLimit(1).fixedSize()
        .opacity(day == nil ? 0.4 : isWeekend && !isToday ? 0.65 : 1)
        .foregroundStyle(sky.ink)
        .padding(.bottom, 9)
    }
}

/// A few words on the picture, on a ground of their own.
struct DayTag: View {
    let text: String
    let sky: RidgeSky

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold).monospacedDigit())
            .foregroundStyle(sky.bottom)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(sky.ink))
            .fixedSize()
    }
}

// MARK: - Sessions

/// A session where it was, along the bottom of the picture. Click it for its
/// name, and to rename or delete it.
struct DaySessionBar: View {
    let summary: SessionSummary
    let width: CGFloat
    let sky: RidgeSky
    let onRename: (String) -> Void
    let onDelete: () -> Void

    @State private var isOpen = false
    @State private var isHovered = false

    static let height: CGFloat = 18

    /// Where the bars go: as long as their sessions, wide enough to click,
    /// and never over the next one.
    static func places(_ spans: [ClosedRange<CGFloat>]) -> [ClosedRange<CGFloat>] {
        spans.map { span in
            let next = spans.map(\.lowerBound).filter { $0 > span.lowerBound }.min() ?? .infinity
            let width = max(6, min(max(12, span.upperBound - span.lowerBound), next - span.lowerBound - 1))
            return span.lowerBound...(span.lowerBound + width)
        }
    }

    var body: some View {
        Button { isOpen = true } label: {
            Capsule().fill(sky.ink.opacity(isHovered || isOpen ? 1 : 0.7))
                .overlay {
                    if width >= 34 {
                        Text(DayPanelWords.duration(Double(summary.minutes * 60))).font(.system(size: 11, weight: .bold).monospacedDigit())
                            .foregroundStyle(sky.bottom).lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 4)
                    }
                }
                .frame(width: width, height: Self.height)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(Self.line(summary))
        .accessibilityLabel("Session: \(Self.line(summary))")
        .accessibilityHint("Opens it, to rename or delete")
        .popover(isPresented: $isOpen, arrowEdge: .top) {
            DaySessionCard(summary: summary, onRename: onRename, onDelete: {
                isOpen = false
                onDelete()
            }, close: { isOpen = false })
        }
    }

    /// "Quiet Deep Dive, 17:02–17:47, 92% focus rate".
    static func line(_ summary: SessionSummary) -> String { "\(summary.label), \(details(summary))" }

    static func details(_ summary: SessionSummary) -> String {
        let start = menuClock(summary.start)
        guard let end = summary.end else { return String(localized: "since \(start)", comment: "A time of day: a session still going") }
        let times = "\(start)–\(menuClock(end))"
        return summary.hasRate ? String(localized: "\(times), \(DayWindowWords.percent(summary.focusShare)) focus rate", comment: "Two times of day, then a percentage") : times
    }
}

struct DaySessionCard: View {
    let summary: SessionSummary
    let onRename: (String) -> Void
    let onDelete: () -> Void
    let close: () -> Void

    @State private var name = ""
    @State private var asksToDelete = false
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Session name", text: $name).textFieldStyle(.plain).font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.primaryText)
                .focused($isTyping)
                .padding(.horizontal, 10).frame(height: 34)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.control))
                .onSubmit(save)
            Text(DaySessionBar.details(summary) + ", " + DayPanelWords.duration(Double(summary.minutes * 60)))
                .font(.system(size: 13).monospacedDigit()).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
            if asksToDelete {
                Text("Delete this session? Activity stays in reports.").font(.system(size: 13)).foregroundStyle(Theme.primaryText).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    DayPill(title: String(localized: "Delete"), strong: true, action: onDelete)
                    DayPill(title: String(localized: "Cancel"), quiet: true) { asksToDelete = false }
                }
            } else {
                HStack(spacing: 8) {
                    DayPill(title: String(localized: "Done"), strong: true, action: save)
                    if !summary.isRunning { DayPill(title: String(localized: "Delete session"), quiet: true) { asksToDelete = true } }
                }
            }
        }
        .padding(16)
        .frame(width: 300)
        .onAppear {
            name = summary.label
            DispatchQueue.main.async { isTyping = true }
        }
    }

    private func save() {
        if name != summary.label { onRename(name) }
        close()
    }
}

// MARK: - The last weeks

/// Work in each of the last weeks as bars. Click one to open that week.
struct DayWeeks: View {
    let weeks: [WeekTotal]
    let open: (Date) -> Void
    @State private var hovered: Date?

    private static let height: CGFloat = 70

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            DayTitle(String(localized: "Week by week")).frame(minHeight: 32)
            if weeks.count < 2 {
                Text("A trend shows once there are two weeks to compare.").font(.system(size: 14)).foregroundStyle(Theme.secondaryText)
            } else {
                Text(Self.line(weeks)).font(.system(size: 14)).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
                let most = weeks.map(\.focus).max() ?? 1
                HStack(alignment: .bottom, spacing: 10) {
                    ForEach(weeks) { week in
                        Button { open(week.start) } label: {
                            VStack(spacing: 4) {
                                Text(Self.hours(week.focus)).font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(Theme.primaryText)
                                UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4).fill(week.isCurrent ? RidgeSky.sun : RidgeSky.bar.opacity(hovered == week.start ? 0.8 : 1))
                                    .frame(height: max(3, Self.height * week.focus / max(1, most)))
                                Text(week.start.formatted(.dateTime.day().month(.abbreviated))).font(.system(size: 10).monospacedDigit()).foregroundStyle(Theme.secondaryText)
                            }
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .frame(maxWidth: 52)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onHover { hovered = $0 ? week.start : hovered == week.start ? nil : hovered }
                        .accessibilityLabel("Week of \(week.start.formatted(.dateTime.day().month(.wide))): \(DayPanelWords.duration(week.focus))")
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    /// Hours with nothing after them: there's no room for minutes over a bar.
    static func hours(_ seconds: TimeInterval) -> String {
        seconds < 3600 ? DayPanelWords.duration(seconds) : DayPanelWords.duration((seconds / 3600).rounded() * 3600)
    }

    /// What a finished week usually holds, against the last one of them.
    static func line(_ weeks: [WeekTotal]) -> String {
        let done = weeks.filter { !$0.isCurrent }
        guard let last = done.last, done.count >= 2, let middle = RidgeMath.median(done.map(\.focus)) else {
            return String(localized: "This week is still going.")
        }
        let usual = String(localized: "A week usually holds \(hours(middle)) of work.", comment: "A duration in hours")
        let more = last.focus - middle
        if abs(more) < 3600 { return usual + " " + String(localized: "Last week was about that.") }
        let by = hours(abs(more))
        return usual + " " + (more > 0 ? String(localized: "Last week had \(by) more.", comment: "A duration in hours") : String(localized: "Last week had \(by) less.", comment: "A duration in hours"))
    }
}
