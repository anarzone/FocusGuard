import AppKit
import SwiftUI
import XCTest
@testable import FocusGuard

/// Every page takes its colours from `Theme`, so what can be read here can be
/// read everywhere.
@MainActor
final class ThemeTests: XCTestCase {
    private func rgb(_ color: Color, dark: Bool) throws -> [Double] {
        var out: NSColor?
        try XCTUnwrap(NSAppearance(named: dark ? .darkAqua : .aqua)).performAsCurrentDrawingAppearance {
            out = NSColor(color).usingColorSpace(.sRGB)
        }
        let c = try XCTUnwrap(out)
        return [c.redComponent, c.greenComponent, c.blueComponent].map(Double.init)
    }

    private func contrast(_ a: Color, _ b: Color, dark: Bool) throws -> Double {
        func luminance(_ rgb: [Double]) -> Double {
            let l = rgb.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
        }
        let (x, y) = (luminance(try rgb(a, dark: dark)), luminance(try rgb(b, dark: dark)))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    func testTextCanBeReadOnThePageAndOnItsCards() throws {
        let inks: [(String, Color)] = [("primary", Theme.primaryText), ("secondary", Theme.secondaryText), ("tertiary", Theme.tertiaryText),
                                       ("body", Theme.bodyText), ("link", Theme.link), ("drift", Theme.distractionInk), ("erase", Theme.destructive)]
        for dark in [false, true] {
            for (name, ink) in inks {
                for (place, ground) in [("page", Theme.windowBackground), ("card", Theme.windowCard)] {
                    XCTAssertGreaterThanOrEqual(try contrast(ink, ground, dark: dark), 4.5, "\(name) on the \(place), dark: \(dark)")
                }
            }
        }
    }

    func testLabelsCanBeReadOnFilledControls() throws {
        for dark in [false, true] {
            XCTAssertGreaterThanOrEqual(try contrast(.white, Theme.focusFill, dark: dark), 4.5)
            XCTAssertGreaterThanOrEqual(try contrast(Theme.choiceText, Theme.choiceFill, dark: dark), 4.5)
            XCTAssertGreaterThanOrEqual(try contrast(DayButton.ink, RidgeSky.sun, dark: dark), 4.5)
            for kind in Classification.allCases {
                XCTAssertGreaterThanOrEqual(try contrast(CategoryControl.ink(kind), CategoryControl.fill(kind), dark: dark), 4.4, "\(kind)")
            }
        }
    }

    /// The screens that take over write on the sky, as it is and with the sun
    /// gone, and on the water.
    func testTheTakeoverScreensCanBeReadAtAnyHour() throws {
        func over(_ top: Color, _ ground: Color) throws -> Color {
            let c = try XCTUnwrap(NSColor(top).usingColorSpace(.sRGB)), below = try rgb(ground, dark: false), a = Double(c.alphaComponent)
            let mixed = zip([c.redComponent, c.greenComponent, c.blueComponent].map(Double.init), below).map { $0 * a + $1 * (1 - a) }
            return Color(red: mixed[0], green: mixed[1], blue: mixed[2])
        }
        for (name, sky) in [("day", RidgeSky.day), ("gold", .gold), ("night", .night)] {
            let dusk = sky.dusk
            for (place, ground) in [("sky", sky.top), ("low sky", sky.bottom), ("dusk", try over(dusk[0].color, sky.top)),
                                    ("low dusk", try over(dusk[dusk.count - 1].color, sky.bottom)), ("water", sky.water),
                                    ("button", try over(sky.button, sky.water)), ("waiting button", try over(sky.waitingButton, sky.water))] {
                XCTAssertGreaterThanOrEqual(try contrast(sky.ink, ground, dark: false), 4.5, "\(name): \(place)")
            }
        }
    }
}
