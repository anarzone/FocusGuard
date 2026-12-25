import XCTest
@testable import FocusGuard

/// macOS asks "FocusGuard wants access to control Music" once per app. Only
/// something the user does with music may bring that up.
@MainActor
final class MusicPermissionTests: XCTestCase {
    private var looks = 0

    private func player(allowed: Bool) -> MusicPlayer {
        let player = MusicPlayer(service: .appleMusic)
        player.isAllowedToRead = { [unowned self] bundleID in
            XCTAssertEqual(bundleID, MusicService.appleMusic.bundleID)
            looks += 1
            return allowed
        }
        return player
    }

    func testReadingInTheBackgroundStopsWhereMacOSWouldAsk() async {
        let player = player(allowed: false)
        let first = await player.mayRead(asking: false), second = await player.mayRead(asking: false)
        XCTAssertFalse(first)
        XCTAssertFalse(second)
        XCTAssertEqual(looks, 2, "Looked up again: the user may have allowed it since")
    }

    func testOnceAllowedItReadsWithoutLookingAgain() async {
        let player = player(allowed: true)
        let first = await player.mayRead(asking: false), second = await player.mayRead(asking: false)
        XCTAssertTrue(first && second)
        XCTAssertEqual(looks, 1)
    }

    func testOpeningTheMusicPaneMayAsk() async {
        let mayAsk = await player(allowed: false).mayRead(asking: true)
        XCTAssertTrue(mayAsk)
        XCTAssertEqual(looks, 0)
    }
}
