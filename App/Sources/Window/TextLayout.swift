import DesignSystem
import os
import SwiftUI
import TactCore
import TactEngineKit

/// What a scroll view says of a transcript's text: the part that is in sight, and how long the scroll
/// view has the text to be.
struct TextSight: Equatable, Sendable {
    var rect: CGRect
    var length: CGFloat
}

/// Where a transcript's text was scrolled to, kept by the page for as long as it shows the transcript.
/// The text is made anew when it comes back after the summary was shown in its place, and starts
/// where it was. Nothing observes it: no view is drawn again for the text having moved.
@MainActor
final class TextPlace {
    /// What was in sight, and how wide the column was. None before the text was first laid out.
    fileprivate(set) var sight: CGRect?
    fileprivate(set) var width: CGFloat = 0

    /// How far down the text was scrolled.
    var top: CGFloat? { sight?.minY }
}

/// How a transcript's text is laid out in its scroll view: how tall each paragraph is, which
/// paragraphs are drawn, and where the text is put or sent.
///
/// Every paragraph's height is told from its text before it is drawn (`ParagraphView.height`), so the
/// text is as long as it will be from the start. Only the paragraphs near what is in sight are drawn,
/// between room as tall as the rest (`RowHeights`), and any place in the text can be gone to by how
/// far down it is. A lazy stack guesses the heights of the rows it has not laid out and corrects the
/// whole length as they come into sight: dragged by its knob, the scroll bar then moved the text now
/// fast, now slow, and a place far away could not be gone to in one movement.
///
/// It belongs to one scroll view, made and gone with it (`TranscriptText`), and starts from where the
/// page says the text was (`TextPlace`). The text reads `rows(of:in:language:keeping:stamp:)` and is
/// drawn again when what that gives changes; nothing here draws the page around the text again.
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

    /// Something to do with the text's place: put it there at once, or move it there with
    /// `Motion.scroll`. The text does it (`TranscriptText.act`), since the place is its scroll view's.
    enum Ask: Equatable {
        case put(CGFloat)
        case glide(CGFloat)
    }

    /// What is known of a paragraph's height.
    private struct Known {
        /// The text the height was told from, and the lines it is of.
        var text: String
        var lines: [Int]
        /// Told from the text, for the column as wide as `column`.
        var told: CGFloat
        /// As it was drawn, which is what counts once it has been.
        var measured: CGFloat?

        var height: CGFloat { measured ?? told }
    }

    /// Counted up when what the text draws changes by something other than the transcript itself. The
    /// text reads it, and is drawn again.
    private var revision = 0
    /// The column's width now. The text reads it too: once it has stayed for a moment, the heights
    /// are told again for it (`refit`).
    private(set) var width: CGFloat = 0
    /// The drawing of the page that the transcript was last taken from.
    @ObservationIgnored private var stamp: RowStamp?
    @ObservationIgnored private var paragraphs: [TranscriptParagraph] = []
    @ObservationIgnored private var segments: [Segment] = []
    @ObservationIgnored private var language = ""
    /// A paragraph that stays drawn wherever the text is scrolled to.
    @ObservationIgnored private var keeping: TranscriptParagraph.ID?
    @ObservationIgnored private var known: [TranscriptParagraph.ID: Known] = [:]
    /// Where each paragraph is among them.
    @ObservationIgnored private var order: [TranscriptParagraph.ID: Int] = [:]
    @ObservationIgnored private var heights = RowHeights()
    @ObservationIgnored private var shown = RowWindow()
    /// What the scroll view last said: the part of the text that is in sight, and the text's length.
    @ObservationIgnored private var visible = CGRect.zero
    @ObservationIgnored private var length: CGFloat = 0
    /// The column's width that the heights are told for. None until the text has been laid out once.
    @ObservationIgnored private var column: CGFloat = 0
    /// Where the text was put, until the scroll view says that it is there, and until when at the
    /// latest that is waited for.
    @ObservationIgnored private var asked: CGFloat?
    @ObservationIgnored private var askedUntil = ContinuousClock.now
    /// Where the text is on its way to, after it was sent somewhere.
    @ObservationIgnored private var course = ScrollCourse()
    /// A line the search found, to go to as soon as the text knows its size, until it is there.
    @ObservationIgnored private var wanted: Int?
    /// Where the text was, and how long the scroll view had it to be, when it was last sent there.
    @ObservationIgnored private var sentFrom: TextSight?
    /// Counted up for every transcript taken in. The text looks at it after it was drawn, and then
    /// asks `settled` where to put itself.
    @ObservationIgnored private(set) var reads = 0
    @ObservationIgnored private var settling: CGFloat?
    /// Where the page has the text to be, written here as the text moves.
    @ObservationIgnored private let kept: TextPlace
    /// Where the text starts when it comes back, until the scroll view first says where it is.
    @ObservationIgnored private var resumed: CGFloat?
    @ObservationIgnored private let logger = Logger(subsystem: "Kryptic.Tact", category: "Text")

    /// - Parameter place: Where the text was when it was last shown. Its scroll view starts there
    ///   (`TranscriptText`), and so does this: the heights are told for the width the column had, so
    ///   the text is as long as it was before its first paragraph is drawn.
    init(place: TextPlace) {
        kept = place
        if let sight = place.sight, place.width > 0 {
            visible = sight
            width = place.width
            column = place.width
            resumed = sight.minY
        }
    }

    // MARK: What is drawn

    /// What to draw of this transcript. Called by the text as it is drawn: a transcript that is new or
    /// has changed gets its heights here, so that the paragraphs and their heights are never apart.
    /// - Parameters:
    ///   - keeping: A paragraph to draw wherever the text is scrolled to: the one being corrected,
    ///     whose text box would lose what was typed, its caret and its undo if it were made again.
    ///   - stamp: The drawing of the page these come from. For the same one, nothing is compared.
    func rows(of paragraphs: [TranscriptParagraph], in segments: [Segment], language: String,
              keeping: TranscriptParagraph.ID?, stamp: RowStamp) -> RowWindow {
        _ = revision
        guard stamp !== self.stamp else {
            return shown
        }
        self.stamp = stamp
        if paragraphs != self.paragraphs || segments != self.segments || language != self.language {
            read(paragraphs, in: segments, language: language)
        }
        if keeping != self.keeping {
            self.keeping = keeping
            _ = look()
        }
        return shown
    }

    /// Takes a transcript in. A paragraph whose text is as it was keeps its height. One that is drawn
    /// and still has the lines it had keeps the height it was measured at, and says so itself when
    /// that changes.
    ///
    /// The line at the top of what is in sight stays there: speakers named as one person, or a word
    /// replaced everywhere, change the heights of paragraphs over it. The text is drawn for that
    /// place here and put there right after (`settled`), since drawing can't move it.
    private func read(_ paragraphs: [TranscriptParagraph], in segments: [Segment], language: String) {
        let top = column > 0 && visible.height > 0 ? heights.anchor(at: sight.minY) : nil
        let held = top.map { (line: self.paragraphs[$0.row].id, under: $0.under) }
        let drawn = self.drawn
        var known: [TranscriptParagraph.ID: Known] = [:]
        known.reserveCapacity(paragraphs.count)
        var order: [TranscriptParagraph.ID: Int] = [:]
        order.reserveCapacity(paragraphs.count)
        for (row, paragraph) in paragraphs.enumerated() {
            let text = Transcript.text(of: paragraph, in: segments, language: language)
            var entry = self.known[paragraph.id]
            if entry?.text != text || entry?.lines != paragraph.lines {
                let stays = entry?.lines == paragraph.lines && drawn.contains(paragraph.id)
                entry = Known(text: text, lines: paragraph.lines, told: tell(text), measured: stays ? entry?.measured : nil)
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
        reads += 1
        if let resumed {
            // The transcript may be shorter than it was.
            let stop = heights.stop(resumed, visible: visible.height)
            visible.origin.y = stop
            self.resumed = stop
        }
        if let held, course.going(at: .now) == nil, let start = place(of: held.line) {
            let stop = heights.stop(start + held.under, visible: visible.height)
            if abs(stop - sight.minY) > 0.5 {
                expect(stop)
                settling = stop
            }
        }
        _ = look()
    }

    /// Where to put the text once a transcript that changed has been drawn.
    func settled() -> Ask? {
        defer { settling = nil }
        return settling.map(Ask.put)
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

    /// The paragraphs that are drawn.
    private var drawn: Set<TranscriptParagraph.ID> {
        var ids = Set(paragraphs[shown.rows].map(\.id))
        if let kept = shown.kept {
            ids.insert(paragraphs[kept].id)
        }
        return ids
    }

    /// What is in sight, where the text was last put: the scroll view says so a moment later.
    private var sight: CGRect {
        var sight = visible
        sight.origin.y = asked ?? visible.minY
        return sight
    }

    /// The text is put somewhere: it is taken to be there until the scroll view says where it is,
    /// and no longer on its way elsewhere.
    private func expect(_ place: CGFloat) {
        asked = place
        askedUntil = .now + ScrollCourse.grace
        course.ended()
    }

    /// Works out what to draw: the paragraphs in sight and some way around them, so that one is there
    /// before it is seen. Says whether that has changed.
    private func look() -> Bool {
        var next = RowWindow()
        if column > 0, !paragraphs.isEmpty {
            let sight = self.sight
            let around = max(120, sight.height / 4)
            // While the column's width is changing, none over what is in sight: they would wrap
            // anew on every frame, each moving what is in sight, to be answered by scrolling.
            let over = abs(width - column) > 0.5 ? 0 : around
            next = heights.window(from: sight.minY - over, to: sight.maxY + around, keeping: keeping.flatMap { order[$0] })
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
    /// stayed for a moment (`refit`).
    func fit(_ width: CGFloat) -> Ask? {
        guard width > 0, abs(width - self.width) > 0.5 else {
            return nil
        }
        self.width = width
        if column == 0 {
            column = width
            retell(keeping: [])
        }
        if look() {
            redraw()
        }
        return waiting()
    }

    /// Tells every paragraph's height again, for the column as wide as it is now. The ones in `keeping`
    /// are drawn, at this width already, and keep the height they were measured at.
    private func retell(keeping drawn: Set<TranscriptParagraph.ID>) {
        let start = CFAbsoluteTimeGetCurrent()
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
        let took = (CFAbsoluteTimeGetCurrent() - start) * 1_000
        logger.debug("Told \(self.paragraphs.count) heights for \(Double(self.column)) pt in \(took) ms")
    }

    /// The column's width has stayed for a moment: the paragraphs that aren't drawn are told their
    /// heights for it, and the ones over what is in sight are drawn again. Says where to put the text
    /// for what is at the top of what is in sight to stay there.
    func refit() -> Ask? {
        guard column > 0, abs(width - column) > 0.5 else {
            return nil
        }
        column = width
        let top = heights.anchor(at: sight.minY)
        retell(keeping: drawn)
        var ask: Ask?
        if let top, course.going(at: .now) == nil, let start = heights.place(of: top) {
            let stop = heights.stop(start, visible: visible.height)
            if abs(stop - sight.minY) > 0.5 {
                expect(stop)
                ask = .put(stop)
            }
        }
        if look() {
            redraw()
        }
        return ask
    }

    /// A paragraph that is drawn is this tall.
    /// - Returns: Where to put the text at once, when the paragraph ends over what is in sight and
    ///   is another height than it was taken to be: what is in sight then stays where it is. Not
    ///   while the text is on its way somewhere, which would stop it.
    func measured(_ id: TranscriptParagraph.ID, as height: CGFloat) -> Ask? {
        guard let row = order[id], height > 0 else {
            return nil
        }
        if known[id]?.measured == nil, let told = known[id]?.told, abs(told - height) > 0.5 {
            // Told right, the text never changes its length. An offer line or a text box makes a
            // paragraph taller than its text; anything else here is the telling gone wrong.
            let wide = Double(column)
            logger.debug("Paragraph \(row): told \(Double(told)) pt, drawn \(Double(height)) pt, \(wide) pt wide")
        }
        known[id]?.measured = height
        let sight = self.sight
        var hold = course.going(at: .now) == nil ? heights.hold(at: sight.minY, when: row, becomes: height) : 0
        if hold < 0, sight.maxY >= length - 0.5 {
            // At the text's end the scroll view follows a text that gets shorter by itself.
            hold = 0
        }
        guard abs(heights.set(height, of: row)) > 0.01 else {
            return nil
        }
        if hold != 0 {
            expect(sight.minY + hold)
        }
        if look() {
            redraw()
        }
        return hold != 0 ? asked.map(Ask.put) : nil
    }

    /// The text area is this tall. The scroll view says so too, with what is in sight, but when it
    /// first does is its own matter, and until the text knows how much of it is in sight it draws only
    /// its first paragraphs.
    func size(_ tall: CGFloat) -> Ask? {
        guard abs(tall - visible.height) > 0.5 else {
            return nil
        }
        visible.size.height = tall
        if look() {
            redraw()
        }
        return waiting()
    }

    /// The scroll view says what is in sight and how long the text is.
    /// - Returns: Whether the text got to where it was sent, and what to do next for a line the
    ///   search found.
    func show(_ sight: TextSight) -> (arrived: Bool, ask: Ask?) {
        let now = ContinuousClock.now
        let arrived = course.reached(sight.rect.minY, at: now)
        visible = sight.rect
        length = sight.length
        if let asked, abs(sight.rect.minY - asked) <= 0.5 || now >= askedUntil {
            self.asked = nil
        }
        var ask: Ask?
        if let resumed {
            // A scroll view starts where it is told to. Should one not, the text is put there.
            self.resumed = nil
            if abs(sight.rect.minY - resumed) > 0.5 {
                expect(resumed)
                ask = .put(resumed)
            }
        } else if sight.rect.height > 0, width > 0 {
            kept.sight = sight.rect
            kept.width = width
        }
        if look() {
            redraw()
        }
        return (arrived, ask ?? waiting())
    }

    /// The scroll view says how the text is moving. Says whether the user is moving it: by a swipe,
    /// the wheel, the scroll bar's knob or a click beside the knob, which all come as a gesture.
    func moves(_ phase: ScrollPhase) -> Bool {
        guard phase == .tracking || phase == .interacting else {
            return false
        }
        course.ended()
        asked = nil
        wanted = nil
        return true
    }

    // MARK: Where the text goes

    /// Where the text is, or is on its way to. On its way somewhere, the text is taken to be there
    /// already: where it is at that moment says nothing about where a line will be.
    private var resting: CGFloat {
        course.going(at: .now) ?? sight.minY
    }

    /// Sends the text to a place, in the movement `Motion.scroll` plays: at once with Reduce Motion.
    private func glide(to place: CGFloat) -> Ask {
        let lasting: Duration = Motion.scroll == nil ? .zero : .seconds(Motion.scrollSeconds)
        course.sent(to: place, lasting: lasting, at: .now)
        asked = nil
        return .glide(place)
    }

    /// How far down the text a line starts: where its paragraph does, and its share of the paragraph's
    /// height. Nil before the heights are known, and for a line that is in no paragraph.
    private func place(of line: Int) -> CGFloat? {
        guard column > 0, let row = Transcript.paragraph(of: line, in: paragraphs) else {
            return nil
        }
        let share = Transcript.share(before: line, in: paragraphs[row], of: segments)
        return heights.top(of: row) + heights[row] * CGFloat(share)
    }

    /// Where the text goes for the line being played: it scrolls only when the line leaves the middle
    /// of what is in sight, and then brings it up to where the middle starts, so reading isn't
    /// interrupted by every sentence. Nil for a line that is left alone.
    func aim(at line: Int) -> Ask? {
        guard let start = place(of: line),
              let stop = heights.aim(at: start, from: resting, visible: visible.height, middle: Self.middle) else {
            return nil
        }
        return glide(to: stop)
    }

    /// Goes to a line the search found: with the line in the middle of what is in sight. Before the
    /// text knows its size the line is kept, and gone to as soon as it does.
    func find(_ line: Int) -> Ask? {
        wanted = line
        return waiting()
    }

    /// Sends the text to the line that is waiting to be shown, once that can be told, until it is
    /// there. A text that was just made may be sent before its scroll view has it at its full length,
    /// and then goes nowhere: it is sent again when the scroll view says how long it is.
    private func waiting() -> Ask? {
        guard let line = wanted, column > 0, visible.height > 0 else {
            return nil
        }
        guard let start = place(of: line) else {
            wanted = nil
            return nil
        }
        let stop = heights.stop(start - visible.height / 2, visible: visible.height)
        guard abs(stop - visible.minY) > 0.5 else {
            // There.
            wanted = nil
            return nil
        }
        if let going = course.going(at: .now), abs(going - stop) <= 0.5 {
            // On its way there, unless it never set off.
            guard let sentFrom, abs(visible.minY - sentFrom.rect.minY) <= 0.5, abs(length - sentFrom.length) > 0.5 else {
                return nil
            }
        }
        sentFrom = TextSight(rect: visible, length: length)
        return glide(to: stop)
    }

    /// Stops the text where it is, when it is on its way somewhere: a sentence that was clicked is
    /// in view, and would be carried out of it.
    func stay() -> Ask? {
        guard course.going(at: .now) != nil else {
            return nil
        }
        expect(visible.minY)
        return .put(visible.minY)
    }
}
