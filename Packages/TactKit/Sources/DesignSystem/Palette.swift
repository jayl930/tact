import AppKit
import SwiftUI

/// Colors from the approved designs (graphite dark, clean light). One accent: no loud red, no badges.
public enum Palette {
    public static let background = dynamic(light: 0xFFFFFF, dark: 0x1C1C1F)
    public static let sidebar = dynamic(light: 0xEEEEF1, dark: 0x131315)
    public static let tile = dynamic(light: 0xF2F2F4, dark: 0x2A2A2F)
    public static let text = dynamic(light: 0x111113, dark: 0xF5F5F6)
    public static let secondary = dynamic(light: 0x6E6E73, dark: 0xA1A1A8)
    public static let on = dynamic(light: 0x111113, dark: 0xF2F2F3)
    public static let off = dynamic(light: 0xC7C7CC, dark: 0x55555C)
    public static let warning = dynamic(light: 0x9A5B00, dark: 0xF0B35A)
    public static let buttonBackground = dynamic(light: 0x111113, dark: 0xF2F2F3)
    public static let buttonForeground = dynamic(light: 0xF5F5F6, dark: 0x111113)
    public static let buttonSubtle = dynamic(light: 0xA1A1A8, dark: 0x5A5A60)
    public static let hairline = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.isDark ? NSColor(white: 1, alpha: 0.07) : NSColor(white: 0, alpha: 0.07)
    })
    /// Record button ("Outline D"): a 1.5 pt outline over a barely-there fill.
    public static let outline = translucent(light: 0.22, dark: 0.28)
    public static let outlineHover = Color(nsColor: NSColor(srgbRed: 127 / 255, green: 127 / 255, blue: 135 / 255, alpha: 0.85))
    public static let faint = translucent(light: 0.025, dark: 0.04)
    /// List row hover highlight (about 9% grey).
    public static let rowHover = Color(nsColor: NSColor(srgbRed: 127 / 255, green: 127 / 255, blue: 135 / 255, alpha: 0.09))
    /// Round recorder controls, and dimmed text (a paused timer).
    public static let control = dynamic(light: 0xE2E2E6, dark: 0x3A3A40)
    public static let dim = dynamic(light: 0xA1A1A8, dark: 0x77777E)

    /// Avatar colors, picked by `Person.colorIndex`. Index 7 is "Me".
    public static let people: [Color] = [0x3B5B94, 0xB8612C, 0x3F7A5A, 0x6A4C93, 0x4A7F95, 0x9A5A6E, 0x6B7A3C, 0x55555C]
        .map { Color(hex: $0) }

    public static func person(_ index: Int) -> Color {
        people[((index % people.count) + people.count) % people.count]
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
