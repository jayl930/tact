import SwiftUI

/// The only spacing values: 4, 8, 12, 16, 24 and 32.
public enum Space {
    public static let tight: CGFloat = 4
    public static let small: CGFloat = 8
    public static let medium: CGFloat = 12
    public static let standard: CGFloat = 16
    public static let large: CGFloat = 24
    public static let xlarge: CGFloat = 32
}

/// Where things sit in the main window, the same on every page.
public enum Metrics {
    /// The band at the top of every page and every detail. A title centered in it has its baseline
    /// about 34 pt from the top, so a list's title and its detail's title share one line.
    public static let band: CGFloat = 56
    /// From the panel's edge to text, in a detail or a one-column page.
    public static let inset: CGFloat = 24
    /// From the panel's edge in a list column. A row's highlight reaches 8 further out, so the text in
    /// a row still starts at `inset`.
    public static let listInset: CGFloat = 16
    /// The list column of Transcripts, Meetings and People: the divider sits at the same x on all three.
    public static let list: CGFloat = 280
    /// The widest a column of text and controls gets.
    public static let content: CGFloat = 640
    /// A list row of one line, and of a name over a detail line.
    public static let row: CGFloat = 36
    public static let twoLineRow: CGFloat = 48
    /// A row in Settings and other forms.
    public static let formRow: CGFloat = 44
    /// Any control that sits in a line: buttons, fields, menus, segments.
    public static let control: CGFloat = 28
    /// A smaller control, inside a row or a chip.
    public static let smallControl: CGFloat = 24
    /// The avatar beside a detail's title, which stays inside the band.
    public static let titleAvatar: CGFloat = 28
    /// The avatar in a list row.
    public static let rowAvatar: CGFloat = 24
}

/// Corner radii.
public enum Radius {
    /// Small controls and chips.
    public static let small: CGFloat = 6
    /// Buttons, fields and rows.
    public static let control: CGFloat = 7
    /// List rows.
    public static let row: CGFloat = 8
    /// Cards, menus and the content panel.
    public static let card: CGFloat = 10
}

/// The six kinds of text. Screens name a role, never a size. Weight is regular or semibold.
public enum TextRole {
    /// A page's or a detail's title: 20 semibold.
    case title
    /// A section's title inside a detail, a list row's name: 13 semibold.
    case section
    /// Row text, buttons, fields: 13.
    case body
    /// The text of a transcript: 14, with room between lines.
    case transcript
    /// Meta lines, one-line notes, segments: 12.
    case secondary
    /// Times, counts, text inside chips: 11.
    case small

    public var size: CGFloat {
        switch self {
        case .title: 20
        case .section, .body: 13
        case .transcript: 14
        case .secondary: 12
        case .small: 11
        }
    }

    public var defaultWeight: Font.Weight {
        switch self {
        case .title, .section: .semibold
        default: .regular
        }
    }

    public func font(emphasized: Bool = false) -> Font {
        .system(size: size, weight: emphasized ? .semibold : defaultWeight)
    }
}

public extension View {
    /// Sets the font of a text role; `emphasized` makes it semibold. A title also gets its tighter tracking.
    func textRole(_ role: TextRole, emphasized: Bool = false) -> some View {
        font(role.font(emphasized: emphasized))
            .kerning(role == .title ? -0.3 : 0)
    }
}
