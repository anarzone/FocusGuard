import XCTest
import AppKit
@testable import FocusGuard

@MainActor
final class FocusMusicTests: XCTestCase {
    // MARK: - Share links

    func testShareLinksBecomeURIs() {
        XCTAssertEqual(SpotifyLink.uri(from: "https://open.spotify.com/playlist/37i9dQZF1DWWQRwui0ExPn?si=abc123"),
                       "spotify:playlist:37i9dQZF1DWWQRwui0ExPn")
        XCTAssertEqual(SpotifyLink.uri(from: "  https://open.spotify.com/intl-de/album/4aawyAB9vmqN3uQ7FjRGTy \n"),
                       "spotify:album:4aawyAB9vmqN3uQ7FjRGTy")
        XCTAssertEqual(SpotifyLink.uri(from: "spotify:playlist:37i9dQZF1DWWQRwui0ExPn"),
                       "spotify:playlist:37i9dQZF1DWWQRwui0ExPn")
    }

    func testOtherLinksAreRejected() {
        XCTAssertNil(SpotifyLink.uri(from: "https://open.spotify.com/track/4uLU6hMCjMI75M1A2tKUQC"))   // a single track
        XCTAssertNil(SpotifyLink.uri(from: "https://example.com/playlist/37i9dQZF1DWWQRwui0ExPn"))
        XCTAssertNil(SpotifyLink.uri(from: "spotify:playlist:abc\" to quit"))                          // can't reach a script
        XCTAssertNil(SpotifyLink.uri(from: "lofi beats"))
    }

    func testURIsMapBackToWebLinksForThePreview() {
        XCTAssertEqual(SpotifyLink.webURL(for: "spotify:playlist:37i9dQZF1DWWQRwui0ExPn")?.absoluteString,
                       "https://open.spotify.com/playlist/37i9dQZF1DWWQRwui0ExPn")
        XCTAssertNil(SpotifyLink.webURL(for: "lofi"))
    }

    // MARK: - "45 min with your music"

    private func music(_ uris: [String], selected: String?) throws -> FocusMusic {
        let suite = "FocusMusicTests-\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        defaults.set(try JSONEncoder().encode(uris.map { SavedPlaylist(uri: $0, title: $0, imageURL: nil) }), forKey: SettingsKeys.Music.playlists)
        defaults.set(selected, forKey: SettingsKeys.Music.selected)
        return FocusMusic(defaults: defaults)
    }

    /// Apple Music is on every Mac, so these count as playable.
    func testWithYourMusicMeansTheSessionsPlaylistOrTheOneSavedLast() throws {
        let first = "applemusic:playlist:1", last = "applemusic:playlist:2"
        XCTAssertEqual(try music([first, last], selected: first).asked?.uri, first)
        XCTAssertEqual(try music([first, last], selected: nil).asked?.uri, last, "None picked for sessions: a saved one is still their music")
        XCTAssertNil(try music([], selected: nil).asked, "Then the button doesn't promise any")
    }

    func testWhatAlreadyPlaysStays() async throws {
        let focus = try music(["applemusic:playlist:1"], selected: nil)
        focus.isPlaying = { _ in true }
        await focus.playAsAsked()
        XCTAssertFalse(focus.sessionOwnsPlayback, "So ending the session doesn't pause it either")
        XCTAssertNil(focus.player(for: .appleMusic).lastStartedURI)
    }

    // MARK: - Reading Spotify

    func testReadsTheCurrentTrack() throws {
        let output = ["playing", "Snowman", "WYS", "Snowman", "https://i.scdn.co/image/abc", "171000", "72,5"]
            .joined(separator: "\t")
        let track = try XCTUnwrap(MusicScripts.parse(output, readAt: Date(timeIntervalSince1970: 0)))
        XCTAssertEqual(track.title, "Snowman")
        XCTAssertEqual(track.artist, "WYS")
        XCTAssertEqual(track.duration, 171)          // milliseconds from Spotify
        XCTAssertEqual(track.position, 72.5)         // comma decimal from the locale
        XCTAssertTrue(track.isPlaying)
        XCTAssertEqual(track.artworkURL?.host, "i.scdn.co")
    }

    func testReadsShuffleRepeatAndVolume() throws {
        let output = ["paused", "Snowman", "WYS", "Snowman", "", "171000", "0", "true", "false", "64"]
            .joined(separator: "\t")
        let track = try XCTUnwrap(MusicScripts.parse(output, readAt: .now))
        XCTAssertFalse(track.isPlaying)
        XCTAssertTrue(track.shuffling)
        XCTAssertFalse(track.repeating)
        XCTAssertEqual(track.volume, 64)
    }

    // MARK: - Timeline

    func testDraggingTheTimelinePicksATimeAlongTheTrack() {
        XCTAssertEqual(SeekMath.time(at: 75, width: 300, duration: 200), 50)
        XCTAssertEqual(SeekMath.time(at: -20, width: 300, duration: 200), 0)     // dragged past the start
        XCTAssertEqual(SeekMath.time(at: 900, width: 300, duration: 200), 200)   // and past the end
        XCTAssertEqual(SeekMath.label(171), "2:51")
        XCTAssertEqual(SeekMath.label(3725), "1:02:05")
    }

    func testTrackSummaryReadsAsSongByArtist() {
        var track = NowPlaying(title: "Awake", artist: "Tycho", album: "Awake", artworkURL: nil,
                               duration: 280, position: 0, isPlaying: true, readAt: .now)
        XCTAssertEqual(track.summary, "Awake by Tycho")
        track.artist = ""
        XCTAssertEqual(track.summary, "Awake")
    }

    func testStoppedOrEmptyMeansNothingPlaying() {
        XCTAssertNil(MusicScripts.parse("stopped", readAt: .now))
        XCTAssertNil(MusicScripts.parse("", readAt: .now))
    }

    func testPositionRunsOnWhilePlayingAndHoldsWhilePaused() {
        let start = Date(timeIntervalSince1970: 0)
        var track = NowPlaying(title: "a", artist: "b", album: "c", artworkURL: nil,
                               duration: 100, position: 40, isPlaying: true, readAt: start)
        XCTAssertEqual(track.position(at: start.addingTimeInterval(5)), 45)
        XCTAssertEqual(track.position(at: start.addingTimeInterval(500)), 100)
        track.isPlaying = false
        XCTAssertEqual(track.position(at: start.addingTimeInterval(5)), 40)
    }

    // MARK: - Apple Music

    func testLibraryPlaylistsParseAndBadLinesAreSkipped() {
        let text = "A1B2C3D4E5F60718\tDeep Focus\nNOTHEX!!\tBroken\n0011223344556677\tRain & Piano\n\n9999\t  "
        let playlists = AppleMusicLibrary.parsePlaylists(text)
        XCTAssertEqual(playlists.map(\.name), ["Deep Focus", "Rain & Piano"])
        XCTAssertEqual(playlists.first?.uri, "applemusic:playlist:A1B2C3D4E5F60718")
    }

    func testSearchMatchesEveryWordInAnyOrder() {
        let playlists = [AppleMusicLibrary.Playlist(persistentID: "01", name: "Deep Focus Piano"),
                         AppleMusicLibrary.Playlist(persistentID: "02", name: "Morning Run"),
                         AppleMusicLibrary.Playlist(persistentID: "03", name: "piano for focus")]
        XCTAssertEqual(AppleMusicLibrary.filter(playlists, by: "focus PIANO").map(\.persistentID), ["01", "03"])
        XCTAssertEqual(AppleMusicLibrary.filter(playlists, by: "  ").count, 3)
        XCTAssertTrue(AppleMusicLibrary.filter(playlists, by: "jazz").isEmpty)
    }

    func testOnlyWellFormedIdsReachAScript() {
        XCTAssertEqual(AppleMusicLibrary.persistentID(from: "applemusic:playlist:A1B2C3"), "A1B2C3")
        XCTAssertNil(AppleMusicLibrary.persistentID(from: "applemusic:playlist:A1\" to quit"))
        XCTAssertNil(AppleMusicLibrary.persistentID(from: "spotify:playlist:A1B2C3"))
        XCTAssertNil(MusicScripts.play("applemusic:playlist:", on: .appleMusic))
        XCTAssertEqual(MusicScripts.play("applemusic:playlist:A1B2C3", on: .appleMusic),
                       "tell application \"Music\" to play (first user playlist whose persistent ID is \"A1B2C3\")")
    }

    func testSavedPlaylistsKnowTheirApp() {
        XCTAssertEqual(MusicService.of(uri: "applemusic:playlist:A1"), .appleMusic)
        XCTAssertEqual(MusicService.of(uri: "spotify:album:x"), .spotify)
    }

    func testAppleMusicReadsParseWithSecondsDurations() throws {
        let output = ["playing", "Weightless", "Marconi Union", "Weightless", "", "480,6", "12,5", "false", "true", "70"]
            .joined(separator: "\t")
        let track = try XCTUnwrap(MusicScripts.parse(output, readAt: .now))
        XCTAssertEqual(track.duration, 480.6, accuracy: 0.01)
        XCTAssertNil(track.artworkURL)
        XCTAssertTrue(track.repeating)
    }

    /// Compiling reads Music's dictionary without sending it anything, so
    /// this catches script typos without a permission prompt.
    func testAppleMusicScriptsCompile() throws {
        let scripts = [MusicScripts.read(.appleMusic), MusicScripts.state(.appleMusic),
                       MusicScripts.play("applemusic:playlist:A1B2C3", on: .appleMusic) ?? "",
                       MusicScripts.tell(.appleMusic, MusicScripts.toggleShuffle(.appleMusic)),
                       MusicScripts.tell(.appleMusic, MusicScripts.setRepeat(true, .appleMusic)),
                       MusicScripts.tell(.appleMusic, "set sound volume to 40"),
                       MusicScripts.tell(.appleMusic, "set player position to 12.0"),
                       AppleMusicLibrary.listScript,
                       AppleMusicLibrary.tracksScript(persistentID: "A1B2C3"),
                       MusicScripts.play(track: "D4E5F6", in: "applemusic:playlist:A1B2C3", on: .appleMusic) ?? ""]
        for source in scripts {
            let script = try XCTUnwrap(NSAppleScript(source: source))
            var error: NSDictionary?
            XCTAssertTrue(script.compileAndReturnError(&error), "\(source)\n\(String(describing: error))")
        }
    }

    /// Same check against Spotify's dictionary, where Spotify is installed.
    func testSpotifyScriptsCompile() throws {
        try XCTSkipIf(NSWorkspace.shared.urlForApplication(withBundleIdentifier: MusicService.spotify.bundleID) == nil,
                      "Spotify isn't installed")
        let scripts = [MusicScripts.read(.spotify), MusicScripts.state(.spotify),
                       MusicScripts.play("spotify:playlist:37i9dQZF1DWWQRwui0ExPn", on: .spotify) ?? "",
                       MusicScripts.play(track: "spotify:track:4uLU6hMCjMI75M1A2tKUQC",
                                         in: "spotify:playlist:37i9dQZF1DWWQRwui0ExPn", on: .spotify) ?? "",
                       MusicScripts.tell(.spotify, MusicScripts.toggleShuffle(.spotify)),
                       MusicScripts.tell(.spotify, MusicScripts.setRepeat(true, .spotify))]
        for source in scripts {
            let script = try XCTUnwrap(NSAppleScript(source: source))
            var error: NSDictionary?
            XCTAssertTrue(script.compileAndReturnError(&error), "\(source)\n\(String(describing: error))")
        }
    }

    // MARK: - Playlist songs

    func testMusicSongListsParseAndBadLinesAreSkipped() {
        let text = "D4E5F60718293A4B\tAwake\tTycho\t280,5\nNOTHEX\tBroken\tX\t10\n0011AABB\tUntitled\t\t0"
        let tracks = AppleMusicLibrary.parseTracks(text)
        XCTAssertEqual(tracks.map(\.title), ["Awake", "Untitled"])
        XCTAssertEqual(tracks.first?.duration ?? 0, 280.5, accuracy: 0.01)
        XCTAssertEqual(tracks.last?.artist, "")
    }

    func testPlayingASongInItsPlaylistOnlyTakesWellFormedIds() {
        XCTAssertEqual(MusicScripts.play(track: "spotify:track:4uLU6hMCjMI75M1A2tKUQC",
                                         in: "spotify:playlist:37i9dQZF1DWWQRwui0ExPn", on: .spotify),
                       "tell application \"Spotify\" to play track \"spotify:track:4uLU6hMCjMI75M1A2tKUQC\" "
                       + "in context \"spotify:playlist:37i9dQZF1DWWQRwui0ExPn\"")
        XCTAssertNil(MusicScripts.play(track: "spotify:track:abc\" to quit", in: "spotify:playlist:x1", on: .spotify))
        XCTAssertNil(MusicScripts.play(track: "spotify:local:a:b:c:1", in: "spotify:playlist:x1", on: .spotify))
        XCTAssertNotNil(MusicScripts.play(track: "spotify:episode:abc123", in: "spotify:playlist:x1", on: .spotify))
        XCTAssertNil(MusicScripts.play(track: "ZZZ", in: "applemusic:playlist:A1B2", on: .appleMusic))
        XCTAssertNil(MusicScripts.play(track: "D4E5", in: "spotify:playlist:x1", on: .appleMusic))
    }

    func testReadsCarryTheSongIdToMarkItInTheList() throws {
        let output = ["playing", "Awake", "Tycho", "Awake", "", "280000", "3", "false", "false", "50",
                      "spotify:track:4uLU6hMCjMI75M1A2tKUQC"].joined(separator: "\t")
        XCTAssertEqual(try XCTUnwrap(MusicScripts.parse(output, readAt: .now)).trackID, "spotify:track:4uLU6hMCjMI75M1A2tKUQC")
    }

    func testPlaylistLengthReadsInHoursAndMinutes() {
        XCTAssertEqual(PlaylistDetail.length(42 * 60), "42 min")
        XCTAssertEqual(PlaylistDetail.length(72 * 60 + 20), "1 hr 12 min")
        XCTAssertNil(PlaylistDetail.length(0))
    }

    // MARK: - Saved playlists

    private func makeDefaults() -> UserDefaults {
        let name = "FocusMusicTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    private func seed(_ defaults: UserDefaults, _ playlists: [SavedPlaylist]) {
        defaults.set(try? JSONEncoder().encode(playlists), forKey: SettingsKeys.Music.playlists)
    }

    func testPicksPersistAndRemovingThePickedOneMeansNoMusic() {
        let defaults = makeDefaults()
        seed(defaults, [SavedPlaylist(uri: "spotify:playlist:a1", title: "lofi beats", imageURL: nil),
                        SavedPlaylist(uri: "spotify:playlist:b2", title: "Deep focus", imageURL: nil)])
        let music = FocusMusic(defaults: defaults)
        XCTAssertEqual(music.playlists.count, 2)
        XCTAssertNil(music.selected)

        music.select("spotify:playlist:b2")
        XCTAssertEqual(FocusMusic(defaults: defaults).selected?.title, "Deep focus")

        music.remove("spotify:playlist:b2")
        XCTAssertNil(music.selected)
        XCTAssertEqual(FocusMusic(defaults: defaults).playlists.map(\.title), ["lofi beats"])
    }

    func testAddingRejectsOtherLinksAndPicksOnesAlreadySaved() async {
        let defaults = makeDefaults()
        seed(defaults, [SavedPlaylist(uri: "spotify:playlist:a1", title: "lofi beats", imageURL: nil)])
        let music = FocusMusic(defaults: defaults)

        let rejected = await music.add(link: "https://example.com")
        XCTAssertEqual(rejected, .notALink)
        let again = await music.add(link: "https://open.spotify.com/playlist/a1?si=x")
        XCTAssertEqual(again, .alreadySaved)
        XCTAssertEqual(music.selected?.title, "lofi beats")
        XCTAssertEqual(music.playlists.count, 1)
    }

    func testSessionsWithoutAFocusPlaylistLeaveMusicAlone() {
        let music = FocusMusic(defaults: makeDefaults())
        music.sessionStarted()
        XCTAssertFalse(music.sessionOwnsPlayback)
        music.sessionPaused()
        music.sessionEnded()
        XCTAssertFalse(music.sessionOwnsPlayback)
    }
}
