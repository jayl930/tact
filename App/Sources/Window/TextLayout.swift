import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

/// A row of a transcript's text: a paragraph, or the room around one. The room is rows of its own, so
/// that the text can be lined up by it where the paragraphs on both sides of it are cut off, and gone to
/// at its start and end like anywhere else. A scroll to a row stops where the rows start and end, so
/// the room over the first paragraph and under the last one can't be padding around them.
enum TextRow: Identifiable {
    /// The room over the first paragraph.
    case start
    case paragraph(TranscriptParagraph)
    /// The room under a paragraph, the last one too.
    case gap(under: TranscriptParagraph.ID)
    /// What the room under the last paragraph has more than that under the others.
    case end

    /// What a row is known by, and what the text is scrolled to it by.
    enum Target: Hashable, Sendable {
        case start
        case paragraph(TranscriptParagraph.ID)
        case gap(under: TranscriptParagraph.ID)
        case end
    }

    var id: Target {
        switch self {
        case .start: .start
        case let .paragraph(paragraph): .paragraph(paragraph.id)
        case let .gap(under): .gap(under: under)
        case .end: .end
        }
    }

    /// How tall the room is. A paragraph is as tall as its text.
    var room: CGFloat? {
        switch self {
        case .start, .gap: TextLayout.gap
        case .end: TextLayout.margin - TextLayout.gap
        case .paragraph: nil
        }
    }
}

/// A transcript's paragraphs with the room around them, made as they are asked for: the room over the
/// first one, each paragraph and the room under it, and the rest of the room under the last one.
struct TextRows: RandomAccessCollection {
    let paragraphs: [TranscriptParagraph]

    var startIndex: Int { 0 }
    var endIndex: Int { 2 * paragraphs.count + 2 }

    subscript(position: Int) -> TextRow {
        guard position > 0 else {
            return .start
        }
        guard position < endIndex - 1 else {
            return .end
        }
        let paragraph = paragraphs[(position - 1) / 2]
        return position.isMultiple(of: 2) ? .gap(under: paragraph.id) : .paragraph(paragraph)
    }
}

/// Where a transcript's text is scrolled to and where its paragraphs are within the visible part. A
/// class, so scrolling updates it without drawing the transcript again.
@MainActor
final class TextLayout {
    /// The text's scroll view, which the paragraphs' places are measured in.
    nonisolated static let space = "transcriptText"
    /// Room under every paragraph and over the first one: the height of those rows.
    nonisolated static let gap: CGFloat = 18
    /// Room at the text's sides, and under its last paragraph.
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
    /// Where the text is on its way to: the paragraph it is brought to its place by, how tall that is
    /// taken to be, and where its top stops.
    struct Heading {
        let paragraph: TranscriptParagraph.ID
        let tall: CGFloat
        let top: CGFloat
    }

    /// How the text goes to a line: the row to line up with the visible text and the point of both to
    /// line it up at (with none, the row is only shown), and where the text is then heading.
    struct Aim {
        let row: TextRow.Target
        let anchor: UnitPoint?
        var heading: Heading?
    }

    /// Set from when following asks for a scroll until the text is there.
    var heading: Heading?
    /// How many scrolls were asked for, so that one can tell whether it is still the last.
    private(set) var asked = 0
    /// Whether the text is moving: by hand, or on its way after a scroll that was asked for.
    var moving = false
    /// The row the text was scrolled to is let go of when the text stops moving.
    private(set) var overdue = false
    /// How long the row of a scroll is held at least. By then the scroll has started, or there was
    /// none, so a scroll that has only just been asked for is never taken for one that is over.
    nonisolated static let hold: Duration = .milliseconds(500)

    /// A scroll is asked for. Says which one it is.
    func ask() -> Int {
        asked += 1
        overdue = false
        heading = nil
        return asked
    }

    /// Whether the text has stopped, so that the row it was scrolled to can be let go of. On its way
    /// still, the row is let go of when it stops.
    func settle() -> Bool {
        overdue = moving
        if !moving {
            heading = nil
        }
        return !moving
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

    /// How far down the visible text a line is when the text has stopped: where it is now, or where
    /// it will be once the text is where it is on its way to. Nil where that can't be told.
    private func rest(of line: Int, in paragraph: TranscriptParagraph, of result: MeetingResult) -> CGFloat? {
        let part = Self.fraction(of: line, in: paragraph, of: result)
        guard let heading else {
            return frames[paragraph.id].map { $0.minY + $0.height * part }
        }
        if heading.paragraph == paragraph.id {
            return heading.top + heading.tall * part
        }
        guard let frame = frames[paragraph.id], let target = frames[heading.paragraph] else {
            return nil
        }
        return frame.minY + frame.height * part + heading.top - target.minY
    }

    /// Whether a line is left alone: it is in the middle of the text, or will be when the text has
    /// stopped. Where a line is at this moment says nothing while the text is on its way elsewhere: a
    /// line that only passed through the middle was taken for one that is there, and its seek was lost.
    func leaves(_ line: Int, in paragraph: TranscriptParagraph, of result: MeetingResult) -> Bool {
        let height = visible.height
        guard height > 0, let place = rest(of: line, in: paragraph, of: result) else {
            return false
        }
        // Half a point either way, for a line that was brought to where the middle starts.
        return place > height * Self.middle.lowerBound - 0.5 && place < height * Self.middle.upperBound + 0.5
    }

    /// How the text goes to a line, for the line to stop where following brings it.
    ///
    /// A paragraph that is laid out stops with the line where the middle starts. One that isn't is far
    /// away, and where its lines are isn't known: its height is told from its text, and the line stops
    /// a line lower, which is still in the middle if that is off by a line.
    ///
    /// An anchor can't stop a paragraph that is cut off at one edge only, so then the room over or
    /// under it is lined up (see `RowStop`). Where that room can't be where it is asked to be, over the
    /// first paragraph or under the last one, the scroll view stops at the text's start or end.
    func aim(at line: Int, in paragraph: TranscriptParagraph, among paragraphs: [TranscriptParagraph],
             of result: MeetingResult, language: String) -> Aim {
        let height = visible.height
        guard height > 0, let index = paragraphs.firstIndex(where: { $0.id == paragraph.id }) else {
            // The scroll view hasn't said how tall it is.
            return Aim(row: .paragraph(paragraph.id), anchor: nil)
        }
        let laidOut = frames[paragraph.id]?.height
        let tall = laidOut ?? ParagraphView.height(
            of: Transcript.text(of: paragraph, in: result.segments, language: language),
            width: visible.width - 2 * Self.margin
        )
        let place = height * Self.middle.lowerBound + (laidOut == nil ? Self.slack : 0)
        // Where the paragraph's top has to stop for its line to stop there.
        let top = place - tall * Self.fraction(of: line, in: paragraph, of: result)
        let stop = RowStop(top: top, of: tall, in: height, gap: Self.gap)
        let row: TextRow.Target = switch stop.row {
        case .itself: .paragraph(paragraph.id)
        case .gapOver: index > 0 ? .gap(under: paragraphs[index - 1].id) : .start
        case .gapUnder: .gap(under: paragraph.id)
        }
        let heading = Heading(paragraph: paragraph.id, tall: tall, top: stop.top(of: tall, in: height, gap: Self.gap))
        return Aim(row: row, anchor: stop.anchor, heading: heading)
    }
}
