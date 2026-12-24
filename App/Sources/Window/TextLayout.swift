import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

/// How a transcript's text is laid out in its scroll view: how tall each paragraph is, which paragraphs are drawn, and where the text is put or sent.
///
/// Every paragraph's height is told from its text (`TextHeights`), with a guess in its place until it is. So only the paragraphs near what is in
/// sight are drawn, between room as tall as the rest (`RowHeights`), and any place in the text can be gone to by how far down it is. A lazy stack
/// guesses the heights of the rows it has not laid out and corrects the whole length as they come into sight: dragged by its knob, the scroll bar
/// then moved the text now fast, now slow, and a place far away could not be gone to in one movement.
///
/// It belongs to one scroll view, made and gone with it (`TranscriptText`), and starts from where the page says the text was (`TextPlace`), with the
/// heights the page has kept. The text reads `rows(of:in:language:taller:stamp:)` and is drawn again when what that gives changes; nothing here draws
/// the page around the text again.
@MainActor
@Observable
final class TextLayout {
    /// Counted up when what the text draws changes by something other than the transcript itself. The text reads it, and is drawn again.
    private var revision = 0
    /// The column's width now. The text reads it too: once it has stayed for a moment, the heights are told again for it (`refit`).
    private(set) var width: CGFloat = 0
    /// The drawing of the page that the transcript was last taken from.
    @ObservationIgnored private var stamp: RowStamp?
    /// A paragraph that stays drawn wherever the text is scrolled to.
    @ObservationIgnored private var keeping: TranscriptParagraph.ID?
    @ObservationIgnored private var shown = RowWindow()
    /// What the scroll view last said: the part of the text that is in sight, and the text's length.
    @ObservationIgnored private var visible = CGRect.zero
    @ObservationIgnored private var length: CGFloat = 0
    /// Where the text was put, until the scroll view says that it is there or has moved it since, and until when at the latest that is waited for.
    @ObservationIgnored private var asked: CGFloat?
    @ObservationIgnored private var askedUntil = ContinuousClock.now
    /// Where the scroll view had the text when it was put somewhere. It may say so once more, with a new length, before the text is there.
    @ObservationIgnored private var askedFrom: CGFloat = 0
    /// Where the text is on its way to, after it was sent somewhere.
    @ObservationIgnored private var course = ScrollCourse()
    /// A line the search found, to go to as soon as the text can be sent (`waiting`), until it is there or something newer is asked of the text.
    @ObservationIgnored private var wanted: Int?
    /// Where the text was, and how long the scroll view had it to be, when it was last sent there.
    @ObservationIgnored private var sentFrom: TextSight?
    /// The line being played, when the text could not be sent to it yet (`aim`): it is brought into view once it can be.
    @ObservationIgnored private var missed: Int?
    /// Counted up for every transcript taken in, and each time heights change with the text held in its place (`holding`). The text looks at
    /// it after it was drawn, and then asks `settled` where to put itself.
    @ObservationIgnored private(set) var reads = 0
    @ObservationIgnored private var settling: CGFloat?
    /// Where the page has the text to be, written here as the text moves.
    @ObservationIgnored private let kept: TextPlace
    /// The transcript and its paragraphs' heights, which the page keeps.
    @ObservationIgnored private let heights: TextHeights
    /// When the heights were first guessed here (`begin`). None for a text that came back with its heights.
    @ObservationIgnored private var began: ContinuousClock.Instant?
    /// Where the text belongs when it comes back, until its scroll view first says where it is and the text is put there (`show`).
    @ObservationIgnored private var resumed: CGFloat?
    /// When the scroll view of a text that came back first said where it is (`landing`). None for a new text.
    @ObservationIgnored private var started: ContinuousClock.Instant?

    /// - Parameter place: Where the text was when it was last shown, and belongs again: it is put there as soon as its scroll view says where it
    ///   is (`show`). The heights are still known for the width the column had, so it is as long as it was before its first paragraph is drawn.
    init(place: TextPlace) {
        kept = place
        heights = place.heights
        if let sight = place.sight, place.width > 0 {
            visible = sight
            width = place.width
            resumed = sight.minY
        } else if let last = Self.last {
            // A new text starts in the room the last one had, until its own layout says otherwise.
            visible.size.height = last.height
            width = last.width
        }
    }

    private var paragraphs: [TranscriptParagraph] { heights.paragraphs }
    private var segments: [Segment] { heights.segments }
    /// Where each paragraph starts, and how long the text is.
    private var table: RowHeights { heights.table }
    /// The column's width that the heights are for. 0 until it and the text area's height are known.
    private var column: CGFloat { heights.column }
    /// Whether the text can be sent to a line. While some heights are guesses, a line far away is not where the table has it: sent there,
    /// the text would be sent a second time when the heights come in. While the column's width is changing, the heights are still for the
    /// old width: a line gone to by them would be off once they are told for the new one.
    private var ready: Bool { column > 0 && abs(width - column) <= 0.5 && !heights.guessing }
    /// How far around what is in sight paragraphs are drawn at least, so that one is there before it is seen.
    private var around: CGFloat { max(120, visible.height / 4) }

    // MARK: What is drawn

    /// What to draw of this transcript. Called by the text as it is drawn: a transcript that is new or has changed gets its heights here, so that the
    /// paragraphs and their heights are never apart.
    /// - Parameters:
    ///   - taller: The paragraphs that are taller than their text for now. `box` is the one being corrected: it is drawn wherever the text is
    ///     scrolled to, since its text box would lose what was typed, its caret and its undo if it were made again. `offer` has an offer line under
    ///     it.
    ///   - stamp: The drawing of the page these come from. For the same one, nothing is compared.
    func rows(of paragraphs: [TranscriptParagraph], in segments: [Segment], language: String,
              taller: (box: TranscriptParagraph.ID?, offer: TranscriptParagraph.ID?), stamp: RowStamp) -> RowWindow {
        _ = revision
        guard stamp !== self.stamp else {
            return shown
        }
        let first = self.stamp == nil
        self.stamp = stamp
        if first {
            // Only now is this the layout of a text that is shown: one is made each time the page is drawn, and only the first is kept.
            heights.layout = self
        }
        let before = self.keeping
        self.keeping = taller.box
        // Paragraphs that are no longer taller than their text. One that is not drawn is never measured without its text box or its offer line.
        let gone = heights.leaving([taller.box, taller.offer]).subtracting(drawn)
        if !heights.holds(paragraphs, in: segments, language: language) {
            read(paragraphs, in: segments, language: language, gone: gone)
        } else if first {
            // The text comes back: nothing of it is drawn yet.
            heights.forget(gone)
            heights.tell(at: kept.anchor)
            resume()
            tell()
            // Told just now, a paragraph over that place may have moved it.
            resume()
            _ = look()
        } else if !gone.isEmpty {
            holding { heights.forget(gone) }
        } else if taller.box != before {
            _ = look()
        }
        if first, column == 0 {
            // A new text that starts in the room the last one had draws its first paragraphs now.
            begin()
            _ = look()
        }
        return shown
    }

    /// Takes a transcript in (`TextHeights.read`). The line at the top of what is in sight stays there: speakers named as one person, or a word
    /// replaced everywhere, change the heights of paragraphs over it. The text is drawn for that place here and put there right after (`settled`),
    /// since drawing can't move it.
    /// - Parameter gone: Paragraphs that were taller than their text, are so no more and are not drawn.
    private func read(_ paragraphs: [TranscriptParagraph], in segments: [Segment], language: String, gone: Set<TranscriptParagraph.ID>) {
        // A text that comes back starts at the line that was at the top when it went.
        let held = resumed == nil ? anchor(at: sight.minY) : kept.anchor
        let old = self.segments
        // After the line at the top was taken, so that what is in sight stays where it is.
        heights.forget(gone)
        let drawn = self.drawn
        if self.paragraphs.map(\.id) != paragraphs.map(\.id) {
            // What is drawn is known by its rows, which are other paragraphs now: only what has to be drawn is.
            shown = RowWindow()
        }
        heights.read(paragraphs, in: segments, language: language, drawn: drawn)
        reads += 1
        // Lines that were waiting are known again by when they start: a correction may have given them other numbers.
        wanted = heights.line(wanted, of: old)
        missed = heights.line(missed, of: old)
        // The heights where the text will be are told before it is put there.
        heights.tell(at: held)
        tell(near: held.flatMap { heights.place(of: $0) })
        if resumed != nil {
            resume()
        } else if let held, let start = heights.place(of: held), let stop = hold(at: start) {
            settling = stop
        }
        _ = look()
        let left = drawn.subtracting(self.drawn)
        if !left.isEmpty {
            // Only a paragraph that is drawn says how tall it is, and what these ones measured may have been with the text they had.
            holding { heights.forget(left) }
        }
    }

    /// Has the heights told where the text will be once it is put at this place: where it is, for none. They are told as far over and under
    /// what is in sight as paragraphs have to be drawn, and no further: each holds up the frame the text is drawn in. One drawn over it from a
    /// guess has to be measured, and answered by putting the text. The others are told away from the main thread (`TextHeights`).
    private func tell(near place: CGFloat? = nil) {
        let top = table.stop(place ?? sight.minY, visible: visible.height)
        heights.tell(from: top - around, to: top + visible.height + around)
    }

    /// A text that comes back starts at the line that was at the top, wherever that is now: the
    /// transcript may have changed while the text was away. It may be shorter than it was, too.
    private func resume() {
        guard let resumed else {
            return
        }
        let start = kept.anchor.flatMap { heights.place(of: $0) } ?? resumed
        let stop = table.stop(start, visible: visible.height)
        visible.origin.y = stop
        self.resumed = stop
    }

    /// Takes the text to be at a place that has moved, for what is there to stay at the top of what is in sight.
    /// - Returns: Where to put the text. Nil when it is there, and while it is on its way somewhere, which would stop it.
    private func hold(at start: CGFloat) -> CGFloat? {
        let stop = table.stop(start, visible: visible.height)
        guard course.going(at: .now) == nil, abs(stop - sight.minY) > 0.5 else {
            return nil
        }
        expect(stop)
        return stop
    }

    /// Takes in heights that were told away from the main thread. What is at the top of what is in sight
    /// stays there: the text is drawn again, and then asks `settled` where to put itself.
    /// - Parameter take: Writes the heights into the table.
    func told(_ take: () -> Void) {
        holding(take)
        redraw()
    }

    /// Changes heights with what is at the top of what is in sight staying there: the text is drawn for it, and asks `settled` where to go.
    private func holding(_ change: () -> Void) {
        let top = table.anchor(at: sight.minY)
        change()
        if let top, let start = table.place(of: top), let stop = hold(at: start) {
            settling = stop
        }
        _ = look()
        reads += 1
    }

    /// Where to put the text once a transcript or heights that changed have been drawn, or what to do
    /// for a line that was waiting when it is in its place already. Nothing while the text is on its way
    /// somewhere. No put is lost by that: the text is not sent anywhere while one is to come (`putting`).
    func settled() -> Ask? {
        defer { self.settling = nil }
        guard course.going(at: .now) == nil else {
            return nil
        }
        guard let settling else {
            return next()
        }
        // Put where it belongs first, and taken to be there from now (`putting`). A line that was waiting is seen to when the scroll view
        // says so (`show`): sent on its way at once, the text would set off from where it was.
        expect(settling)
        return .put(settling)
    }

    /// Sees to a line that was waiting, if the text can be sent to it by now: the line being played that was missed, or else the one the search
    /// found. The text also asks this a moment after it was put somewhere: the scroll view may have said nothing, because the text was there already.
    func next() -> Ask? {
        if let line = missed, let ask = aim(at: line) {
            return ask
        }
        return waiting()
    }

    /// A place in the text as it is now, told by a line (`TextHeights`). Nil too before the text knows how much of it is in sight.
    private func anchor(at place: CGFloat) -> LineAnchor? {
        visible.height > 0 ? heights.anchor(at: place) : nil
    }

    /// The paragraphs that are drawn. Not one that was drawn only for its text box, once that is closed.
    private var drawn: Set<TranscriptParagraph.ID> {
        var ids = Set(paragraphs[shown.rows].map(\.id))
        if let kept = shown.kept, paragraphs[kept].id == keeping {
            ids.insert(paragraphs[kept].id)
        }
        return ids
    }

    /// What is in sight, where the text was last put: the scroll view says so a moment later. When it says nothing for longer than that, the text
    /// is where it last said. Put further down than it goes, as when its paragraphs turned out shorter since, it is at its end.
    private var sight: CGRect {
        var sight = visible
        if let asked, ContinuousClock.now < askedUntil {
            sight.origin.y = table.stop(asked, visible: sight.height)
        }
        return sight
    }

    /// The text was put somewhere, and its scroll view has yet to say that it is there. Sent on its way
    /// now, it would set off from where it was before: a line waits until the scroll view says (`show`).
    private var putting: Bool {
        settling != nil || (asked != nil && ContinuousClock.now < askedUntil)
    }

    /// The text is put somewhere: it is taken to be there until the scroll view says where it is, and no longer on its way elsewhere.
    private func expect(_ place: CGFloat) {
        if asked == nil || ContinuousClock.now >= askedUntil {
            // Put somewhere several times before the scroll view says anything, it starts from the same place each time.
            askedFrom = visible.minY
        }
        asked = place
        askedUntil = .now + ScrollCourse.grace
        course.ended()
        if settling != nil {
            // Put somewhere newer before it asked where to settle, the text settles there.
            settling = place
        }
        if resumed != nil {
            // It has only just come back, and belongs here now: where it was before is older.
            resumed = place
        }
    }

    /// Works out what to draw: the paragraphs in sight and some way around them, so that one is there before it is seen, and with them the ones
    /// that are drawn already and are less than a text area's height away. One that comes in is made from nothing, and a tall one takes most of a
    /// frame; one that stays is left as it is. Says whether what to draw has changed.
    /// - Parameter share: How much wider than they have to be paragraphs are drawn: a share of the way to a text area's height (`widen`).
    private func look(wide share: CGFloat = 0) -> Bool {
        var next = RowWindow()
        if column > 0, !paragraphs.isEmpty {
            let sight = self.sight
            let box = keeping.flatMap { heights.row(of: $0) }
            if abs(width - column) > 0.5 {
                // While the column's width is changing, as few as can be, and none over what is in sight: they wrap anew on every frame, and
                // each one over it moves what is in sight, to be answered by scrolling.
                next = table.window(from: sight.minY, to: sight.maxY + around, keeping: box)
            } else {
                let room = max(0, sight.height - around)
                let near = around + room * share
                next = table.window(from: sight.minY - near, to: sight.maxY + near, keeping: box, staying: shown.rows, within: room * (1 - share))
            }
            // Until the text has been put where it belongs, it reaches as far as the scroll view still has it. Made shorter than that, it would first
            // be pushed to its end, and stay there: as when its column gets wider and it was further down than it is long now.
            next.under += asked == nil ? 0 : max(0, visible.maxY - table.total)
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

    /// Has the text drawn again when what to draw has changed (`look`).
    private func update() {
        if look() {
            redraw()
        }
    }

    // MARK: What the text says of itself

    /// The column is this wide.
    ///
    /// The first time, the heights are guessed for it and their telling starts, as soon as the text area's height is known too (`begin`).
    /// After that the paragraphs that are drawn follow a new width by themselves, and the others are told again once the width has stayed
    /// for a moment (`refit`). A new text that only just had its heights guessed doesn't wait for that (`fresh`).
    /// - Returns: Where to put the text (`refit`), or what to do for a line that was waiting: with every height told here no `told`
    ///   follows, and at the width the heights are for a line needn't wait for `refit`.
    func fit(_ width: CGFloat) -> Ask? {
        guard width > 0, abs(width - self.width) > 0.5 else {
            return nil
        }
        self.width = width
        Self.remember(width: width, height: visible.height)
        heights.passes(width)
        if column == 0 {
            begin()
        } else if let began, abs(width - column) > 0.5, ContinuousClock.now < began + Self.fresh {
            return refit()
        }
        update()
        return next()
    }

    /// Has the heights guessed and their telling started for the first time, once the column's width and the text area's height are
    /// both known: from the text's first layout, or from the last text's before that (`last`). How far down paragraphs are drawn goes
    /// by the height. Nothing is drawn until then.
    ///
    /// A new text is at its start, with nothing over what is in sight, so no height has to be known before its paragraphs are drawn:
    /// each says how tall it is as it is drawn (`measured`), and nothing in sight moves for it. Told first, as for a text that is
    /// somewhere else (`tell`), a paragraph's text was measured twice before its first frame: for a very long one that cost the frame.
    private func begin() {
        guard column == 0, width > 0, visible.height > 0 else {
            return
        }
        heights.fit(width)
        began = ContinuousClock.now
        heights.tell(from: sight.minY, to: sight.minY)
    }

    /// The column's width has stayed for a moment: the paragraphs that aren't drawn get their heights for it, and the ones over what is in sight are
    /// drawn again. Most of those heights are guesses until they have been told away from the main thread (`told`). Back at the width the heights are
    /// for, only what was measured at another one is dropped (`TextHeights.strayed`). A new text that started at the last text's width comes here in
    /// its first layout when its column is another width: at its start, it has no height told at once.
    /// - Returns: Where to put the text for what is at the top of what is in sight to stay there, or what to do for a line that was waiting when it
    ///   is there already: with every height told here, no `told` follows. Put somewhere, the text sees to that line once it is there (`show`).
    func refit() -> Ask? {
        guard column > 0, heights.strayed || abs(width - column) > 0.5 else {
            return nil
        }
        let top = table.anchor(at: sight.minY)
        heights.refit(width, drawn: drawn)
        if sight.minY <= 0 {
            // At its start nothing is over what is in sight, and what is drawn says how tall it is: none is told here (`begin`).
            heights.tell(from: sight.minY, to: sight.minY)
        } else {
            tell(near: top.flatMap { table.place(of: $0) })
        }
        let stop = top.flatMap { table.place(of: $0) }.flatMap { hold(at: $0) }
        update()
        return stop.map(Ask.put) ?? next()
    }

    /// A paragraph that is drawn is this tall.
    /// - Returns: Where to put the text at once, when the paragraph ends over what is in sight and is another height than it was taken to
    ///   be: what is in sight then stays where it is. Not while the text is on its way somewhere, which would stop it.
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
        }
        update()
        return hold != 0 ? asked.map(Ask.put) : nil
    }

    /// The text area is this tall. The scroll view says so too, with what is in sight, but when it first does is its own matter, and a new
    /// text with no size to start from (`last`) draws nothing until it knows how much of it is in sight (`begin`).
    func size(_ tall: CGFloat) -> Ask? {
        // Before the guard: `show` may have set the same height already, and it remembers nothing.
        Self.remember(width: width, height: tall)
        guard abs(tall - visible.height) > 0.5 else {
            return nil
        }
        visible.size.height = tall
        begin()
        update()
        return next()
    }

    /// The scroll view says what is in sight and how long the text is.
    /// - Returns: Whether the text got to where it was sent, and what to do next for a line
    ///   that was waiting: the one being played that was missed, or one the search found.
    func show(_ sight: TextSight) -> (arrived: Bool, ask: Ask?) {
        let now = ContinuousClock.now
        let arrived = course.reached(sight.rect.minY, at: now)
        visible = sight.rect
        length = sight.length
        begin()
        let place = sight.rect.minY
        if let asked, resumed != nil || abs(place - asked) <= 0.5 || abs(place - askedFrom) > 0.5 || now >= askedUntil {
            // It has just come back, is there, was moved by the scroll view since, or had its time. Where it was before, it has yet to be put there.
            self.asked = nil
        }
        var ask: Ask?
        if let resumed {
            // The scroll view starts at the text's start, and the text is put where it belongs before the first frame. Told to start there, it
            // did, but SwiftUI then never looked at what is under the pointer: a paragraph there had no buttons until the pointer moved.
            self.resumed = nil
            started = now
            // Its area may be taller than it was when the text went: the text then can't start as far down.
            let stop = table.stop(resumed, visible: visible.height)
            if abs(place - stop) > 0.5 {
                expect(stop)
                ask = .put(stop)
            }
        }
        if ask == nil, sight.rect.height > 0, width > 0 {
            kept.keep(sight.rect, width: width, anchor: anchor(at: place))
        }
        update()
        return (arrived, ask ?? next())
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
        update()
        return true
    }

    /// The text has rested where it is (`TextRest`): paragraphs are drawn wider around what is in sight, `share` of the way to a text area's
    /// height. They stay as the text is scrolled from there (`look`), so the first ones that a scroll would bring in are there before it starts,
    /// as a lazy stack has them. Not while heights are guesses: drawn over what is in sight from a guess, one is answered by putting the text.
    func widen(_ share: CGFloat) {
        if ready, look(wide: share) {
            redraw()
        }
    }

    // MARK: Where the text goes

    /// Where the text is, or is on its way to. On its way somewhere, the text is taken to be there
    /// already: where it is at that moment says nothing about where a line will be.
    private var resting: CGFloat {
        course.going(at: .now) ?? sight.minY
    }

    /// Sends the text to a place with `Motion.scroll`: at once with Reduce Motion, or just come back (`landing`).
    private func glide(to place: CGFloat) -> Ask {
        if resumed != nil {
            // The scroll view has yet to say where it is: the text belongs at this place now (`expect`).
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
        update()
        return .put(place)
    }

    /// Where the text goes for the line being played: it scrolls only when the line leaves the middle of what is in sight, and then brings
    /// it up to where the middle starts, so reading isn't interrupted by every sentence. Nil for a line that is left alone, as each is
    /// while the heights are guesses or for another width, before the text knows how much of it is in sight, and while it is being put
    /// somewhere (`putting`): it is kept (`missed`), and brought into view once it can be.
    func aim(at line: Int) -> Ask? {
        // The search turns following off: the user has played, sought or clicked since.
        wanted = nil
        guard ready, visible.height > 0, !putting else {
            missed = line
            return nil
        }
        missed = nil
        guard let start = heights.place(of: line),
              let stop = table.aim(at: start, from: resting, visible: visible.height, middle: Self.middle) else {
            return nil
        }
        return glide(to: stop)
    }

    /// Goes to a line the search found: with the line in the middle of what is in sight. Before the
    /// text knows its size and its heights, or while it is being put somewhere, the line is kept.
    func find(_ line: Int) -> Ask? {
        wanted = line
        missed = nil
        return waiting()
    }

    /// Sends the text to the line that is waiting to be shown, once that can be told and the text is not being put somewhere (`putting`), until the
    /// scroll view has it there. A text that was just made may be sent before its scroll view has it at its full length, and then goes nowhere: it
    /// is sent again when the scroll view says how long it is. On its way somewhere, the text is judged by where it is going. Before the scroll view
    /// says that it moves at all, it still seems to be at the line it is just leaving.
    private func waiting() -> Ask? {
        guard let line = wanted, ready, visible.height > 0, !putting else {
            return nil
        }
        guard let start = heights.place(of: line) else {
            wanted = nil
            return nil
        }
        let stop = table.stop(start - visible.height / 2, visible: visible.height)
        if let going = course.going(at: .now) {
            if abs(going - stop) <= 0.5 {
                // On its way there, unless it never set off.
                guard let sentFrom, abs(visible.minY - sentFrom.rect.minY) <= 0.5, abs(length - sentFrom.length) > 0.5 else {
                    return nil
                }
            }
            // On its way elsewhere, it is sent here instead.
        } else if abs(stop - sight.minY) <= 0.5 {
            // There. But a text that has only just come back has yet to hear how tall its area is now, and asks for the line again then (`show`).
            wanted = resumed == nil ? nil : line
            return nil
        }
        sentFrom = TextSight(rect: visible, length: length)
        return glide(to: stop)
    }

    /// Stops the text where it is, when it is on its way somewhere: a sentence that was clicked is in view, and would be carried out of it.
    /// A line the search found before that is no longer gone to.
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
