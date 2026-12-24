import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

/// How a transcript's text is laid out in its scroll view: how tall each paragraph is, which
/// paragraphs are drawn, and where the text is put or sent.
///
/// Every paragraph's height is told from its text before it is drawn (`TextHeights`). Those near what is
/// in sight are told at once. The others are told away from the main thread, and are guesses for the
/// moment that takes: the text then has nearly the length it will have, and is sent nowhere far away
/// yet. Only the paragraphs near what is in sight are drawn, between room as tall as the rest
/// (`RowHeights`), and any place in the text can be gone to by how far down it is. A lazy stack guesses
/// the heights of the rows it has not laid out and corrects the whole length as they come into sight:
/// dragged by its knob, the scroll bar then moved the text now fast, now slow, and a place far away
/// could not be gone to in one movement.
///
/// It belongs to one scroll view, made and gone with it (`TranscriptText`), and starts from where the
/// page says the text was (`TextPlace`), with the heights the page has kept. The text reads
/// `rows(of:in:language:keeping:stamp:)` and is drawn again when what that gives changes; nothing here
/// draws the page around the text again.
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
    /// For how long after a new text got its first width another one is taken at once. As the app
    /// starts, the column passes through a width it doesn't keep (measured: 315 pt, then 777 pt). A
    /// text that comes back after the summary has its heights already, and a width that only passes
    /// must not make guesses of them: it waits for the width to stay (`settle`), as for any later
    /// change.
    nonisolated static let fresh: Duration = .milliseconds(500)
    /// For how long after a text that came back first said where it is, it is put where it is sent,
    /// without the movement. Measured on a Mac: a movement asked together with that first report
    /// starts from the text's very start, and the whole text flies by. Asked 103 ms later it starts
    /// from where the text is. A put lands right.
    nonisolated static let landing: Duration = .milliseconds(150)

    /// Something to do with the text's place: put it there at once, or move it there with
    /// `Motion.scroll`. The text does it (`TranscriptText.act`), since the place is its scroll view's.
    enum Ask: Equatable {
        case put(CGFloat)
        case glide(CGFloat)
    }

    /// Counted up when what the text draws changes by something other than the transcript itself. The
    /// text reads it, and is drawn again.
    private var revision = 0
    /// The column's width now. The text reads it too: once it has stayed for a moment, the heights
    /// are told again for it (`refit`).
    private(set) var width: CGFloat = 0
    /// The drawing of the page that the transcript was last taken from.
    @ObservationIgnored private var stamp: RowStamp?
    /// A paragraph that stays drawn wherever the text is scrolled to.
    @ObservationIgnored private var keeping: TranscriptParagraph.ID?
    @ObservationIgnored private var shown = RowWindow()
    /// What the scroll view last said: the part of the text that is in sight, and the text's length.
    @ObservationIgnored private var visible = CGRect.zero
    @ObservationIgnored private var length: CGFloat = 0
    /// Where the text was put, until the scroll view says that it is there or anywhere else than where
    /// it was before, and until when at the latest that is waited for.
    @ObservationIgnored private var asked: CGFloat?
    @ObservationIgnored private var askedUntil = ContinuousClock.now
    /// Where the scroll view had the text when it was put somewhere. It may say so once more, with a
    /// new length, before it has put the text where it was asked to.
    @ObservationIgnored private var askedFrom: CGFloat = 0
    /// Where the text is on its way to, after it was sent somewhere.
    @ObservationIgnored private var course = ScrollCourse()
    /// A line the search found, to go to as soon as the text knows its size, until it is there
    /// or something newer is asked of the text.
    @ObservationIgnored private var wanted: Int?
    /// Where the text was, and how long the scroll view had it to be, when it was last sent there.
    @ObservationIgnored private var sentFrom: TextSight?
    /// The line being played, when some heights were guesses: it is brought into view once they are in.
    @ObservationIgnored private var missed: Int?
    /// Counted up for every transcript taken in, and when heights that were guesses are in. The text
    /// looks at it after it was drawn, and then asks `settled` where to put itself.
    @ObservationIgnored private(set) var reads = 0
    @ObservationIgnored private var settling: CGFloat?
    /// Where the page has the text to be, written here as the text moves.
    @ObservationIgnored private let kept: TextPlace
    /// The transcript and its paragraphs' heights, which the page keeps.
    @ObservationIgnored private let heights: TextHeights
    /// When this layout took the column's first width. None for a text that came back with its heights.
    @ObservationIgnored private var began: ContinuousClock.Instant?
    /// Where the text starts when it comes back, until the scroll view first says where it is.
    @ObservationIgnored private var resumed: CGFloat?
    /// When the scroll view of a text that came back first said where it is (`landing`). None for a
    /// new text.
    @ObservationIgnored private var started: ContinuousClock.Instant?

    /// - Parameter place: Where the text was when it was last shown. Its scroll view starts there
    ///   (`TranscriptText`), and so does this: the heights are still known for the width the column had,
    ///   so the text is as long as it was before its first paragraph is drawn.
    init(place: TextPlace) {
        kept = place
        heights = place.heights
        if let sight = place.sight, place.width > 0 {
            visible = sight
            width = place.width
            resumed = sight.minY
        }
    }

    private var paragraphs: [TranscriptParagraph] { heights.paragraphs }
    private var segments: [Segment] { heights.segments }
    /// Where each paragraph starts, and how long the text is.
    private var table: RowHeights { heights.table }
    /// The column's width that the heights are for. None until the text has been laid out once.
    private var column: CGFloat { heights.column }
    /// Whether the text can be sent to a line. While some heights are guesses, a line far away is not
    /// where the table has it: sent there, the text would be sent a second time when the heights come in.
    private var ready: Bool { column > 0 && !heights.guessing }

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
        let first = self.stamp == nil
        self.stamp = stamp
        if first {
            // Only now is this the layout of a text that is shown: one is made each time the page is
            // drawn, and only the first is kept.
            heights.layout = self
        }
        if !heights.holds(paragraphs, in: segments, language: language) {
            read(paragraphs, in: segments, language: language)
        } else if first {
            resume()
            heights.tell(near: sight.minY)
            _ = look()
        }
        if keeping != self.keeping {
            self.keeping = keeping
            _ = look()
        }
        return shown
    }

    /// Takes a transcript in (`TextHeights.read`).
    ///
    /// The line at the top of what is in sight stays there: speakers named as one person, or a word
    /// replaced everywhere, change the heights of paragraphs over it. The text is drawn for that
    /// place here and put there right after (`settled`), since drawing can't move it.
    private func read(_ paragraphs: [TranscriptParagraph], in segments: [Segment], language: String) {
        // A text that comes back starts at the line that was at the top when it went.
        let held = resumed == nil ? anchor(at: sight.minY) : kept.anchor
        heights.read(paragraphs, in: segments, language: language, drawn: drawn)
        reads += 1
        // The heights where the text will be are told before it is put there: how far down its paragraph
        // the line is goes by the paragraph's height.
        tell(near: held.flatMap { place(of: $0) })
        if resumed != nil {
            resume()
        } else if let held, let start = place(of: held), let stop = hold(at: start) {
            settling = stop
        }
        _ = look()
    }

    /// Has the heights told where the text will be once it is put at this place: where it is, for none.
    private func tell(near place: CGFloat?) {
        heights.tell(near: table.stop(place ?? sight.minY, visible: visible.height))
    }

    /// A text that comes back starts at the line that was at the top, wherever that is now: the
    /// transcript may have changed while the text was away. It may be shorter than it was, too.
    private func resume() {
        guard let resumed else {
            return
        }
        let start = kept.anchor.flatMap { place(of: $0) } ?? resumed
        let stop = table.stop(start, visible: visible.height)
        visible.origin.y = stop
        self.resumed = stop
    }

    /// Takes the text to be at a place that has moved, for what is there to stay at the top of what is
    /// in sight.
    /// - Returns: Where to put the text. Nil when it is there, and while it is on its way somewhere,
    ///   which would stop it.
    private func hold(at start: CGFloat) -> CGFloat? {
        let stop = table.stop(start, visible: visible.height)
        guard course.going(at: .now) == nil, abs(stop - sight.minY) > 0.5 else {
            return nil
        }
        expect(stop)
        if resumed != nil {
            // The text has just come back, and starts here now: where it was to start is older.
            resumed = stop
        }
        return stop
    }

    /// Takes in heights that were told away from the main thread. What is at the top of what is in sight
    /// stays there: the text is drawn again, and then asks `settled` where to put itself.
    /// - Parameter take: Writes the heights into the table.
    func told(_ take: () -> Void) {
        let top = table.anchor(at: sight.minY)
        take()
        if let top, let start = table.place(of: top), let stop = hold(at: start) {
            settling = stop
        }
        _ = look()
        reads += 1
        redraw()
    }

    /// Where to put the text once a transcript or heights that changed have been drawn. Nowhere when it
    /// was sent somewhere since they were taken in: that is newer.
    func settled() -> Ask? {
        defer { settling = nil }
        guard course.going(at: .now) == nil else {
            return nil
        }
        return next(or: settling)
    }

    /// Sees to what was waiting for the heights. A missed line being played comes first: where it sends
    /// the text is worked out from where the text belongs now (`stop`), and is newer. A line the search
    /// found comes last.
    private func next(or stop: CGFloat? = nil) -> Ask? {
        if let line = missed, let ask = aim(at: line) {
            return ask
        }
        return stop.map(Ask.put) ?? waiting()
    }

    /// A place in the text as it is now, told by the line whose paragraph it is in. Nil before the
    /// text has been laid out.
    private func anchor(at place: CGFloat) -> LineAnchor? {
        guard column > 0, visible.height > 0, let top = table.anchor(at: place) else {
            return nil
        }
        let line = paragraphs[top.row].id
        guard segments.indices.contains(line) else {
            return nil
        }
        return LineAnchor(line: line, start: segments[line].start, under: top.under)
    }

    /// Where such a place is in the transcript as it is now: the line is known again by when it starts.
    private func place(of anchor: LineAnchor) -> CGFloat? {
        guard let line = Transcript.line(startingAt: anchor.start, near: anchor.line, in: segments),
              let start = place(of: line) else {
            return nil
        }
        return start + anchor.under
    }

    /// The paragraphs that are drawn.
    private var drawn: Set<TranscriptParagraph.ID> {
        var ids = Set(paragraphs[shown.rows].map(\.id))
        if let kept = shown.kept {
            ids.insert(paragraphs[kept].id)
        }
        return ids
    }

    /// What is in sight, where the text was last put: the scroll view says so a moment later. When it
    /// says nothing for longer than that, the text is where it last said.
    private var sight: CGRect {
        var sight = visible
        if let asked, ContinuousClock.now < askedUntil {
            sight.origin.y = asked
        }
        return sight
    }

    /// The text is put somewhere: it is taken to be there until the scroll view says where it is,
    /// and no longer on its way elsewhere.
    private func expect(_ place: CGFloat) {
        if asked == nil || ContinuousClock.now >= askedUntil {
            // Put somewhere several times before the scroll view says anything, it starts from the
            // same place each time.
            askedFrom = visible.minY
        }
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
            next = table.window(from: sight.minY - over, to: sight.maxY + around, keeping: keeping.flatMap { heights.row(of: $0) })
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
    /// The first time, the heights are told for it. After that the paragraphs that are drawn follow a
    /// new width by themselves, and the others are told again once the width has stayed for a moment
    /// (`refit`). A new text that only just got its first width doesn't wait for that (`fresh`).
    func fit(_ width: CGFloat) -> Ask? {
        guard width > 0, abs(width - self.width) > 0.5 else {
            return nil
        }
        self.width = width
        if column == 0 {
            heights.fit(width)
            began = ContinuousClock.now
            heights.tell(near: sight.minY)
        } else if let began, abs(width - column) > 0.5, ContinuousClock.now < began + Self.fresh {
            return refit()
        }
        if look() {
            redraw()
        }
        return waiting()
    }

    /// The column's width has stayed for a moment: the paragraphs that aren't drawn get their heights
    /// for it, and the ones over what is in sight are drawn again. Most of those heights are guesses
    /// until they have been told away from the main thread (`told`).
    /// - Returns: Where to put the text for what is at the top of what is in sight to stay there, or
    ///   what to do for a line that was waiting: with every height told here, no `told` follows. A
    ///   line being played that was missed comes first (`next`).
    func refit() -> Ask? {
        guard column > 0, abs(width - column) > 0.5 else {
            return nil
        }
        let top = table.anchor(at: sight.minY)
        heights.refit(width, drawn: drawn)
        tell(near: top.flatMap { table.place(of: $0) })
        let stop = top.flatMap { table.place(of: $0) }.flatMap { hold(at: $0) }
        if look() {
            redraw()
        }
        return next(or: stop)
    }

    /// A paragraph that is drawn is this tall.
    /// - Returns: Where to put the text at once, when the paragraph ends over what is in sight and
    ///   is another height than it was taken to be: what is in sight then stays where it is. Not
    ///   while the text is on its way somewhere, which would stop it.
    func measured(_ id: TranscriptParagraph.ID, as height: CGFloat) -> Ask? {
        guard let row = heights.row(of: id), height > 0 else {
            return nil
        }
        let sight = self.sight
        let total = table.total
        var hold = course.going(at: .now) == nil ? table.hold(at: sight.minY, when: row, becomes: height) : 0
        if hold < 0, sight.maxY >= total - 0.5 {
            // At the text's end the scroll view follows a text that gets shorter by itself.
            hold = 0
        }
        guard heights.measured(height, of: id) else {
            return nil
        }
        if hold != 0 {
            expect(sight.minY + hold)
            if resumed != nil {
                // The text has just come back, and starts here now: where it was to start is older.
                resumed = asked
            }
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
        let place = sight.rect.minY
        if let asked, abs(place - asked) <= 0.5 || abs(place - askedFrom) > 0.5 || now >= askedUntil {
            // It is there, or the scroll view has moved it since, or has had its time. Said to be where
            // it was before, it has yet to be put there.
            self.asked = nil
        }
        var ask: Ask?
        if let resumed {
            // A scroll view starts where it is told to. Should one not, the text is put there.
            self.resumed = nil
            started = now
            if abs(sight.rect.minY - resumed) > 0.5 {
                expect(resumed)
                ask = .put(resumed)
            }
        } else if sight.rect.height > 0, width > 0 {
            kept.keep(sight.rect, width: width, anchor: anchor(at: sight.rect.minY))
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
        missed = nil
        // What is drawn may have been worked out for where the text was put.
        if look() {
            redraw()
        }
        return true
    }

    // MARK: Where the text goes

    /// Where the text is, or is on its way to. On its way somewhere, the text is taken to be there
    /// already: where it is at that moment says nothing about where a line will be.
    private var resting: CGFloat {
        course.going(at: .now) ?? sight.minY
    }

    /// Sends the text to a place with `Motion.scroll`: at once with Reduce Motion, or just come back
    /// (`landing`).
    private func glide(to place: CGFloat) -> Ask {
        if resumed != nil {
            // The scroll view has yet to say where it is: the text starts at this place instead.
            resumed = place
            return land(at: place)
        }
        if let started, ContinuousClock.now < started + Self.landing {
            return land(at: place)
        }
        let lasting: Duration = Motion.scroll == nil ? .zero : .seconds(Motion.scrollSeconds)
        course.sent(to: place, lasting: lasting, at: .now)
        asked = nil
        return .glide(place)
    }

    /// Puts the text at a place instead of sending it there. What to draw there is worked out in the
    /// same update: otherwise the text could be at the place a frame before its paragraphs are drawn.
    private func land(at place: CGFloat) -> Ask {
        expect(place)
        if look() {
            redraw()
        }
        return .put(place)
    }

    /// How far down the text a line starts: where its paragraph does, and its share of the paragraph's
    /// height. Nil before the heights are known, and for a line that is in no paragraph.
    private func place(of line: Int) -> CGFloat? {
        guard column > 0, let row = Transcript.paragraph(of: line, in: paragraphs) else {
            return nil
        }
        let share = Transcript.share(before: line, in: paragraphs[row], of: segments)
        return table.top(of: row) + table[row] * CGFloat(share)
    }

    /// Where the text goes for the line being played: it scrolls only when the line leaves the middle
    /// of what is in sight, and then brings it up to where the middle starts, so reading isn't
    /// interrupted by every sentence. Nil for a line that is left alone, as each is while the heights
    /// are guesses: it is kept (`missed`), and brought into view once they are in.
    func aim(at line: Int) -> Ask? {
        // The search turns following off: the user has played, sought or clicked since.
        wanted = nil
        guard ready else {
            missed = line
            return nil
        }
        missed = nil
        guard let start = place(of: line),
              let stop = table.aim(at: start, from: resting, visible: visible.height, middle: Self.middle) else {
            return nil
        }
        return glide(to: stop)
    }

    /// Goes to a line the search found: with the line in the middle of what is in sight. Before the
    /// text knows its size and its heights the line is kept, and gone to as soon as it does.
    func find(_ line: Int) -> Ask? {
        wanted = line
        missed = nil
        return waiting()
    }

    /// Sends the text to the line that is waiting to be shown, once that can be told, until it is
    /// there. A text that was just made may be sent before its scroll view has it at its full length,
    /// and then goes nowhere: it is sent again when the scroll view says how long it is.
    private func waiting() -> Ask? {
        guard let line = wanted, ready, visible.height > 0 else {
            return nil
        }
        guard let start = place(of: line) else {
            wanted = nil
            return nil
        }
        let stop = table.stop(start - visible.height / 2, visible: visible.height)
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
    /// in view, and would be carried out of it. A line the search found before that is no longer
    /// gone to.
    func stay() -> Ask? {
        wanted = nil
        missed = nil
        guard course.going(at: .now) != nil else {
            return nil
        }
        expect(visible.minY)
        return .put(visible.minY)
    }
}
