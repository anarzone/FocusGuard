import SwiftUI

// The panel's parts, on plain values: the tests draw them without the app.

/// The picture of the day with one line about now over it.
struct DaySky: View {
    let words: DayPanelWords
    let report: RidgeReport?
    let now: Date
    var preview = 0.0
    var risen = 1.0
    var goalReached = false
    /// Moments lit up behind the mountains.
    var lights: [RidgeTrace.Span] = []

    @Environment(\.colorScheme) private var scheme
    @ReduceMotion private var reduceMotion

    var body: some View {
        let colors = RidgeSky.at(hour: Calendar.current.component(.hour, from: now), dark: scheme == .dark)
        ZStack(alignment: .topLeading) {
            RidgePicture(day: report?.today ?? RidgeDay(day: now), usual: report?.usual ?? [],
                         window: report?.shown(more: preview * 60) ?? 0...3600, preview: preview, risen: risen,
                         goalReached: goalReached, sky: colors, lights: lights, projects: projects, horizon: 0.82, peak: 0.52, softness: 4)
            Circle().fill(colors == .night ? Color.white.opacity(0.85) : colors == .gold ? .white : RidgeSky.sun)
                .frame(width: 30, height: 30)
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .topTrailing)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(words.big)
                    .font(.system(size: 42, weight: .heavy).monospacedDigit())
                    .kerning(-1)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(words.under)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(colors.ink)
            .padding(.leading, 16)
            .padding(.top, 12)
            .padding(.trailing, 56)
            .accessibilityElement(children: .combine)
        }
        .frame(height: 204)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.85), value: preview)
    }

    /// Today's projects, the busiest first.
    private var projects: [String] {
        var work: [(name: String, sum: Float)] = []
        for (name, steps) in report?.today.trace.tools ?? [:] { work.append((name, steps.reduce(Float(0), +))) }
        return work.sorted { a, b in a.sum == b.sum ? a.name < b.name : a.sum > b.sum }.map(\.name)
    }
}

/// The same with the moments of what's looked at in the pane beside it. Only
/// this reads the pointer: the rest of the panel isn't drawn again for it.
struct DayLitSky: View {
    let sky: DaySky
    /// Nil while no such pane is open.
    let lights: (@MainActor () -> [RidgeTrace.Span])?

    var body: some View {
        var sky = sky
        sky.lights = lights?() ?? []
        return sky
    }
}

/// What the Apps pane and the picture beside it share.
@MainActor
struct AppsMenuLight {
    let model: AppsPageModel
    let pointer: AppsPointer
    var lights: [RidgeTrace.Span] { (pointer.key ?? model.looked?.id).map(model.moments) ?? [] }
}

/// Four lengths with how often the user finishes each, and why the picked one.
struct DayLengths: View {
    @Binding var minutes: Int
    let known: RidgeKnown
    let suggested: RidgeKnown.Suggestion
    /// The length the panel opened on.
    let own: Int
    let call: Date?
    let now: Date
    var showsRuler = false

    var body: some View {
        VStack(spacing: 10) {
            if showsRuler {
                LengthRuler(minutes: $minutes).padding(.top, 4)
            } else {
                DayLengthRow(minutes: $minutes, known: known, own: own)
            }
            Text(DayPanelWords.reason(for: minutes, known: known, suggested: suggested, call: call, now: now))
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
        }
    }
}

/// A short length, the user's own, a long one and one with no end.
struct DayLengthRow: View {
    @Binding var minutes: Int
    let known: RidgeKnown
    let own: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(DayPanelWords.lengths(known: known, own: own), id: \.self) { length in button(length) }
        }
    }

    private func button(_ length: Int) -> some View {
        let isOn = minutes == length
        let odds = DayPanelWords.odds(for: length, known: known)
        return Button { minutes = length } label: {
            VStack(spacing: 1) {
                Text(length > 0 ? "\(length)" : String(localized: "session.length.open", defaultValue: "Open", comment: "A session length with no set end"))
                    .font(.system(size: 15, weight: .semibold).monospacedDigit())
                Text(odds)
                    .font(.system(size: 11))
                    .foregroundStyle(isOn ? Color.white.opacity(0.9) : Theme.secondaryText)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(isOn ? Color.white : Theme.primaryText)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(isOn ? DayButton.dark : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(length > 0 ? String(localized: "\(length) minutes", comment: "Plural on minutes: 1 minute / 2 minutes")
                                       : String(localized: "Open-ended"))
        .accessibilityValue(odds)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// What's playing, or what will: the cover opens the music pane.
struct DayMusicRow: View {
    let cover: URL?
    let title: String
    let line: String
    let isPlaying: Bool
    let isOpen: Bool
    /// A line above, to part it from what's over it.
    var hasLine = true
    let onOpen: () -> Void
    /// Nil when there's nothing to play yet.
    let onPlay: (() -> Void)?
    /// Nil when nothing is playing.
    var onNext: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onOpen) {
                HStack(spacing: 10) {
                    thumb
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .font(.system(size: 13, weight: .semibold))
                        Text(line)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isOpen ? "Close music" : "Music")
            if let onPlay {
                Button(action: onPlay) {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Theme.control))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isPlaying ? "Pause music" : "Play music")
            }
            if let onNext {
                Button(action: onNext) {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 26, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Next track")
                .accessibilityLabel("Next track")
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, hasLine ? 10 : 0)
        .overlay(alignment: .top) { if hasLine { Rectangle().fill(Theme.moduleStroke).frame(height: 1) } }
    }

    /// A cover, or a small landscape while there isn't one.
    private var thumb: some View {
        AsyncImage(url: cover) { phase in
            if let image = phase.image {
                image.resizable().aspectRatio(contentMode: .fill)
            } else {
                LinearGradient(colors: [RidgeSky.day.mountain, RidgeSky.day.projects[1]], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay(Image(systemName: "music.note").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white))
            }
        }
        .frame(width: 38, height: 38)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// The way into the window, the panes one click away as in the earlier menu,
/// and the "…" with the few things needed now and then.
struct DayFooter<More: View>: View {
    @Binding var pane: MenuPane?
    let onDay: () -> Void
    @ViewBuilder let more: () -> More

    var body: some View {
        HStack(spacing: 2) {
            DayLink(title: String(localized: "Open my day"), action: onDay)
            Spacer(minLength: 0)
            ForEach(MenuPane.header) { item in
                let isOpen = pane == item
                Button { pane = isOpen ? nil : item } label: {
                    Image(systemName: item.systemImage)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isOpen ? Color.white : Theme.secondaryText)
                        .frame(width: 34, height: 30)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(isOpen ? DayButton.dark : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isOpen ? String(localized: "Close \(item.title)") : item.title)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(isOpen ? .isSelected : [])
            }
            Menu(content: more) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 34, height: 30)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More")
        }
        .padding(.bottom, 2)
    }
}

/// The panel's large buttons: yellow to go, dark for the main thing while
/// something runs, grey for the other one.
struct DayButton: View {
    enum Look { case go, strong, quiet }

    let title: String
    var look: Look
    var height: CGFloat = 46
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    static let ink = Theme.hex(0x10222E)
    /// Under white text: ink in light mode, a blue in dark.
    static let dark = Theme.focusFill

    private var text: Color {
        switch look {
        case .go:     return Self.ink
        case .strong: return .white
        case .quiet:  return Theme.primaryText
        }
    }

    private var fill: Color {
        switch look {
        case .go:     return RidgeSky.sun
        case .strong: return Self.dark
        case .quiet:  return Theme.control
        }
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: height < 40 ? 13 : 15, weight: look == .quiet ? .semibold : .bold))
                .monospacedDigit()
                .foregroundStyle(text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .background(Capsule().fill(fill))
                .contentShape(Capsule())
                .opacity(isEnabled ? 1 : 0.55)
        }
        .buttonStyle(.plain)
    }
}

/// A plain word that acts like a menu row.
struct DayLink: View {
    let title: String
    var isQuiet = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: isQuiet ? .regular : .semibold))
                .foregroundStyle(isQuiet ? Theme.secondaryText : Theme.primaryText)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(hovering ? Theme.control : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
