import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

/// A row of a transcript's text: a paragraph, or the room under one. The room is a row of its own, so
/// that the text can be lined up by it where the paragraphs on both sides of it are cut off.
enum TextRow: Identifiable {
    case paragraph(TranscriptParagraph)
    case gap(under: TranscriptParagraph.ID)

    /// What a row is known by, and what the text is scrolled to it by.
    enum Target: Hashable, Sendable {
        case paragraph(TranscriptParagraph.ID)
        case gap(under: TranscriptParagraph.ID)
    }

    var id: Target {
        switch self {
        case let .paragraph(paragraph): .paragraph(paragraph.id)
        case let .gap(under): .gap(under: under)
        }
    }
}

/// A transcript's paragraphs with the room under each: twice as many rows, made as they are asked for.
struct TextRows: RandomAccessCollection {
    let paragraphs: [TranscriptParagraph]

    var startIndex: Int { 0 }
    var endIndex: Int { 2 * paragraphs.count }

    subscript(position: Int) -> TextRow {
        let paragraph = paragraphs[position / 2]
        return position.isMultiple(of: 2) ? .paragraph(paragraph) : .gap(under: paragraph.id)
    }
}

/// Where a transcript's text is scrolled to and where its paragraphs are within the visible part. A
/// class, so scrolling updates it without drawing the transcript again.
@MainActor
final class TextLayout {
    /// The text's scroll view, which the paragraphs' places are measured in.
    nonisolated static let space = "transcriptText"
    /// Room under every paragraph and over the first one.
    nonisolated static let gap: CGFloat = 18
    /// Room at the text's sides, and under its last paragraph with that paragraph's own.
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
        /// By lining this row up with the visible text, at this point of both. Nil only shows it.
        case row(TextRow.Target, UnitPoint?)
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

    /// A paragraph that is not laid out is far away, and where its lines are isn't known. `tall` is
    /// about how tall it is: near enough to stop the line a line under where the middle starts, which
    /// is where following brings it, in the one movement. An anchor can't stop a paragraph that is cut
    /// off at one edge only, so then the room over or under it is lined up (see `RowStop`); over the
    /// first paragraph and under the last one the text goes to its start or end.
    func approach(to line: Int, in paragraph: TranscriptParagraph, among paragraphs: [TranscriptParagraph],
                  of result: MeetingResult, tall: CGFloat) -> Approach {
        let height = visible.height
        guard height > 0, let index = paragraphs.firstIndex(where: { $0.id == paragraph.id }) else {
            // The scroll view hasn't said how tall it is.
            return .row(.paragraph(paragraph.id), nil)
        }
        // Where the paragraph's top has to stop for its line to stop there.
        let top = height * Self.middle.lowerBound + Self.slack - tall * Self.fraction(of: line, in: paragraph, of: result)
        let stop = RowStop(top: top, of: tall, in: height, gap: Self.gap)
        switch stop.row {
        case .itself:
            return .row(.paragraph(paragraph.id), stop.anchor)
        case .gapOver:
            return index > 0 ? .row(.gap(under: paragraphs[index - 1].id), stop.anchor) : .edge(.top)
        case .gapUnder:
            return index < paragraphs.count - 1 ? .row(.gap(under: paragraph.id), stop.anchor) : .edge(.bottom)
        }
    }
}
