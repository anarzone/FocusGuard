import XCTest
@testable import FocusGuard

@MainActor
final class FaviconLoaderTests: XCTestCase {
    /// Views ask for an icon while they draw. Announcing a change right then
    /// is "not allowed, this will cause undefined behavior", says SwiftUI.
    func testASavedIconComesWithoutAnnouncingAChange() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FaviconLoaderTests-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let loader = FaviconLoader(cacheDir: folder)
        let pixel = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1, bitsPerSample: 8, samplesPerPixel: 4,
                                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        try XCTUnwrap(pixel.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent("example.org.png"))
        var changes = 0
        let watching = loader.objectWillChange.sink { changes += 1 }
        XCTAssertNotNil(loader.image(for: "example.org"))
        XCTAssertNotNil(loader.image(for: "example.org"), "And again, from memory")
        XCTAssertEqual(changes, 0)
        withExtendedLifetime(watching) {}
    }
}
