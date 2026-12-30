import SwiftUI
import TactEngineKit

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
/// The text is made anew when it comes back after the summary was shown in its place, and is put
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
    /// How much of the text's top the row of people covers, 0 without one. The text starts under it.
    var head: CGFloat = 0
    /// Folds that row away while the text is read.
    let fold = PeopleFold()
    /// Whose menu is open in that row.
    let names = OpenName()
    /// A line whose paragraph stays where it is on screen when the paragraphs change next, instead of the
    /// first one in sight.
    private(set) var holding: Int?

    /// Other paragraphs are about to be shown, only one speaker's or all again: what is in sight stays, also
    /// when the text is on its way to a line.
    private(set) var stays = false

    func stay() {
        stays = true
    }

    /// - Parameter segments: The lines that the number is from.
    func hold(_ line: Int, of segments: [Segment]) {
        holding = heights.line(line, of: segments)
        stays = true
    }

    /// The text was drawn: what was to stay in its place did.
    func release() {
        holding = nil
        stays = false
    }

    /// The text says where it is: what is in sight, how wide the column is, and the line at the top.
    /// The three are set together, since each is only right with the other two.
    func keep(_ sight: CGRect, width: CGFloat, anchor: LineAnchor?) {
        self.sight = sight
        self.width = width
        self.anchor = anchor
    }
}
