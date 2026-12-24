import SwiftUI

/// What a scroll view says of a transcript's text: the part that is in sight, and how long the scroll
/// view has the text to be.
struct TextSight: Equatable, Sendable {
    var rect: CGRect
    var length: CGFloat
}

/// A place in a transcript's text, told by a line: when the line starts, which of the lines that start
/// at that moment it is (0 for the first), and how far under the start of the line's paragraph the place
/// is. The line's number would not do: a correction that leaves a line without words takes the line away,
/// and every later one gets another number. When it starts alone would not do either: two people can
/// start at the same moment.
///
/// Only the paragraphs' heights make and read it (`TextHeights`). The text's layout and the page just
/// keep it and pass it on.
struct LineAnchor {
    var start: Double
    var nth: Int
    var under: CGFloat
}

/// Where a transcript's text was scrolled to, kept by the page for as long as it shows the transcript.
/// The text is made anew when it comes back after the summary was shown in its place, and starts
/// where it was. Nothing observes it: no view is drawn again for the text having moved.
@MainActor
final class TextPlace {
    /// What was in sight, and how wide the column was. None before the text was first laid out.
    private(set) var sight: CGRect?
    private(set) var width: CGFloat = 0
    /// The line at the top of what was in sight. The transcript may change while the summary is shown,
    /// and the line is then at another distance from the start.
    private(set) var anchor: LineAnchor?
    /// The paragraphs' heights. Kept here they are told once for a width, and not again each time the
    /// text comes back.
    let heights = TextHeights()

    /// How far down the text was scrolled.
    var top: CGFloat? { sight?.minY }

    /// The text says where it is: what is in sight, how wide the column is, and the line at the top.
    /// The three are set together, since each is only right with the other two.
    func keep(_ sight: CGRect, width: CGFloat, anchor: LineAnchor?) {
        self.sight = sight
        self.width = width
        self.anchor = anchor
    }
}
