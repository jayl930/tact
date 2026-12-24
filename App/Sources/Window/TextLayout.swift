import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

/// Where a transcript's text is scrolled to and where its paragraphs are within the visible part. A
/// class, so scrolling updates it without drawing the transcript again.
@MainActor
final class TextLayout {
    /// The text's scroll view, which the paragraphs' places are measured in.
    nonisolated static let space = "transcriptText"
    /// Room between two paragraphs and over the first one.
    nonisolated static let gap: CGFloat = 18
    /// Room at the text's sides and under its last paragraph.
    nonisolated static let margin: CGFloat = 24
    /// The middle of the text, as shares of its height. The line being played is left alone while it is
    /// there, and brought to where the middle starts when it leaves.
    nonisolated static let middle: ClosedRange<CGFloat> = 0.3...0.7
    /// About a line of the text: how far off a paragraph's height may be while it isn't laid out.
    nonisolated static let slack: CGFloat = 26
    var visible = CGRect.zero
    var frames: [TranscriptParagraph.ID: CGRect] = [:]
    /// The paragraph the text is on its way to from far away, and whether it moves there or is set there
    /// at once. When it is laid out, the line being played gets its place for good.
    var arriving: (paragraph: TranscriptParagraph.ID, moves: Bool)?

    /// How the text gets to a line whose paragraph is not laid out.
    enum Approach: Equatable {
        /// By lining this paragraph up with the visible text, at this point of both. Nil only shows it.
        case paragraph(TranscriptParagraph.ID, UnitPoint?)
        /// By going to where the text starts or ends.
        case edge(Edge)
    }

    /// How far into the paragraph the line starts, by its share of the paragraph's text.
    nonisolated static func fraction(of line: Int, in paragraph: TranscriptParagraph, of result: MeetingResult) -> CGFloat {
        let lengths = paragraph.lines.map { (line: $0, count: result.segments[$0].text.count) }
        let total = lengths.reduce(0) { $0 + $1.count }
        guard total > 0 else {
            return 0
        }
        return CGFloat(lengths.prefix { $0.line < line }.reduce(0) { $0 + $1.count }) / CGFloat(total)
    }

    /// A paragraph that is not laid out is far away, and where its lines are isn't known. `tall` says
    /// about how tall a paragraph is: near enough to stop the line a line under where the middle starts,
    /// which is where following brings it, in the one movement. An anchor can't stop a paragraph that
    /// is cut off at one edge only (see `ScrollStop`), so then the one before or after it is lined up,
    /// wholly in sight; at the text's start or end there is none, and the text goes to that edge.
    /// Whatever is left, `place` makes up for when the text has arrived.
    func approach(to line: Int, in paragraph: TranscriptParagraph, among paragraphs: [TranscriptParagraph],
                  of result: MeetingResult, tall: (TranscriptParagraph) -> CGFloat) -> Approach {
        let height = visible.height
        guard height > 0, let index = paragraphs.firstIndex(where: { $0.id == paragraph.id }) else {
            // The scroll view hasn't said how tall it is.
            return .paragraph(paragraph.id, nil)
        }
        let own = tall(paragraph)
        // Where the paragraph's top has to stop for its line to stop there.
        let top = height * Self.middle.lowerBound + Self.slack - own * Self.fraction(of: line, in: paragraph, of: result)
        let stop = ScrollStop(top: top, of: own, in: height)
        if stop.exact {
            return .paragraph(paragraph.id, stop.anchor)
        }
        // It starts in sight and ends below, or starts above and ends in sight.
        let startsInSight = top > 0
        let beside = startsInSight ? index - 1 : index + 1
        guard paragraphs.indices.contains(beside) else {
            return .edge(startsInSight ? .top : .bottom)
        }
        let its = tall(paragraphs[beside])
        let other = ScrollStop(top: startsInSight ? top - Self.gap - its : top + own + Self.gap, of: its, in: height)
        return other.exact ? .paragraph(paragraphs[beside].id, other.anchor) : .paragraph(paragraph.id, stop.anchor)
    }
}
