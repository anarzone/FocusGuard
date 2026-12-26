import AppKit
import SwiftUI

// MARK: - Header button

/// Opens the music pane on the menu's left. Shows a moving waveform while
/// music plays, so it's visible without taking room in the column, and
/// hovering it shows what's playing.
struct MusicButton: View {
    @Binding var isOpen: Bool
    let track: NowPlaying?

    @State private var showingTrack = false
    @State private var hoverTask: Task<Void, Never>?

    private var isPlaying: Bool { track?.isPlaying == true }

    var body: some View {
        Button {
            isOpen.toggle()   // not animated: see MenuPane.slide
        } label: {
            Image(systemName: isPlaying ? "waveform" : "music.note")
                .font(.system(size: 12, weight: .semibold))
                .symbolEffect(.variableColor.iterative, isActive: isPlaying && !isOpen)
                .foregroundStyle(isOpen ? Color.white : (isPlaying ? Theme.focus : Color.primary.opacity(0.75)))
                .frame(width: 28, height: 28)
                .background(Circle().fill(isOpen ? Theme.focusFill : Theme.control))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(track == nil ? (isOpen ? "Close music" : "Music") : "")
        .onHover(perform: hover)
        .overlay(alignment: .topLeading) {
            // With the pane open the track is already on screen.
            if showingTrack, !isOpen, let track {
                NowPlayingBubble(track: track)
                    .offset(y: 34)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topLeading)))
                    .allowsHitTesting(false)
            }
        }
        .animation(.snappy(duration: 0.18), value: showingTrack)
        .accessibilityLabel("Music")
        .accessibilityValue(track.map { $0.isPlaying ? String(localized: "Playing: \($0.summary)") : String(localized: "Paused: \($0.summary)") } ?? "")
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }

    /// A short pause before showing, so passing over the button doesn't flash it.
    private func hover(_ inside: Bool) {
        hoverTask?.cancel()
        guard inside else {
            showingTrack = false
            return
        }
        hoverTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            showingTrack = true
        }
    }
}

/// What's playing, under the header's music button on hover: artwork,
/// song and artist, and whether it's paused.
struct NowPlayingBubble: View {
    let track: NowPlaying

    var body: some View {
        HStack(spacing: 9) {
            PlaylistCover(url: track.artworkURL, size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .frame(maxWidth: 190, alignment: .leading)
                HStack(spacing: 4) {
                    if !track.isPlaying {
                        Image(systemName: "pause.fill")
                            .font(.system(size: 8))
                    }
                    Text(track.artist)
                        .lineLimit(1)
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(maxWidth: 190, alignment: .leading)
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 10)
        .padding(.vertical, 6)
        .fixedSize()
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.windowCard))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.moduleStroke, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
    }
}

// MARK: - Pane

/// The music pane, slid out on the menu's left: what Spotify is playing with
/// a timeline you can drag through, the controls and volume, and the saved
/// playlists — click one to play it, mark the one sessions start with.
struct MusicPane: View {
    @Bindable var music: FocusMusic
    let now: Date
    let inSession: Bool
    let close: () -> Void

    static let width: CGFloat = 320
    /// What it needs to show the player and a few playlists. The menu's own
    /// column can be shorter, in a session.
    static let minHeight: CGFloat = 498

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            MusicStage(music: music, now: now, inSession: inSession, close: close)

            if music.player.notAuthorized { permissionNote.padding(.horizontal, 6) }

            PlaylistList(music: music, inSession: inSession)
                .padding(.horizontal, 6)
        }
        .padding(8)
        .frame(width: Self.width, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.module))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.moduleStroke, lineWidth: 0.5))
    }

    private var permissionNote: some View {
        HStack(spacing: 8) {
            Text("FocusGuard isn't allowed to control \(music.service.name).")
                .font(.system(size: 12))
                .foregroundStyle(Theme.distractionInk)
            Spacer(minLength: 0)
            Button("Allow…") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(.capsule(.secondary, height: 26))
        }
    }
}

// MARK: - Player

/// The cover as the picture, as the day is in the menu, with everything that
/// plays on it: the song, its timeline, the controls and the volume. Without
/// a song: a landscape, and one button that starts the session's playlist.
struct MusicStage: View {
    @Bindable var music: FocusMusic
    let now: Date
    let inSession: Bool
    let close: () -> Void

    private var player: MusicPlayer { music.player }
    private static let height: CGFloat = 256

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            top
            Spacer(minLength: 8)
            if let track = player.nowPlaying { playing(track) } else { idle }
        }
        .padding(12)
        .frame(height: Self.height)
        .frame(maxWidth: .infinity)
        .background { picture }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        // Always on a dark picture, in light mode too.
        .environment(\.colorScheme, .dark)
    }

    // MARK: The picture

    private var picture: some View {
        ZStack {
            LinearGradient(colors: [RidgeSky.night.top, RidgeSky.night.bottom], startPoint: .top, endPoint: .bottom)
            if let url = player.nowPlaying?.artworkURL {
                Color.clear.overlay {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image { image.resizable().aspectRatio(contentMode: .fill) } else { MusicLandscape() }
                    }
                }
                .clipped()
                // Dark enough from the title down for white text on a white cover.
                LinearGradient(stops: [.init(color: RidgeSky.night.top.opacity(0.45), location: 0), .init(color: RidgeSky.night.top.opacity(0.12), location: 0.2),
                                       .init(color: RidgeSky.night.top.opacity(0.68), location: 0.38), .init(color: RidgeSky.night.top.opacity(0.94), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            } else {
                MusicLandscape()
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: Its top: which app, open it, close

    private var top: some View {
        HStack(spacing: 6) {
            if music.availableServices.count > 1 {
                HStack(spacing: 0) {
                    ForEach(music.availableServices) { service in
                        let on = service == music.service
                        Button { music.show(service) } label: {
                            Text(service.name)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(on ? DayButton.ink : .white)
                                .padding(.horizontal, 10)
                                .frame(height: 24)
                                .background(Capsule().fill(on ? Color.white : .clear))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .background(Capsule().fill(.black.opacity(0.38)))
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Music app")
            } else {
                Text("Music").font(.system(size: 13, weight: .bold)).foregroundStyle(.white).accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            round("arrow.up.forward.app", String(localized: "Open \(music.service.name)")) {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: music.service.bundleID) {
                    NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                }
            }
            round("xmark", String(localized: "Close music"), action: close)
        }
    }

    private func round(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Circle().fill(.black.opacity(0.38)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    // MARK: A song

    private func playing(_ track: NowPlaying) -> some View {
        // The saved playlist FocusGuard started, if that's what's playing.
        let playlist = music.playlists.first { $0.uri == music.playingContext(for: music.service) }?.title
        return VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title).font(.system(size: 18, weight: .bold)).kerning(-0.2).foregroundStyle(.white)
                Text([track.artist, playlist ?? track.album].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.82))
            }
            .lineLimit(1)
            .accessibilityElement(children: .combine)

            SeekBar(position: track.position(at: now), duration: track.duration, tint: .white) { player.seek(to: $0) }

            HStack(spacing: 0) {
                toggle("shuffle", String(localized: "Shuffle", comment: "Music player control"), on: track.shuffling, action: player.toggleShuffle)
                Spacer()
                transport("backward.fill", String(localized: "Previous track"), action: player.previous)
                Spacer()
                Button(action: player.togglePlayPause) {
                    Image(systemName: track.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(DayButton.ink)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(RidgeSky.sun))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(track.isPlaying ? "Pause" : "Play")
                Spacer()
                transport("forward.fill", String(localized: "Next track"), action: player.next)
                Spacer()
                toggle("repeat", String(localized: "Repeat", comment: "Music player control"), on: track.repeating, action: player.toggleRepeat)
            }

            VolumeSlider(volume: track.volume, tint: .white) { player.setVolume($0) }
        }
    }

    private func transport(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private func toggle(_ symbol: String, _ label: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(on ? DayButton.ink : .white.opacity(0.75))
                .frame(width: 28, height: 28)
                .background(Circle().fill(on ? Color.white : .clear))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: No song

    private var idle: some View {
        let focus = music.selected.flatMap { $0.service == music.service ? $0 : nil }
        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(player.isRunning ? String(localized: "Nothing playing") : String(localized: "\(music.service.name) isn't open"))
                    .font(.system(size: 18, weight: .bold)).kerning(-0.2).foregroundStyle(.white)
                Text(focus.map { String(localized: "\($0.title) starts with your sessions.", comment: "A playlist's name") }
                    ?? String(localized: "Pick a playlist below, or search for one."))
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.82)).lineLimit(2)
            }
            if let focus {
                DayButton(title: String(localized: "Play \(focus.title)"), look: .go, height: 38) { music.play(focus.uri, inSession: inSession) }
            }
        }
    }
}

/// The menu's mountains at night, for when there's no cover.
struct MusicLandscape: View {
    var body: some View {
        Canvas { context, size in
            let water = size.height * 0.62
            context.fill(Path(CGRect(x: 0, y: water, width: size.width, height: size.height - water)), with: .color(RidgeSky.night.water))
            context.fill(Path(ellipseIn: CGRect(x: size.width * 0.74, y: size.height * 0.2, width: 26, height: 26)), with: .color(Theme.hex(0xF5EBD1)))
            func range(_ peaks: [(Double, Double)], _ color: Color) {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: water))
                for (x, height) in peaks { path.addLine(to: CGPoint(x: size.width * x, y: water - size.height * height)) }
                path.addLine(to: CGPoint(x: size.width, y: water))
                context.fill(path, with: .color(color))
            }
            range([(0, 0.12), (0.18, 0.27), (0.34, 0.13), (0.55, 0.31), (0.75, 0.12), (0.9, 0.2), (1, 0.13)], RidgeSky.night.far)
            range([(0.04, 0), (0.24, 0.2), (0.36, 0.07), (0.47, 0.22), (0.66, 0)], RidgeSky.night.mountain)
        }
        .accessibilityHidden(true)
    }
}

/// The track's timeline. Drag or click anywhere on it to jump there; the
/// time under the pointer shows while dragging and the jump happens on
/// release. It thickens under the pointer, like the system's players.
struct SeekBar: View {
    let position: TimeInterval
    let duration: TimeInterval
    var tint = Theme.focus
    let onSeek: (TimeInterval) -> Void

    @State private var scrub: TimeInterval?
    @State private var hovering = false

    var body: some View {
        let shown = scrub ?? position
        let fraction = duration > 0 ? min(1, max(0, shown / duration)) : 0
        let active = hovering || scrub != nil

        VStack(spacing: 4) {
            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.control)
                    Capsule().fill(tint).frame(width: width * fraction)
                }
                .frame(height: active ? 6 : 4)
                .overlay(alignment: .leading) {
                    Circle()
                        .fill(.white)
                        .overlay(Circle().strokeBorder(tint, lineWidth: 2))
                        .frame(width: 12, height: 12)
                        .offset(x: width * fraction - 6)
                        .opacity(active ? 1 : 0)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            scrub = SeekMath.time(at: value.location.x, width: width, duration: duration)
                        }
                        .onEnded { value in
                            onSeek(SeekMath.time(at: value.location.x, width: width, duration: duration))
                            scrub = nil
                        }
                )
            }
            .frame(height: 14)
            .takesActivatingClick()
            .onHover { hovering = $0 }

            HStack {
                Text(SeekMath.label(shown))
                Spacer()
                Text("-" + SeekMath.label(max(0, duration - shown)))
            }
            .font(.system(size: 10, weight: scrub == nil ? .regular : .semibold).monospacedDigit())
            .foregroundStyle(scrub == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(tint))
        }
        .animation(.snappy(duration: 0.15), value: active)
        .accessibilityElement()
        .accessibilityLabel("Track position")
        .accessibilityValue("\(SeekMath.label(position)) of \(SeekMath.label(duration))")
        .accessibilityAdjustableAction { direction in
            onSeek(position + (direction == .increment ? 15 : -15))
        }
    }
}

enum SeekMath {
    static func time(at x: CGFloat, width: CGFloat, duration: TimeInterval) -> TimeInterval {
        guard width > 0 else { return 0 }
        return Double(min(1, max(0, x / width))) * duration
    }

    /// "2:51", "1:02:05" past an hour.
    static func label(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

/// The music app's volume, 0–100, drawn like the timeline: a thin bar
/// that thickens under the pointer. Drag or click to set it.
struct VolumeSlider: View {
    let volume: Int
    var tint = Theme.focus
    let onChange: (Int) -> Void

    @State private var dragging: Int?
    @State private var hovering = false

    var body: some View {
        let shown = Double(dragging ?? volume) / 100
        let active = hovering || dragging != nil

        HStack(spacing: 8) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.control)
                    Capsule().fill(tint.opacity(active ? 1 : 0.75)).frame(width: width * shown)
                }
                .frame(height: active ? 6 : 4)
                .overlay(alignment: .leading) {
                    Circle()
                        .fill(.white)
                        .overlay(Circle().strokeBorder(tint, lineWidth: 2))
                        .frame(width: 12, height: 12)
                        .offset(x: width * shown - 6)
                        .opacity(active ? 1 : 0)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let level = Int((min(1, max(0, value.location.x / max(1, width))) * 100).rounded())
                            dragging = level
                            onChange(level)
                        }
                        .onEnded { _ in dragging = nil }
                )
            }
            .frame(height: 14)
            .takesActivatingClick()
            .onHover { hovering = $0 }
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .animation(.snappy(duration: 0.15), value: active)
        .accessibilityElement()
        .accessibilityLabel("Volume")
        .accessibilityValue("\(volume) percent")
        .accessibilityAdjustableAction { direction in
            onChange(min(100, max(0, volume + (direction == .increment ? 10 : -10))))
        }
    }
}

// MARK: - Playlists

/// Pinned playlists on top, then — with an empty search — the user's own:
/// their Spotify playlists (once signed in) or their Music library. Typing
/// searches Spotify or the library right there; pin a result to keep it.
/// Click any row to play it; "Sessions" marks the one sessions start with.
struct PlaylistList: View {
    @Bindable var music: FocusMusic
    let inSession: Bool

    @State private var query = ""
    @State private var adding = false
    @State private var link = ""
    @State private var problem: String?
    @State private var saving = false
    @State private var library: [AppleMusicLibrary.Playlist]?
    @State private var libraryState: LibraryState = .idle
    @State private var spotifyMine: [SpotifyAccount.Item]?
    @State private var spotifyResults: [SpotifyAccount.Item]?
    @State private var searching = false
    /// A playlist opened to show its songs, in place of the list.
    @State private var opened: PlaylistRef?
    @ReduceMotion private var reduceMotion
    @FocusState private var searchFocused: Bool
    @FocusState private var linkFocused: Bool

    enum LibraryState { case idle, loading, loaded, notAuthorized, failed }

    private var account: SpotifyAccount { music.spotifyAccount }
    private var service: MusicService { music.service }
    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSearch: Bool { service == .appleMusic || account.isConfigured }

    var body: some View {
        if let opened {
            PlaylistDetail(music: music, ref: opened, inSession: inSession) {
                withAnimation(.snappy(duration: 0.22)) { self.opened = nil }
            }
            .transition(Motion.transition(.move(edge: .trailing).combined(with: .opacity), reduced: reduceMotion))
        } else {
            list
                .transition(Motion.transition(.move(edge: .leading).combined(with: .opacity), reduced: reduceMotion))
        }
    }

    private func openPlaylist(_ ref: PlaylistRef) {
        withAnimation(.snappy(duration: 0.22)) { opened = ref }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Playlists")
                    .font(.system(size: 15, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if service == .spotify {
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { adding.toggle() }
                        problem = nil
                        if adding { focus($linkFocused) }
                    } label: {
                        Label(adding ? "Cancel" : "Add link", systemImage: adding ? "xmark" : "link")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.link)
                    .help("Add a playlist from its share link")
                }
            }

            if adding && service == .spotify {
                addRow
            }

            if canSearch {
                searchField
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 2) {
                    if trimmedQuery.isEmpty {
                        pinnedSection
                        librarySection
                    } else {
                        resultsSection
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // A modest ideal height so a long library doesn't stretch the
            // menu; the list fills whatever height the menu has.
            .frame(minHeight: 120, idealHeight: 150, maxHeight: .infinity, alignment: .top)
        }
        .task(id: "\(service.rawValue)|\(account.isSignedIn)") { await loadLibrary() }
        .task(id: "\(service.rawValue)|\(trimmedQuery)") { await searchSpotify() }
        .onChange(of: service) {
            query = ""
            adding = false
            opened = nil
        }
    }

    // MARK: Sections

    @ViewBuilder private var pinnedSection: some View {
        let pinned = music.playlists(for: service)
        if pinned.isEmpty {
            note(service == .appleMusic
                 ? String(localized: "Pin playlists from your library below to keep them here.")
                 : String(localized: "Pin playlists from your own or from search, or add one by link."))
        } else {
            ForEach(pinned) { playlist in
                PlaylistRow(
                    playlist: playlist,
                    isFocus: music.selectedURI == playlist.uri,
                    isPlaying: music.playingContext(for: service) == playlist.uri && music.player.nowPlaying?.isPlaying == true,
                    play: { music.play(playlist.uri, inSession: inSession) },
                    open: { openPlaylist(PlaylistRef(uri: playlist.uri, title: playlist.title, imageURL: playlist.imageURL)) },
                    toggleFocus: {
                        let picking = music.selectedURI != playlist.uri
                        withAnimation(.snappy(duration: 0.2)) { music.select(picking ? playlist.uri : nil) }
                        if picking { music.player(for: playlist.service).requestPermission() }
                    },
                    remove: { withAnimation(.snappy(duration: 0.2)) { music.remove(playlist.uri) } }
                )
            }
            if music.selectedURI == nil {
                note(String(localized: "Nothing plays with your sessions yet. Choose Sessions on a playlist."))
            }
        }
    }

    @ViewBuilder private var librarySection: some View {
        switch service {
        case .appleMusic:
            sectionHeader(String(localized: "Your library"))
            switch libraryState {
            case .idle:
                actionRow(String(localized: "Show your Music library"), systemImage: "music.note.list") {
                    Task { await loadLibrary(launching: true) }
                }
            case .loading:
                ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 6)
            case .notAuthorized:
                note(String(localized: "FocusGuard isn't allowed to control Music. Allow it in Privacy & Security › Automation."))
            case .failed:
                note(String(localized: "Couldn't read your Music library. Is the Music app signed in?"))
            case .loaded:
                let rest = (library ?? []).filter { !music.isPinned($0.uri) }
                if rest.isEmpty {
                    note(library?.isEmpty == true ? String(localized: "No playlists in your library yet.") : String(localized: "Everything in your library is pinned."))
                }
                ForEach(rest) { appleRow($0) }
            }
        case .spotify:
            if account.isConfigured {
                sectionHeader(String(localized: "Your Spotify playlists")) { accountMenu }
                if account.needsMoreAccess {
                    HStack(spacing: 8) {
                        Text("Sign in again so FocusGuard can see what Spotify is playing and start playlists reliably.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Sign in") { Task { await account.signIn() } }
                            .font(.system(size: 11))
                            .disabled(account.signingIn)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                }
                if account.isSignedIn {
                    spotifyProblems
                    let rest = (spotifyMine ?? []).filter { !music.isPinned($0.uri) }
                    if spotifyMine == nil && account.problem == nil {
                        ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 6)
                    } else if rest.isEmpty && account.problem == nil {
                        note(spotifyMine?.isEmpty == true ? String(localized: "You haven't made or followed any playlists yet.") : String(localized: "All your playlists are pinned."))
                    }
                    ForEach(rest) { spotifyRow($0) }
                } else {
                    signInCard
                }
            }
        }
    }

    @ViewBuilder private var resultsSection: some View {
        switch service {
        case .appleMusic:
            if library == nil {
                actionRow(String(localized: "Show your Music library to search it"), systemImage: "music.note.list") {
                    Task { await loadLibrary(launching: true) }
                }
            } else {
                let results = AppleMusicLibrary.filter(library ?? [], by: trimmedQuery)
                if results.isEmpty { note(String(localized: "No playlists match “\(trimmedQuery)”.")) }
                ForEach(results) { appleRow($0) }
            }
        case .spotify:
            if account.isSignedIn {
                spotifyProblems
                if let results = spotifyResults {
                    if results.isEmpty && !searching { note(String(localized: "Nothing on Spotify matches “\(trimmedQuery)”.")) }
                    ForEach(results) { spotifyRow($0) }
                }
            } else {
                signInCard
            }
        }
    }

    // MARK: Rows

    private func appleRow(_ playlist: AppleMusicLibrary.Playlist) -> some View {
        let pinned = music.isPinned(playlist.uri)
        return BrowseRow(title: playlist.name, subtitle: nil, imageURL: nil, pinned: pinned,
                         play: { music.play(playlist.uri, inSession: inSession) },
                         open: { openPlaylist(PlaylistRef(uri: playlist.uri, title: playlist.name, imageURL: nil)) },
                         togglePin: { if pinned { music.remove(playlist.uri) } else { music.pin(playlist) } })
    }

    private func spotifyRow(_ item: SpotifyAccount.Item) -> some View {
        let pinned = music.isPinned(item.uri)
        return BrowseRow(title: item.name, subtitle: item.subtitle, imageURL: item.imageURL, pinned: pinned,
                         play: { music.play(item.uri, inSession: inSession) },
                         open: { openPlaylist(PlaylistRef(uri: item.uri, title: item.name, imageURL: item.imageURL)) },
                         togglePin: { if pinned { music.remove(item.uri) } else { music.pin(item) } })
    }

    // MARK: Pieces

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            TextField(service == .appleMusic ? "Search your library" : "Search Spotify", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($searchFocused)
            if searching {
                ProgressView().controlSize(.mini)
            } else if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background(Capsule().fill(Theme.control))
        .onTapGesture { focus($searchFocused) }
    }

    private var addRow: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                TextField("Paste a playlist link", text: $link)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .focused($linkFocused)
                    .onSubmit(save)
                Button(saving ? "Adding…" : "Add", action: save)
                    .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty || saving)
            }
            Text(problem ?? String(localized: "In Spotify: ··· › Share › Copy link to playlist"))
                .font(.system(size: 11))
                .foregroundStyle(problem == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Theme.distractionInk))
        }
        .transition(Motion.transition(.opacity.combined(with: .move(edge: .top)), reduced: reduceMotion))
    }

    private var signInCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Sign in to search Spotify and see your own playlists. Playing music doesn't need it.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if account.signingIn {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Finish signing in in your browser…")
                        .font(.system(size: 11))
                    Spacer()
                    Button("Cancel") { account.cancelSignIn() }
                        .font(.system(size: 11))
                }
            } else {
                Button {
                    Task { await account.signIn() }
                } label: {
                    Text("Sign in with Spotify")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                        .background(Capsule().fill(Theme.focusFill))
                }
                .buttonStyle(.plain)
            }
            if account.problem == .signInFailed {
                note(String(localized: "Signing in didn't work. Try again."))
            }
            Text("Spotify only opens search to a few approved accounts. Adding playlists by link works for everyone.")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private var spotifyProblems: some View {
        if account.problem == .notAllowed {
            note(String(localized: "Spotify hasn't approved this account for FocusGuard's search. You can still add playlists by link."))
        } else if account.problem == .requestFailed {
            note(String(localized: "Couldn't reach Spotify. Check your connection."))
        }
    }

    private var accountMenu: some View {
        Menu {
            Button("Sign out of Spotify", role: .destructive) {
                account.signOut()
                spotifyMine = nil
                spotifyResults = nil
            }
        } label: {
            Image(systemName: "person.crop.circle")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .opacity(account.isSignedIn ? 1 : 0)
        .disabled(!account.isSignedIn)
        .help("Spotify account")
    }

    private func sectionHeader(_ title: String) -> some View {
        sectionHeader(title) { EmptyView() }
    }

    private func sectionHeader<Trailing: View>(_ title: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer()
            trailing()
        }
        .padding(.top, 10)
        .padding(.bottom, 2)
        .padding(.horizontal, 6)
    }

    private func actionRow(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 12))
                .foregroundStyle(Theme.focus)
                .padding(.horizontal, 6)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
    }

    // MARK: Loading

    /// Reads the user's own playlists. Music is only opened for it when the
    /// user asks (`launching`); otherwise the library loads if Music is open.
    private func loadLibrary(launching: Bool = false) async {
        switch service {
        case .appleMusic:
            guard launching || music.appleMusic.isRunning else {
                if library == nil { libraryState = .idle }
                return
            }
            libraryState = .loading
            switch await AppleMusicLibrary.playlists(using: music.appleMusic) {
            case .playlists(let playlists):
                library = playlists.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                libraryState = .loaded
            case .notAuthorized: libraryState = .notAuthorized
            case .failed: libraryState = .failed
            }
        case .spotify:
            guard account.isSignedIn else {
                spotifyMine = nil
                return
            }
            if let mine = await account.myPlaylists() { spotifyMine = mine }
        }
    }

    /// Typing pauses briefly before searching, so each keystroke isn't a request.
    private func searchSpotify() async {
        guard service == .spotify, account.isSignedIn, !trimmedQuery.isEmpty else {
            searching = false
            spotifyResults = nil
            return
        }
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled else { return }
        searching = true
        let found = await account.search(trimmedQuery)
        guard !Task.isCancelled else { return }
        searching = false
        if let found { spotifyResults = found }
    }

    private func save() {
        guard !saving else { return }
        saving = true
        Task {
            let result = await music.add(link: link)
            saving = false
            if result == .notALink {
                problem = String(localized: "That isn't a Spotify playlist or album link.")
            } else {
                link = ""
                problem = nil
                withAnimation(.snappy(duration: 0.2)) { adding = false }
                music.spotify.requestPermission()
            }
        }
    }

    /// The menu opens without activating FocusGuard; typing needs it active
    /// and the menu's window key.
    private func focus(_ field: FocusState<Bool>.Binding) {
        NSApp.activate()
        NSApp.windows.first { $0.isVisible && $0.level == .popUpMenu }?.makeKey()
        DispatchQueue.main.async { field.wrappedValue = true }
    }
}

/// A library or search result: click to play, pin to keep it in the list.
struct BrowseRow: View {
    let title: String
    let subtitle: String?
    let imageURL: URL?
    let pinned: Bool
    let play: () -> Void
    let open: () -> Void
    let togglePin: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            CoverPlayButton(imageURL: imageURL, size: 32, showPlay: hovering, title: title, play: play)
            Button(action: open) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .font(.system(size: 13))
                            .lineLimit(1)
                        if let subtitle {
                            Text(subtitle)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Show the songs in \(title)")

            Button {
                withAnimation(.snappy(duration: 0.2)) { togglePin() }
            } label: {
                Image(systemName: pinned ? "pin.fill" : "pin")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(pinned ? Theme.focus : Color.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(pinned || hovering ? 1 : 0.5)
            .help(pinned ? "Unpin" : "Pin to your playlists")
            .accessibilityLabel(pinned ? "Unpin \(title)" : "Pin \(title)")

            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering ? Theme.control : .clear))
        .onHover { hovering = $0 }
    }
}

/// A pinned playlist. Click to play it; the Sessions pill marks the one a
/// session starts with; right-click for the rest.
struct PlaylistRow: View {
    let playlist: SavedPlaylist
    let isFocus: Bool
    let isPlaying: Bool
    let play: () -> Void
    let open: () -> Void
    let toggleFocus: () -> Void
    let remove: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            CoverPlayButton(imageURL: playlist.imageURL, size: 38, showPlay: hovering && !isPlaying,
                            title: playlist.title, play: play)
            Button(action: open) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(playlist.title)
                            .font(.system(size: 13, weight: isPlaying ? .semibold : .regular))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        subtitle
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(playlist.title)
            .accessibilityLabel("Show the songs in \(playlist.title)")

            SessionsPill(isOn: isFocus, visible: isFocus || hovering, action: toggleFocus)

            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering ? Theme.control : .clear))
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Play now", action: play)
            Button("Show songs", action: open)
            Button(isFocus ? "Don't play with sessions" : "Play with sessions", action: toggleFocus)
            Divider()
            Button("Remove \(playlist.title)", role: .destructive, action: remove)
        }
    }

    @ViewBuilder private var subtitle: some View {
        if isPlaying {
            Label("Playing", systemImage: "waveform")
                .symbolEffect(.variableColor.iterative)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.focus)
        } else {
            Text(playlist.uri.contains(":album:") ? "Album" : "Playlist")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }
}

/// A playlist or album to show the songs of.
struct PlaylistRef: Equatable {
    let uri: String
    let title: String
    let imageURL: URL?

    var isAlbum: Bool { uri.contains(":album:") }
    var kind: String { isAlbum ? String(localized: "Album") : String(localized: "Playlist") }
}

/// A cover that plays its playlist when clicked, with a play mark on hover.
struct CoverPlayButton: View {
    let imageURL: URL?
    let size: CGFloat
    let showPlay: Bool
    let title: String
    let play: () -> Void

    var body: some View {
        Button(action: play) {
            Group {
                if let imageURL {
                    PlaylistCover(url: imageURL, size: size)
                } else {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Theme.control)
                        .frame(width: size, height: size)
                        .overlay(Image(systemName: "music.note.list")
                            .font(.system(size: size * 0.36))
                            .foregroundStyle(.secondary))
                }
            }
            .overlay {
                if showPlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(.black.opacity(0.35))
                    Image(systemName: "play.fill")
                        .font(.system(size: size * 0.34, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Play \(title)")
        .accessibilityLabel("Play \(title)")
    }
}

/// A playlist's songs, opened from the list: cover, name and count with
/// Play and Sessions (or Pin), then the numbered songs. Click a song to
/// play it and the rest of the playlist after it; the one playing is
/// marked.
struct PlaylistDetail: View {
    @Bindable var music: FocusMusic
    let ref: PlaylistRef
    let inSession: Bool
    let back: () -> Void

    @State private var list: TrackList?
    @State private var hovered: String?
    /// For a playlist Spotify won't list: what's coming up while it plays.
    @State private var upNext: [PlaylistTrack]?

    /// `songs` shows a list straight away (previews); the view loads its own.
    init(music: FocusMusic, ref: PlaylistRef, inSession: Bool, songs: TrackList? = nil, back: @escaping () -> Void) {
        self.music = music
        self.ref = ref
        self.inSession = inSession
        self.back = back
        _list = State(initialValue: songs)
    }

    private var service: MusicService { MusicService.of(uri: ref.uri) }
    private var isPlayingThis: Bool { music.playingContext(for: service) == ref.uri }
    private var playingID: String? {
        isPlayingThis ? music.player(for: service).nowPlaying?.trackID : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: back) {
                Label("Playlists", systemImage: "chevron.left")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.focus)
            }
            .buttonStyle(.plain)

            HStack(alignment: .top, spacing: 12) {
                PlaylistCover(url: ref.imageURL, size: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(ref.title)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(countLine)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        Button {
                            music.play(ref.uri, inSession: inSession)
                        } label: {
                            Label("Play", systemImage: "play.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .frame(height: 22)
                                .background(Capsule().fill(Theme.focusFill))
                        }
                        .buttonStyle(.plain)
                        if music.isPinned(ref.uri) {
                            SessionsPill(isOn: music.selectedURI == ref.uri, visible: true) {
                                let picking = music.selectedURI != ref.uri
                                withAnimation(.snappy(duration: 0.2)) { music.select(picking ? ref.uri : nil) }
                                if picking { music.player(for: service).requestPermission() }
                            }
                        } else {
                            Button {
                                withAnimation(.snappy(duration: 0.2)) { pin() }
                            } label: {
                                Label(String(localized: "Pin", comment: "Verb: keep this playlist in your list"), systemImage: "pin")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Theme.focus)
                                    .padding(.horizontal, 10)
                                    .frame(height: 22)
                                    .background(Capsule().strokeBorder(Theme.separator, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 2)
                }
                Spacer(minLength: 0)
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 1) {
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 120, idealHeight: 150, maxHeight: .infinity, alignment: .top)
        }
        .task(id: "\(ref.uri)|\(music.spotifyAccount.isSignedIn)") {
            list = await music.tracks(of: ref.uri)
        }
        // Up next changes with every song; re-read it when the song does.
        .task(id: "\(ref.uri)|\(isPlayingThis)|\(playingID ?? "")|\(list == .notShared)") {
            guard list == .notShared, isPlayingThis else {
                upNext = nil
                return
            }
            upNext = await music.spotifyAccount.upNext()
        }
    }

    @ViewBuilder private var content: some View {
        switch list {
        case nil:
            ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 12)
        case .tracks(let tracks) where tracks.isEmpty:
            note(ref.isAlbum ? String(localized: "No songs in this album.") : String(localized: "No songs in this playlist."))
        case .tracks(let tracks):
            ForEach(Array(tracks.enumerated()), id: \.offset) { index, track in
                trackRow(index + 1, track)
            }
        case .notShared:
            notSharedContent
        case .needsSignIn:
            note(String(localized: "Sign in to Spotify to see the songs. Play works without it."))
            if !music.spotifyAccount.signingIn {
                Button("Sign in with Spotify") { Task { await music.spotifyAccount.signIn() } }
                    .font(.system(size: 11))
                    .padding(.horizontal, 6)
            }
        case .notAuthorized:
            note(String(localized: "FocusGuard isn't allowed to control Music. Allow it in Privacy & Security › Automation."))
        case .failed:
            note(String(localized: "Couldn't load the songs."))
            Button("Try again") {
                Task {
                    list = nil
                    list = await music.tracks(of: ref.uri)
                }
            }
            .font(.system(size: 11))
            .padding(.horizontal, 6)
        }
    }

    /// Spotify won't list a playlist the user doesn't own, but while it
    /// plays, the song and what's queued after it can be shown.
    @ViewBuilder private var notSharedContent: some View {
        let account = music.spotifyAccount
        if isPlayingThis, let current = music.spotify.nowPlaying {
            sectionLabel(String(localized: "Now playing"))
            trackRow(nil, PlaylistTrack(id: current.trackID, title: current.title, artist: current.artist,
                                        duration: current.duration))
            if let upNext, !upNext.isEmpty {
                sectionLabel(String(localized: "Up next"))
                ForEach(Array(upNext.prefix(20).enumerated()), id: \.offset) { index, track in
                    trackRow(index + 1, track)
                }
            }
            note(String(localized: "Spotify only lists every song of playlists you made, so this shows what's coming up."))
        } else if account.needsMoreAccess {
            note(String(localized: "Spotify only lists every song of playlists you made. Sign in again to see what's playing and up next while this one plays."))
            reconsentButton
        } else {
            note(String(localized: "Spotify only lists every song of playlists you made. Play it to see what's coming up."))
        }
    }

    private var reconsentButton: some View {
        Button("Sign in again") { Task { await music.spotifyAccount.signIn() } }
            .font(.system(size: 11))
            .padding(.horizontal, 6)
            .disabled(music.spotifyAccount.signingIn)
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.top, 8)
            .padding(.bottom, 2)
    }

    private func trackRow(_ number: Int?, _ track: PlaylistTrack) -> some View {
        let playing = track.id == playingID
        let isHovered = hovered == track.id
        return Button {
            music.play(track: track.id, in: ref.uri, inSession: inSession)
        } label: {
            HStack(spacing: 10) {
                Group {
                    if playing {
                        Image(systemName: "waveform")
                            .symbolEffect(.variableColor.iterative, isActive: music.player(for: service).nowPlaying?.isPlaying == true)
                            .foregroundStyle(Theme.focus)
                    } else if isHovered {
                        Image(systemName: "play.fill")
                            .foregroundStyle(.primary)
                    } else if let number {
                        Text("\(number)")
                            .foregroundStyle(.tertiary)
                    }
                }
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .frame(width: 22, alignment: .trailing)
                VStack(alignment: .leading, spacing: 1) {
                    Text(track.title)
                        .font(.system(size: 12.5, weight: playing ? .semibold : .regular))
                        .foregroundStyle(playing ? Theme.focus : Color.primary)
                        .lineLimit(1)
                    if !track.artist.isEmpty {
                        Text(track.artist)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if track.duration > 0 {
                    Text(SeekMath.label(track.duration))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(isHovered ? Theme.control : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? track.id : (hovered == track.id ? nil : hovered) }
        .help("Play \(track.title)")
        .accessibilityLabel(playing ? "\(track.title), \(track.artist), playing" : "\(track.title), \(track.artist)")
    }

    private var countLine: String {
        guard case .tracks(let tracks) = list else { return ref.kind }
        let songs = String(localized: "\(tracks.count) songs", comment: "Plural on count: 1 song / 2 songs")
        let total = tracks.reduce(0) { $0 + $1.duration }
        return [ref.kind, songs, PlaylistDetail.length(total)].compactMap { $0 }.joined(separator: " · ")
    }

    /// "1 hr 12 min", "42 min"; nil when unknown.
    static func length(_ seconds: TimeInterval) -> String? {
        let minutes = Int((seconds / 60).rounded())
        guard minutes > 0 else { return nil }
        return minutes >= 60
            ? String(localized: "\(minutes / 60) hr \(minutes % 60) min", comment: "Compact duration")
            : String(localized: "\(minutes) min", comment: "Compact minutes")
    }

    private func pin() {
        switch service {
        case .spotify:
            music.pin(SpotifyAccount.Item(uri: ref.uri, name: ref.title, subtitle: ref.kind, imageURL: ref.imageURL))
        case .appleMusic:
            if let id = AppleMusicLibrary.persistentID(from: ref.uri) {
                music.pin(AppleMusicLibrary.Playlist(persistentID: id, name: ref.title))
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
    }
}

/// "Sessions": on for the playlist a session starts with. Shown on hover
/// for the others.
struct SessionsPill: View {
    let isOn: Bool
    let visible: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: isOn ? "checkmark" : "plus")
                    .font(.system(size: 8, weight: .bold))
                Text("Sessions")
                    .font(.system(size: 10.5, weight: .semibold))
            }
            .foregroundStyle(isOn ? Theme.focus : Color.secondary)
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(Capsule().fill(isOn ? Theme.focusTint : Color.clear))
            .overlay(Capsule().strokeBorder(isOn ? Color.clear : Theme.separator, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(visible ? 1 : 0)
        .help(isOn ? "Plays when a session starts. Click to stop." : "Play this when a session starts")
        .accessibilityLabel(isOn ? "Plays with sessions" : "Play with sessions")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - Cover

/// A playlist cover or album artwork from Spotify, with a quiet placeholder
/// while it loads or when there isn't one.
struct PlaylistCover: View {
    let url: URL?
    var size: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size > 100 ? 12 : (size > 40 ? 8 : 6), style: .continuous)
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().aspectRatio(contentMode: .fill)
            } else {
                Theme.control.overlay(
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.32))
                        .foregroundStyle(.tertiary)
                )
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.moduleStroke, lineWidth: 0.5))
        .accessibilityHidden(true)
    }
}
