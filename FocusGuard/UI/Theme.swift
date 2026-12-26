import SwiftUI

/// The colours every page shares, from the mountains (`RidgeSky`): navy and
/// blue for the user's own work, orange-red for what pulled them away, gold
/// only for the one thing to press. `ThemeTests` measures that text can be
/// read on them.
enum Theme {
    // MARK: - Classifications

    // The pair stays apart for red- and green-blind eyes in both modes.
    // Drift is weak on light surfaces, so it always ships with a label.
    static let focus = dynamicColor(light: hex(0x22396A), dark: hex(0x6F98F5))
    /// Fill for controls with white labels: prominent buttons, picked pills.
    static let focusFill = dynamicColor(light: hex(0x10222E), dark: hex(0x3A5BA8))
    static let neutral = dynamicColor(light: hex(0x8A97A6), dark: hex(0x8C9BB0))
    static let distraction = dynamicColor(light: hex(0xE8573A), dark: hex(0xE8573A))
    /// Drift dark enough for glyphs and small marks on light glass.
    static let distractionInk = dynamicColor(light: hex(0xC23E22), dark: hex(0xFF8A6B))
    static let warning = Color(red: 255/255, green: 159/255, blue: 10/255)  // #FF9F0A

    // MARK: - Tints (16-22% alpha of the base)

    static let focusTint = dynamicColor(light: hex(0x22396A).opacity(0.10), dark: hex(0x6F98F5).opacity(0.20))
    static let neutralTint = dynamicColor(light: hex(0x8A97A6).opacity(0.20), dark: hex(0x8C9BB0).opacity(0.22))
    static let distractionTint = dynamicColor(light: hex(0xE8573A).opacity(0.12), dark: hex(0xE8573A).opacity(0.20))

    // MARK: - Menu glass

    /// "Other" minutes in the session grid — monochrome, never a hue.
    static let other = dynamicColor(light: hex(0x10222E).opacity(0.24), dark: Color.white.opacity(0.30))
    /// Rounded module sitting on the menu's glass.
    static let module = dynamicColor(
        light: Color.white.opacity(0.58),
        dark:  Color.white.opacity(0.07)
    )
    static let moduleStroke = dynamicColor(
        light: Color.black.opacity(0.06),
        dark:  Color.white.opacity(0.08)
    )
    /// The picked segment of a switch, raised off its track.
    static let segment = dynamicColor(
        light: Color.white,
        dark:  Color.white.opacity(0.2)
    )
    /// Circular control platters and secondary capsules.
    static let control = dynamicColor(light: hex(0x10222E).opacity(0.07), dark: Color.white.opacity(0.11))
    // MARK: - Window

    /// Main window backdrop behind the floating sidebar and cards.
    static let windowBackground = dynamicColor(light: Color.white, dark: hex(0x0F1A2C))
    /// Content cards in the main window.
    static let windowCard = dynamicColor(light: hex(0xF3F6F9), dark: hex(0x19263B))

    // MARK: - Text

    static let primaryText = dynamicColor(light: hex(0x10222E), dark: hex(0xF2F6FB))
    static let secondaryText = dynamicColor(light: hex(0x4E5D6C), dark: hex(0xA3B1C4))
    /// Small text that can be pressed.
    static let link = dynamicColor(light: hex(0x2B55B5), dark: hex(0x9DBBFF))

    // MARK: - Goal ring

    /// Focus inside sessions. Same as `focus`.
    static let goalInSession = focus
    /// Focus between sessions: lighter in light mode, darker in dark, so
    /// the two read apart by lightness, not only hue.
    static let goalBetweenSessions = dynamicColor(light: hex(0x9DB1DB), dark: hex(0x3F5F9F))

    // MARK: - Plan badges

    static let proBadge = dynamicColor(light: hex(0x22396A).opacity(0.10), dark: hex(0x6F98F5).opacity(0.22))
    static let proBadgeText = dynamicColor(light: hex(0x2B55B5), dark: hex(0xB9CEFF))
    static let freeBadge = dynamicColor(
        light: Color.black.opacity(0.07),
        dark:  Color.white.opacity(0.10)
    )
    static let freeBadgeText = dynamicColor(light: hex(0x33434F), dark: hex(0xD3DBE6))

    // MARK: - Kit

    /// Behind a category chip's dot and label.
    static let chip = dynamicColor(
        light: Color.black.opacity(0.05),
        dark:  Color.white.opacity(0.10)
    )
    /// A Pro feature a free user can't use yet: faint fill, dashed edge.
    static let lockedFill = dynamicColor(
        light: Color.white.opacity(0.36),
        dark:  Color.white.opacity(0.04)
    )
    static let lockedStroke = dynamicColor(
        light: Color.black.opacity(0.18),
        dark:  Color.white.opacity(0.20)
    )
    /// Only for destroying things (Erase…), never for focus or drift.
    static let destructive = dynamicColor(
        light: Color(red: 196/255, green: 0/255, blue: 26/255),      // #C4001A
        dark:  Color(red: 255/255, green: 105/255, blue: 97/255)     // #FF6961, 5.3:1 on cards
    )
    static let destructiveTint = dynamicColor(
        light: Color(red: 196/255, green: 0/255, blue: 26/255).opacity(0.10),
        dark:  Color(red: 255/255, green: 105/255, blue: 97/255).opacity(0.16)
    )

    /// Outline of a minute that hasn't happened yet.
    static let gridFuture = dynamicColor(
        light: Color.black.opacity(0.13),
        dark:  Color.white.opacity(0.16)
    )

    // MARK: - Fills (gray-on-gray subtle backgrounds)

    static let fill1 = dynamicColor(light: hex(0x4E5D6C).opacity(0.10), dark: hex(0x8C9BB0).opacity(0.22))
    static let fill2 = dynamicColor(light: hex(0x4E5D6C).opacity(0.14), dark: hex(0x8C9BB0).opacity(0.32))
    static let fill3 = dynamicColor(light: hex(0x4E5D6C).opacity(0.07), dark: hex(0x8C9BB0).opacity(0.15))

    // MARK: - Separators / cards

    static let separator = dynamicColor(light: hex(0x10222E).opacity(0.14), dark: Color.white.opacity(0.10))
    /// A card in the menu's panes: over glass, so a veil and not a colour.
    static let cardBackground = dynamicColor(light: hex(0x10222E).opacity(0.045), dark: Color.white.opacity(0.06))

    // MARK: - Radii

    enum Radius {
        static let chip: CGFloat = 8
        static let card: CGFloat = 12
        static let surface: CGFloat = 16
    }

    // MARK: - Helpers

    private static let darkAppearanceNames: Set<NSAppearance.Name> = [
        .darkAqua,
        .vibrantDark,
        .accessibilityHighContrastDarkAqua,
        .accessibilityHighContrastVibrantDark,
    ]

    static func hex(_ value: UInt32) -> Color {
        Color(red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
    }

    static func dynamicColor(light: Color, dark: Color) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            darkAppearanceNames.contains(appearance.name) ? NSColor(dark) : NSColor(light)
        })
    }
}
