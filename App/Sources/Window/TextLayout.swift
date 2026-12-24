import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

/// How a transcript's text is laid out and scrolled: how tall each paragraph is, which paragraphs are
/// drawn, and where the text is and where it is going.
///
/// Every paragraph's height is told from its text before it is drawn (`ParagraphView.height`), so the
/// text is as long as it will be from the start. Only the paragraphs near what is in sight are drawn,
/// between two rooms as tall as the rest, and any place in the text can be gone to by how far down it
/// is. A lazy stack guesses the heights of the rows it has not laid out and corrects the whole length
/// as they come into sight: dragged by its knob, the scroll bar then moved the text now fast, now slow,
/// and a place far away could not be gone to in one movement.
///
/// `TranscriptText` reads `rows(of:in:language:)` and is drawn again when what that gives changes.
/// Nothing else here is watched, so scrolling doesn't draw the page around the text again.
@MainActor
@Observable
final class TextLayout {
    /// Room under every paragraph and over the first one.
    nonisolated static let gap: CGFloat = 18
    /// Room at the text's sides, and under its last paragraph.
    nonisolated static let margin: CGFloat = 24
    /// The middle of what is in sight, as shares of its height. The line being played is left alone
    /// while it is there, and brought to where the middle starts when it leaves.
    nonisolated static let middle: ClosedRange<CGFloat> = 0.3...0.7
    /// How long the column's width has to stay as it is before the heights of the paragraphs that
    /// aren't drawn are told again for it. Dragging the window's edge changes it on every frame.
    nonisolated static let settle: Duration = .milliseconds(200)

    /// What the text draws: the paragraphs near what is in sight, and how much room stands for the
    /// ones over and under them.
    struct Shown: Equatable {
        var rows = 0..<0
        var over: CGFloat = 0
        var under: CGFloat = 0
    }

    /// What is known of a paragraph's height.
    private struct Known {
        /// The text the height was told from.
        var text: String
        /// Told from the text, for the column as wide as `column`.
        var told: CGFloat
        /// As it was drawn, which is what counts once it has been.
        var measured: CGFloat?

        var height: CGFloat { measured ?? told }
    }

    /// Counted up when what the text draws changes by something other than the transcript itself. The
    /// one thing here that is watched: the text reads it, and is drawn again.
    private var revision = 0
    @ObservationIgnored private var paragraphs: [TranscriptParagraph] = []
    @ObservationIgnored private var segments: [Segment] = []
    @ObservationIgnored private var language = ""
    @ObservationIgnored private var known: [TranscriptParagraph.ID: Known] = [:]
    /// Where each paragraph is among them.
    @ObservationIgnored private var order: [TranscriptParagraph.ID: Int] = [:]
    @ObservationIgnored private var heights = RowHeights()
    @ObservationIgnored private var shown = Shown()
    /// The part of the text that is in sight, as the scroll view last said.
    @ObservationIgnored private var visible = CGRect.zero
    /// How long the text was when the scroll view last said what is in sight.
    @ObservationIgnored private var seen: CGFloat = 0
    /// The column's width that the heights are told for. None until the text has been laid out once.
    @ObservationIgnored private var column: CGFloat = 0
    /// The column's width now.
    @ObservationIgnored private var width: CGFloat = 0
    @ObservationIgnored private var settling: Task<Void, Never>?
    /// How far the text has been asked to go since the scroll view last said what is in sight, to keep
    /// that in place while a paragraph over it turned out another height.
    @ObservationIgnored private var owed: CGFloat = 0
    /// Where the text is on its way to after a scroll that was asked for, and until when at the latest.
    @ObservationIgnored private var heading: (place: CGFloat, until: ContinuousClock.Instant)?
    /// Until when the text's moves are taken to be the ones asked for here.
    @ObservationIgnored private var mine = ContinuousClock.now
    /// The scroll view is playing a scroll that was asked for.
    @ObservationIgnored private var flying = false
    /// A line the search found, to show as soon as the text knows its size.
    @ObservationIgnored private var wanted: Int?

    // MARK: What is drawn

    /// What to draw of this transcript. Called by the text as it is drawn: a transcript that is new or
    /// has changed gets its heights here, so that the paragraphs and their heights are never apart.
    func rows(of paragraphs: [TranscriptParagraph], in segments: [Segment], language: String) -> Shown {
        _ = revision
        if paragraphs != self.paragraphs || segments != self.segments || language != self.language {
            read(paragraphs, in: segments, language: language)
        }
        return shown
    }

    /// Takes a transcript in. A paragraph whose text is as it was keeps its height. One that is drawn
    /// keeps the height it was measured at, and says so itself when that changes.
    private func read(_ paragraphs: [TranscriptParagraph], in segments: [Segment], language: String) {
        let drawn = Set(self.paragraphs[shown.rows].map(\.id))
        var known: [TranscriptParagraph.ID: Known] = [:]
        known.reserveCapacity(paragraphs.count)
        var order: [TranscriptParagraph.ID: Int] = [:]
        order.reserveCapacity(paragraphs.count)
        for (row, paragraph) in paragraphs.enumerated() {
            let text = Transcript.text(of: paragraph, in: segments, language: language)
            var entry = self.known[paragraph.id] ?? Known(text: text, told: tell(text))
            if entry.text != text {
                entry = Known(text: text, told: tell(text), measured: drawn.contains(paragraph.id) ? entry.measured : nil)
            }
            known[paragraph.id] = entry
            order[paragraph.id] = row
        }
        self.paragraphs = paragraphs
        self.segments = segments
        self.language = language
        self.known = known
        self.order = order
        stack()
        _ = look()
    }

    /// A paragraph's height by its text, once the column's width is known.
    private func tell(_ text: String) -> CGFloat {
        column > 0 ? ParagraphView.height(of: text, width: column) : 0
    }

    /// Puts the paragraphs' heights together: where each starts, and how long the text is.
    private func stack() {
        let tall = paragraphs.map { known[$0.id]?.height ?? 0 }
        heights = RowHeights(tall, lead: Self.gap, gap: Self.gap, trail: Self.margin - Self.gap)
    }

    /// What is in sight, where the text is asked to be.
    private var sight: CGRect { visible.offsetBy(dx: 0, dy: owed) }

    /// Works out what to draw: the paragraphs in sight and some way around them, so that one is there
    /// before it is seen. Says whether that has changed.
    private func look() -> Bool {
        var next = Shown()
        if column > 0, !paragraphs.isEmpty {
            let sight = self.sight
            let around = max(120, sight.height / 4)
            next.rows = heights.rows(from: sight.minY - around, to: sight.maxY + around)
            next.over = heights.top(of: next.rows.lowerBound)
            next.under = heights.total - heights.top(of: next.rows.upperBound)
        }
        guard next != shown else {
            return false
        }
        shown = next
        return true
    }

    /// Has the text drawn again, with nothing moving for it: rows come and go where they are.
    private func redraw() {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { revision += 1 }
    }

    // MARK: What the text says of itself

    /// The column is this wide.
    ///
    /// The first time, every paragraph's height is told for it. After that the paragraphs that are
    /// drawn follow a new width by themselves, and the others are told again once the width has
    /// stayed for a moment; `set` then puts the text where what is in sight stays in place.
    /// - Returns: Where to put the text at once: at a line the search found when the transcript opened.
    func fit(_ width: CGFloat, set: @escaping @MainActor (CGFloat) -> Void) -> CGFloat? {
        guard width > 0, abs(width - self.width) > 0.5 else {
            return nil
        }
        self.width = width
        guard column > 0 else {
            column = width
            retell(keeping: [])
            _ = look()
            redraw()
            return waiting()
        }
        settling?.cancel()
        settling = Task { [weak self] in
            try? await Task.sleep(for: TextLayout.settle)
            guard !Task.isCancelled, let self, let place = self.refit() else {
                return
            }
            set(place)
        }
        return nil
    }

    /// Tells every paragraph's height again, for the column as wide as it is now. The ones in `keeping`
    /// are drawn, at this width already, and keep the height they were measured at.
    private func retell(keeping drawn: Set<TranscriptParagraph.ID>) {
        for paragraph in paragraphs {
            guard var entry = known[paragraph.id] else {
                continue
            }
            entry.told = tell(entry.text)
            if !drawn.contains(paragraph.id) {
                entry.measured = nil
            }
            known[paragraph.id] = entry
        }
        stack()
    }

    /// The column's width has settled: the paragraphs that aren't drawn are told their heights for it.
    /// Says where to put the text for what is at the top of what is in sight to stay there, if the
    /// paragraphs over it are no longer as tall as they were.
    private func refit() -> CGFloat? {
        guard abs(width - column) > 0.5 else {
            return nil
        }
        column = width
        let top = heights.row(at: visible.minY)
        let into = top.map { visible.minY - heights.top(of: $0) } ?? 0
        retell(keeping: Set(paragraphs[shown.rows].map(\.id)))
        let place = top.map { heights.top(of: $0) + into } ?? visible.minY
        owed = abs(place - visible.minY) > 0.5 ? place - visible.minY : 0
        _ = look()
        redraw()
        return owed == 0 ? nil : note(place)
    }

    /// A paragraph that is drawn is this tall.
    /// - Returns: Where to put the text at once, when the paragraph is wholly over what is in sight and
    ///   another height than it was taken to be: what is in sight then stays where it is. Not while the
    ///   text is on its way somewhere, which would stop it.
    func measured(_ id: TranscriptParagraph.ID, as height: CGFloat) -> CGFloat? {
        guard let row = order[id], height > 0 else {
            return nil
        }
        known[id]?.measured = height
        let end = heights.top(of: row) + heights[row]
        let change = heights.set(height, of: row)
        guard abs(change) > 0.01 else {
            return nil
        }
        let held = end <= sight.minY + 0.5 && !flying && going == nil
        if held {
            owed += change
        }
        if look() {
            redraw()
        }
        return held ? note(visible.minY + owed) : nil
    }

    /// The text area is this tall. The scroll view says so too, with what is in sight, but when it
    /// first does is its own matter, and until the text knows how much of it is in sight it draws only
    /// its first paragraphs.
    /// - Returns: Where to put the text at once: at a line the search found when the transcript opened.
    func size(_ tall: CGFloat) -> CGFloat? {
        guard abs(tall - visible.height) > 0.5 else {
            return nil
        }
        visible.size.height = tall
        // A text area made taller at the text's end moves the text, to keep the end in sight.
        own()
        if look() {
            redraw()
        }
        return waiting()
    }

    /// What is in sight now.
    /// - Returns: `place`, where to put the text at once: at a line the search found when the
    ///   transcript opened. `byHand`, whether the user moved the text: it went somewhere that nothing
    ///   here sent it, with the scroll bar's knob as much as by scrolling.
    func show(_ rect: CGRect) -> (place: CGFloat?, byHand: Bool) {
        let moved = abs(rect.minY - visible.minY) > 0.5
        // A window made taller or a text made shorter can move the text too, to keep its end in sight.
        let resized = abs(rect.height - visible.height) > 0.5 || abs(heights.total - seen) > 0.5
        visible = rect
        seen = heights.total
        owed = 0
        if look() {
            redraw()
        }
        if let going, abs(rect.minY - going) < 0.5 {
            // There.
            heading = nil
            mine = ContinuousClock.now
            return (waiting(), false)
        }
        let asked = flying || ContinuousClock.now < mine
        return (waiting(), moved && !resized && !asked)
    }

    /// The text is gone from the page, as when the summary is shown in its place. When it is back it is
    /// a new scroll view's, at its start, and what is known of the old one's place would draw the
    /// paragraphs that were in sight there.
    func leave() {
        visible.origin.y = 0
        owed = 0
        heading = nil
        flying = false
        wanted = nil
        _ = look()
    }

    /// The scroll view says how the text is moving. Says whether the user is moving it.
    func moves(_ phase: ScrollPhase) -> Bool {
        flying = phase == .animating
        guard phase == .tracking || phase == .interacting else {
            return false
        }
        heading = nil
        return true
    }

    // MARK: Where the text goes

    /// Where the text is on its way to, while it is.
    private var going: CGFloat? {
        guard let heading, ContinuousClock.now < heading.until else {
            return nil
        }
        return heading.place
    }

    /// The text is asked to go somewhere: it is on its way there until it arrives, or for as long as
    /// that can take.
    func head(to place: CGFloat) {
        let long: Duration = Motion.scroll == nil ? .milliseconds(100) : .milliseconds(500)
        heading = (place, ContinuousClock.now + long)
        mine = ContinuousClock.now + long
    }

    /// The move that follows is not the user's.
    private func own() {
        mine = max(mine, ContinuousClock.now + .milliseconds(100))
    }

    /// The text is put somewhere at once.
    private func note(_ place: CGFloat) -> CGFloat {
        own()
        return place
    }

    /// The paragraph a line is in.
    private func row(of line: Int) -> Int? {
        // The paragraphs that start at or before the line: they are in the order of their lines.
        var low = 0
        var high = paragraphs.count
        while low < high {
            let middle = (low + high) / 2
            if paragraphs[middle].id <= line {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low > 0 && paragraphs[low - 1].lines.contains(line) ? low - 1 : nil
    }

    /// How far into the paragraph a line starts, by its share of the paragraph's text.
    nonisolated static func fraction(of line: Int, in paragraph: TranscriptParagraph, of segments: [Segment]) -> CGFloat {
        let lengths = paragraph.lines.map { (line: $0, count: segments[$0].text.count) }
        let total = lengths.reduce(0) { $0 + $1.count }
        guard total > 0 else {
            return 0
        }
        return CGFloat(lengths.prefix { $0.line < line }.reduce(0) { $0 + $1.count }) / CGFloat(total)
    }

    /// How far down the text a line starts: where its paragraph does, and its share of the paragraph's
    /// height. Nil before the heights are known.
    private func place(of line: Int) -> CGFloat? {
        guard column > 0, let row = row(of: line) else {
            return nil
        }
        return heights.top(of: row) + heights[row] * Self.fraction(of: line, in: paragraphs[row], of: segments)
    }

    /// Where the text goes for the line being played: it scrolls only when the line leaves the middle
    /// of what is in sight, and then brings it up to where the middle starts, so reading isn't
    /// interrupted by every sentence. Nil for a line that is left alone.
    ///
    /// On its way somewhere, the text is taken to be there already. Where a line is at that moment
    /// says nothing: one that only passed through the middle was taken for one that is there, and its
    /// seek was lost.
    func aim(at line: Int) -> CGFloat? {
        guard let start = place(of: line) else {
            return nil
        }
        return heights.aim(at: start, from: going ?? visible.minY, visible: visible.height, middle: Self.middle)
    }

    /// Where the text goes to show a line the search found: with the line in the middle of what is in
    /// sight. Nil before the text knows its size: the line is kept, and `show` or `fit` says where to
    /// put the text once it does.
    func find(_ line: Int) -> CGFloat? {
        wanted = line
        guard let place = waiting() else {
            return nil
        }
        return abs(place - (going ?? visible.minY)) > 0.5 ? place : nil
    }

    /// Where to put the text for the line that is waiting to be shown, once that can be told.
    private func waiting() -> CGFloat? {
        guard let line = wanted, visible.height > 0, let place = place(of: line) else {
            return nil
        }
        wanted = nil
        return note(heights.stop(place - visible.height / 2, visible: visible.height))
    }
}
