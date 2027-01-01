import AppKit
import SwiftUI

/// Graphite dark and clean light themes. One accent: no loud red, no badges.
public enum Palette {
    public static let background = dynamic(light: 0xFFFFFF, dark: 0x1C1C1F)
    public static let sidebar = dynamic(light: 0xEEEEF1, dark: 0x131315)
    public static let tile = dynamic(light: 0xF2F2F4, dark: 0x2A2A2F)
    /// The selected row in the sidebar, which is darker than the page in light mode.
    public static let sidebarSelected = dynamic(light: 0xDEDEE3, dark: 0x2A2A2F)
    public static let text = dynamic(light: 0x111113, dark: 0xF5F5F6)
    public static let secondary = dynamic(light: 0x6E6E73, dark: 0xA1A1A8)
    public static let on = dynamic(light: 0x111113, dark: 0xF2F2F3)
    public static let off = dynamic(light: 0xC7C7CC, dark: 0x55555C)
    public static let warning = dynamic(light: 0x9A5B00, dark: 0xF0B35A)
    public static let buttonBackground = dynamic(light: 0x111113, dark: 0xF2F2F3)
    public static let buttonForeground = dynamic(light: 0xF5F5F6, dark: 0x111113)
    public static let hairline = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.isDark ? NSColor(white: 1, alpha: 0.07) : NSColor(white: 0, alpha: 0.07)
    })
    /// The popover's edge: stronger than a hairline, so it stands apart from a Tact window behind it.
    public static let popoverEdge = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.isDark ? NSColor(white: 1, alpha: 0.16) : NSColor(white: 0, alpha: 0.1)
    })
    /// The tab the live text is folded into. Lighter than a card in dark mode: it hangs there alone, over anything.
    public static let tab = dynamic(light: 0xFFFFFF, dark: 0x48484F)
    static let tabEdge = translucent(light: 0.24, dark: 0.28)
    /// The mark in the corner of the live text's panel, which can be dragged.
    static let mark = translucent(light: 0.4, dark: 0.4)
    /// Record button ("Outline D"): a 1.5 pt outline over a barely-there fill.
    public static let outline = translucent(light: 0.22, dark: 0.28)
    public static let outlineHover = Color(nsColor: NSColor(srgbRed: 127 / 255, green: 127 / 255, blue: 135 / 255, alpha: 0.85))
    public static let faint = translucent(light: 0.025, dark: 0.04)
    /// A button on a card, like a setting on the popover's: at rest, and under the pointer.
    public static let fill = translucent(light: 0.05, dark: 0.06)
    public static let fillHover = translucent(light: 0.09, dark: 0.11)
    /// A floating menu over the page.
    public static let menu = dynamic(light: 0xFFFFFF, dark: 0x2A2A2F)
    /// A segmented control inside a menu: its track, and the choice raised on it.
    public static let menuTrack = dynamic(light: 0xF2F2F4, dark: 0x1C1C1F)
    public static let menuThumb = dynamic(light: 0xFFFFFF, dark: 0x3A3A40)
    /// Behind the days between the two picked in a menu's calendar.
    public static let menuBand = dynamic(light: 0xF2F2F4, dark: 0x3A3A40)
    /// Something that failed, in the transcript list.
    public static let failed = dynamic(light: 0xB3403A, dark: 0xE5847F)
    /// Behind words a search found.
    public static let found = Color(nsColor: NSColor(name: nil) { appearance in
        NSColor(srgbRed: 1, green: 0.8, blue: 0.3, alpha: appearance.isDark ? 0.3 : 0.4)
    })
    /// Around the found words being looked at.
    public static let foundCurrent = Color(nsColor: NSColor(srgbRed: 1, green: 0.8, blue: 0.3, alpha: 0.9))
    /// Behind the sentence being played, and the word within it.
    public static let sentence = translucent(light: 0.06, dark: 0.09)
    public static let word = translucent(light: 0.14, dark: 0.22)
    /// How strongly text that hasn't been played yet is drawn. Not a color: with one of its own, the text
    /// would be another text at Play, and be laid out again.
    public static let upcoming = 0.5
    /// The player's track: what is left, and a wash over what was played.
    public static let track = translucent(light: 0.07, dark: 0.08)
    public static let played = translucent(light: 0.3, dark: 0.35)
    /// List row hover highlight (about 9% grey).
    public static let rowHover = Color(nsColor: NSColor(srgbRed: 127 / 255, green: 127 / 255, blue: 135 / 255, alpha: 0.09))
    /// Round recorder controls, and dimmed text (a paused timer).
    public static let control = dynamic(light: 0xE2E2E6, dark: 0x3A3A40)
    public static let dim = dynamic(light: 0xA1A1A8, dark: 0x77777E)

    /// Claude Code's logo.
    public static let claude = Color(hex: 0xD97757)

    /// Avatar colors, picked by `Person.colorIndex`. Index 7 is "Me".
    public static let people: [Color] = [0x3B5B94, 0xB8612C, 0x3F7A5A, 0x6A4C93, 0x4A7F95, 0x9A5A6E, 0x6B7A3C, 0x55555C]
        .map { Color(hex: $0) }

    public static func person(_ index: Int) -> Color {
        people[((index % people.count) + people.count) % people.count]
    }

    /// The colors to pick from for a favorite.
    public static let favorites: [Color] = [0x7A93C2, 0xD08A5C, 0x6FAE8A, 0xA08CC8, 0xB9B27A, 0xC47A8A]
        .map { Color(hex: $0) }

    public static func favorite(_ index: Int) -> Color {
        favorites[((index % favorites.count) + favorites.count) % favorites.count]
    }

    /// Black at `light` opacity in light mode, white at `dark` opacity in dark mode.
    static func translucent(light: CGFloat, dark: CGFloat) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.isDark ? NSColor(white: 1, alpha: dark) : NSColor(white: 0, alpha: light)
        })
    }

    static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            NSColor(hex: appearance.isDark ? dark : light)
        })
    }
}

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(nsColor: NSColor(hex: hex))
    }
}
