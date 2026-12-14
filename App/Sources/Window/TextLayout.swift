import SwiftUI
import TactCore
import TactEngineKit

/// Where a transcript's text is scrolled to and where its paragraphs are within the visible part. A
/// class, so scrolling updates it without drawing the transcript again.
@MainActor
final class TextLayout {
    /// The text's scroll view, which the paragraphs' places are measured in.
    nonisolated static let space = "transcriptText"
    var visible = CGRect.zero
    var frames: [TranscriptParagraph.ID: CGRect] = [:]

    /// How far into the paragraph the line starts, by its share of the paragraph's text.
    nonisolated static func fraction(of line: Int, in paragraph: TranscriptParagraph, of result: MeetingResult) -> CGFloat {
        let lengths = paragraph.lines.map { (line: $0, count: result.segments[$0].text.count) }
        let total = lengths.reduce(0) { $0 + $1.count }
        guard total > 0 else {
            return 0
        }
        return CGFloat(lengths.prefix { $0.line < line }.reduce(0) { $0 + $1.count }) / CGFloat(total)
    }

    /// For a paragraph not laid out yet. Nil scrolls just enough to show it; one that may not fit on
    /// screen is lined up by how far into it the line is, which keeps the line in view.
    nonisolated static func anchor(of line: Int, in paragraph: TranscriptParagraph, of result: MeetingResult) -> UnitPoint? {
        let lengths = paragraph.lines.map { (line: $0, count: result.segments[$0].text.count) }
        let total = lengths.reduce(0) { $0 + $1.count }
        guard total > 300 else {
            return nil
        }
        let before = lengths.prefix { $0.line < line }.reduce(0) { $0 + $1.count }
        return UnitPoint(x: 0, y: Double(before) / Double(total))
    }
}
