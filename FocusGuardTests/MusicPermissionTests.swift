import XCTest
@testable import FocusGuard

/// macOS asks "FocusGuard wants access to control Music" the first time
/// anything is read from it. Only something the user does with music may
/// bring that up, never a session starting while Music happens to be open.
@MainActor
final class MusicPermissionTests: XCTestCase {
    private let suite = "music-permission-tests"
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    /// They run inside the app, on the Mac of whoever runs them: no test may
    /// open or play anything in the real Music, or make macOS ask about it.
    func testNoTestReachesAnotherApp() async {
        let answer = await AppleScript.run("return \"ran\"")
        XCTAssertEqual(answer, .failed)
    }

    func testNothingIsReadUntilTheUserDoesSomethingWithMusic() {
        let player = MusicPlayer(service: .appleMusic, defaults: defaults)
        XCTAssertFalse(player.isUsed)
        player.refresh()
        XCTAssertFalse(player.isUsed, "Reading in the background isn't using it")
        XCTAssertNil(player.nowPlaying)
    }

    func testOnceUsedItStaysUsedForThatAppOnly() {
        MusicPlayer(service: .spotify, defaults: defaults).noteUsed()
        XCTAssertTrue(MusicPlayer(service: .spotify, defaults: defaults).isUsed, "After a relaunch too")
        XCTAssertFalse(MusicPlayer(service: .appleMusic, defaults: defaults).isUsed)
    }

    func testSomeoneWithASavedPlaylistNoticesNothing() throws {
        let saved = [SavedPlaylist(uri: "spotify:playlist:37i9dQZF1DWWQRwui0ExPn", title: "Quiet piano", imageURL: nil)]
        defaults.set(try JSONEncoder().encode(saved), forKey: SettingsKeys.Music.playlists)
        let music = FocusMusic(defaults: defaults, spotifyAccount: SpotifyAccount(keychain: MemoryTokenStore(nil), defaults: defaults))
        XCTAssertTrue(music.spotify.isUsed)
        XCTAssertFalse(music.appleMusic.isUsed)
    }

    /// Unit tests run inside the app: a real read asks the user for a password.
    func testTestsNeverReachTheKeychain() {
        XCTAssertTrue(UITestMode.staysOutOfKeychain)
        XCTAssertNil(KeychainTokenStore().read())
    }
}
