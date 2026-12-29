import DesignSystem
import os
import SwiftUI
import TactCore
import TactEngineKit

/// What is known of the height of every paragraph of one transcript's text, for a column of one width.
///
/// The page keeps it (`TextPlace`) for as long as it shows the transcript, so the heights are told
/// once, and not again each time the text comes back after the summary was shown in its place.
///
/// Telling all the heights of a very long transcript takes a third of a second, which opening it must
/// not wait for. So opening tells none of them on the main thread: a new text is at its start, and each
/// paragraph it draws says its own height. Later, the few paragraphs around the text's place are told at
/// once when the transcript has changed, when the text comes back, and when the column has another width
/// and the text is not at its start. So are a few changed ones (`few`). All the others are told away from
/// the main thread, with a guess standing in for each until it is in: `TextLayout` then puts the text
/// where what is at the top of what is in sight stays there (`TextLayout.told`).
///
/// A height goes by the text and the column's width alone. So when the transcript changes, every text
/// that was told already keeps its height, whichever paragraph it is in by then.
@MainActor
final class TextHeights {
    /// What is known of a paragraph's height.
    private struct Known {
        /// The text the height was told from, and the lines it is of.
        var text: String
        var lines: [Int]
        /// Told from the text, for a column as wide as `column`. A guess until `exact`, and 0 while
        /// not even a guess was made.
        var told: CGFloat
        var exact: Bool
        /// As it was drawn, which is what counts once it has been.
        var measured: CGFloat?

        var height: CGFloat { measured ?? told }
    }

    /// How many changed paragraphs are told at once. More of them, as when a word is replaced
    /// everywhere, are told away from the main thread.
    private static let few = 12
    /// How long the texts of those few may be together, in bytes of UTF-8. Two speakers named as one
    /// person can make a single paragraph of a whole conversation. This is about 8,000 Korean
    /// characters, which take about 16 ms to tell: longer, and a frame would be missed for it.
    private static let fewBytes = 24_000
    /// How many characters from the start of the transcript are told to guess from, when nothing was told
    /// yet (`sampled`): enough to wrap over several lines, and told in a millisecond or two (measured: 0.5 ms
    /// for an ordinary recording, 1.4 to 1.7 ms where the transcript starts with long Korean paragraphs).
    private static let sample = 400

    private(set) var paragraphs: [TranscriptParagraph] = []
    private(set) var segments: [Segment] = []
    private(set) var language = ""
    /// The heights put together: where each paragraph starts, and how long the text is.
    private(set) var table = RowHeights()
    /// The column's width that the heights are for. 0 until that width and the text area's height are
    /// both known (`fit`).
    private(set) var column: CGFloat = 0
    /// The column has been another width than the heights are for since they were last told for one. A
    /// paragraph that was drawn at that width was measured at it.
    private(set) var strayed = false
    /// How much of the text's top the row of people covers (`TextPlace.head`): the first paragraph starts under it.
    private(set) var head: CGFloat = 0
    /// The layout of the text while it is shown. It is told when heights come in, to keep the text in
    /// its place.
    weak var layout: TextLayout?

    private var known: [TranscriptParagraph.ID: Known] = [:]
    /// Where each paragraph is among them.
    private var order: [TranscriptParagraph.ID: Int] = [:]
    /// The paragraphs that are taller than their text for now: the one with the text box, and the one
    /// with an offer line under it (`leaving`).
    private var taller: Set<TranscriptParagraph.ID> = []
    /// The telling that is under way, away from the main thread.
    private var telling: Task<Void, Never>?
    /// Counted up for every telling, so that one that was given up is known by its number.
    private var round = 0
    /// How long the texts are that were told for this column, and how tall their lines came out. The
    /// guesses are made from these two.
    private var toldBytes = 0
    private var toldTall: CGFloat = 0
    /// The heights told for this column of texts that are not among the paragraphs now, as when only one
    /// speaker's are shown. They are there again when the others are.
    private var away: [String: CGFloat] = [:]
    private let logger = Logger(subsystem: "Kryptic.Tact", category: "Text")

    /// Some heights are still guesses. Once the heights are for a width (`column`) and `tell(from:to:)`
    /// was called, a telling is under way for as long as there are any.
    var guessing: Bool { telling != nil }

    deinit {
        // A telling for a page that is gone has no one to tell.
        telling?.cancel()
    }

    /// Whether this is the transcript the heights are of.
    func holds(_ paragraphs: [TranscriptParagraph], in segments: [Segment], language: String) -> Bool {
        paragraphs == self.paragraphs && segments == self.segments && language == self.language
    }

    /// Where a paragraph is among them. Nil for one the transcript doesn't have.
    func row(of id: TranscriptParagraph.ID) -> Int? {
        order[id]
    }

    // MARK: What the heights are of

    /// Takes a transcript in. A text that was told already keeps its height, also in a paragraph that
    /// has other lines now. A paragraph that is drawn and still has the lines it had keeps the height it
    /// was measured at, and says so itself when that changes. A few changed ones are told here, unless
    /// their texts are long. Of the others, one with the lines it had keeps its old height as a guess,
    /// and one with other lines is guessed from its text. Once the transcript has more or fewer lines
    /// than it had, a changed paragraph counts as one with other lines, whatever their numbers are.
    ///
    /// The layout calls `tell(from:to:)` right after, which sees to the heights that are still guesses.
    func read(_ paragraphs: [TranscriptParagraph], in segments: [Segment], language: String, drawn: Set<TranscriptParagraph.ID>) {
        var known: [TranscriptParagraph.ID: Known] = [:]
        known.reserveCapacity(paragraphs.count)
        var order: [TranscriptParagraph.ID: Int] = [:]
        order.reserveCapacity(paragraphs.count)
        var changed: [TranscriptParagraph.ID] = []
        var bytes = 0
        // The heights that are told, by the texts they are of: made when the first paragraph is met
        // that is not known by its lines.
        var byText: [String: CGFloat]?
        // With as many lines as before, none was taken out or put back, and each has the number it had.
        // Otherwise a paragraph can have the very numbers that another one had.
        let numbered = segments.count == self.segments.count
        for (row, paragraph) in paragraphs.enumerated() {
            let text = Transcript.text(of: paragraph, in: segments, language: language)
            let old = self.known[paragraph.id]
            order[paragraph.id] = row
            if let old, old.text == text, old.lines == paragraph.lines {
                known[paragraph.id] = old
                continue
            }
            // Drawn with the lines it had, it keeps the height it was measured at, and says so itself
            // when that changes.
            let same = numbered && old?.lines == paragraph.lines
            let measured = same && drawn.contains(paragraph.id) ? old?.measured : nil
            // A height goes by the text alone. A correction that takes a line out gives every later
            // paragraph other lines, and with them another id, but leaves it the text it had.
            let heights = byText ?? toldByText()
            byText = heights
            if let told = heights[text] {
                known[paragraph.id] = Known(text: text, lines: paragraph.lines, told: told, exact: true, measured: measured)
                continue
            }
            // With the lines it had, its old height is a good guess. With other lines it is another
            // paragraph, as when two speakers are named as one person: its height is guessed from its
            // text.
            known[paragraph.id] = Known(text: text, lines: paragraph.lines, told: same ? old?.told ?? 0 : 0, exact: false,
                                        measured: measured)
            changed.append(paragraph.id)
            bytes += text.utf8.count
        }
        for (id, old) in self.known where old.exact && known[id]?.text != old.text {
            away[old.text] = old.told
        }
        self.paragraphs = paragraphs
        self.segments = segments
        self.language = language
        self.known = known
        self.order = order
        if column > 0, changed.count <= Self.few, bytes <= Self.fewBytes {
            for id in changed {
                tellNow(id)
            }
        }
        if column > 0 {
            // The layout looks for its place in the text before anything more is told. With no height
            // at all for the new paragraphs, that place would be far off. With nothing told yet for
            // this width, as when the transcript changes right after it was opened, the guess goes by
            // a sample (`sampled`).
            _ = guess()
        }
        stack()
    }

    /// The heights that were told for this column, by the texts they are of.
    private func toldByText() -> [String: CGFloat] {
        var heights = away
        heights.reserveCapacity(away.count + known.count)
        for entry in known.values where entry.exact {
            heights[entry.text] = entry.told
        }
        return heights
    }

    /// The column's width and the text area's height are both known for the first time. The heights are
    /// for this width from now on.
    func fit(_ width: CGFloat) {
        strayed = false
        column = width
        away = [:]
        toldBytes = 0
        toldTall = 0
        for paragraph in paragraphs {
            known[paragraph.id]?.told = 0
            known[paragraph.id]?.exact = false
            known[paragraph.id]?.measured = nil
        }
        stack()
    }

    /// The column is this wide for now. The heights stay as they are until it has stayed so (`refit`).
    func passes(_ width: CGFloat) {
        if column > 0, abs(width - column) > 0.5 {
            strayed = true
        }
    }

    /// The column has another width, and has stayed at it. The heights told for the old one become
    /// guesses for the new one: a text makes more lines as its column narrows. The paragraphs in
    /// `drawn` are at the new width already, and keep the height they were measured at.
    ///
    /// The column may also be back at the width the heights are for. What was told for it still stands
    /// then. Only the paragraphs that aren't drawn lose the height they were measured at: it may be from
    /// a width in between.
    func refit(_ width: CGFloat, drawn: Set<TranscriptParagraph.ID>) {
        strayed = false
        guard abs(width - column) > 0.5 else {
            for paragraph in paragraphs where !drawn.contains(paragraph.id) {
                known[paragraph.id]?.measured = nil
            }
            stack()
            return
        }
        let scale = max(1, column - ParagraphView.aside) / max(1, width - ParagraphView.aside)
        column = width
        away = [:]
        toldBytes = 0
        toldTall = 0
        for paragraph in paragraphs {
            guard var entry = known[paragraph.id] else {
                continue
            }
            if entry.told > 0 {
                let lines = (entry.told - ParagraphView.nameLine) * scale
                entry.told = max(ParagraphView.avatar, ParagraphView.nameLine + lines)
            }
            entry.exact = false
            if !drawn.contains(paragraph.id) {
                entry.measured = nil
            }
            known[paragraph.id] = entry
        }
        stack()
    }

    /// The row of people covers this much of the text's top.
    func cover(_ head: CGFloat) {
        self.head = head
        stack()
    }

    /// A paragraph that is drawn is this tall. Says whether that changes where the ones under it are.
    func measured(_ height: CGFloat, of id: TranscriptParagraph.ID) -> Bool {
        guard let row = order[id], let entry = known[id] else {
            return false
        }
        if entry.exact, entry.measured == nil {
            compare(told: entry.told, drawn: height, of: id)
        }
        known[id]?.measured = height
        return abs(table.set(height, of: row)) > 0.01
    }

    /// Logs a paragraph that was told one height and drawn at another. Told right, a text is drawn as tall
    /// as it was told: anything else is the telling gone wrong. Not one that its text box or offer line
    /// makes taller than its text (`taller`), and none while the column is another width than the heights
    /// are for (`strayed`): what is drawn is measured at that other width.
    private func compare(told: CGFloat, drawn: CGFloat, of id: TranscriptParagraph.ID) {
        guard !strayed, !taller.contains(id), abs(told - drawn) > 0.5, let row = order[id] else {
            return
        }
        let said = Double(told)
        let tall = Double(drawn)
        let wide = Double(column)
        logger.debug("Paragraph \(row): told \(said) pt, drawn \(tall) pt, \(wide) pt wide")
    }

    /// Takes in which paragraphs are taller than their text for now: the one with the text box, and the
    /// one with an offer line under it. It outlives the layout, so a box that was open when the summary
    /// took the text's place is known of when the text comes back.
    /// - Returns: The ones that were so and are so no more.
    func leaving(_ taller: [TranscriptParagraph.ID?]) -> Set<TranscriptParagraph.ID> {
        let now = Set(taller.compactMap { $0 })
        defer { self.taller = now }
        return self.taller.subtracting(now)
    }

    /// Paragraphs that are not drawn are as tall as their text again, whatever they were measured at. That may have been with a text
    /// box or an offer line, or with the text they had before, and nothing would say that it no longer holds: only a paragraph that is
    /// drawn says how tall it is.
    func forget(_ ids: Set<TranscriptParagraph.ID>) {
        var changed = false
        for id in ids where known[id]?.measured != nil {
            known[id]?.measured = nil
            changed = true
        }
        if changed {
            stack()
        }
    }

    // MARK: Telling the heights

    /// Tells the height of the paragraph that an anchor's line leads to (`place(of:)`). How far down its paragraph the line is
    /// goes by the paragraph's height: from a guess, the place could come out in another paragraph.
    func tell(at anchor: LineAnchor?) {
        if let anchor, let line = line(of: anchor), let row = Transcript.paragraph(atOrAfter: line, in: paragraphs) {
            tell(row: row)
        }
    }

    /// Tells one paragraph's height here and now, if it is still a guess and the paragraph wasn't
    /// measured either. How far down the paragraph one of its lines is can then be told right. The other
    /// guesses are left as they are: `tell(from:to:)` follows, and sees to them.
    private func tell(row: Int) {
        guard column > 0, paragraphs.indices.contains(row) else {
            return
        }
        let id = paragraphs[row].id
        guard let entry = known[id], !entry.exact, entry.measured == nil else {
            return
        }
        tellNow(id)
        stack()
    }

    /// Tells the heights that are needed now: those of the paragraphs between two places in the text.
    /// Every other paragraph without a height gets a guess, and the real ones are told away from the
    /// main thread. What is in sight moves when a paragraph over it turns out another height than it was
    /// guessed: the layout works out its place after this.
    func tell(from top: CGFloat, to bottom: CGFloat) {
        guard column > 0 else {
            return
        }
        var changed = tellGuesses(from: top, to: bottom)
        if guess() {
            changed = true
        }
        if changed {
            stack()
        }
        start()
    }

    /// Tells the height of every paragraph between two places in the text that is still a guess and
    /// wasn't measured either. Says whether there were any.
    private func tellGuesses(from top: CGFloat, to bottom: CGFloat) -> Bool {
        guard let first = table.row(at: top) else {
            return false
        }
        var changed = false
        // Where each paragraph starts is counted on with the heights as they are told: with the
        // guesses, too few would be told where those were too tall.
        var starts = table.top(of: first)
        for paragraph in paragraphs[first...] {
            guard starts < bottom else {
                break
            }
            if let entry = known[paragraph.id], !entry.exact, entry.measured == nil {
                tellNow(paragraph.id)
                changed = true
            }
            starts += (known[paragraph.id]?.height ?? 0) + TextLayout.gap
        }
        return changed
    }

    /// Tells one paragraph's height here and now.
    private func tellNow(_ id: TranscriptParagraph.ID) {
        guard let text = known[id]?.text else {
            return
        }
        know(ParagraphView.height(of: text, width: column), of: id, by: text)
    }

    /// A paragraph's height was told from its text: it is no guess any more, and helps to guess others.
    private func know(_ told: CGFloat, of id: TranscriptParagraph.ID, by text: String) {
        known[id]?.told = told
        known[id]?.exact = true
        toldBytes += text.utf8.count
        toldTall += told - ParagraphView.nameLine
    }

    /// Guesses the height of every paragraph that has none, by how long its text is and how tall the
    /// texts came out that were told. Says whether there were any.
    private func guess() -> Bool {
        let unknown = paragraphs.filter { paragraph in
            known[paragraph.id].map { !$0.exact && $0.told == 0 } ?? false
        }
        guard !unknown.isEmpty else {
            return false
        }
        let rate = toldBytes > 0 ? toldTall / CGFloat(toldBytes) : sampled()
        // No paragraph is shorter than one line of text, which is also the guess with nothing to go by.
        let least = ParagraphView.height(of: "x", width: column)
        for paragraph in unknown {
            let bytes = known[paragraph.id]?.text.utf8.count ?? 0
            known[paragraph.id]?.told = max(least, ParagraphView.nameLine + rate * CGFloat(bytes))
        }
        return true
    }

    /// How tall a text's lines come out for each byte of it, with nothing told yet to go by: taken from
    /// the start of the transcript, whose paragraphs are the first to be drawn, and told here in a
    /// millisecond or two (`sample`). They are told as one run of text, which wraps over several lines however short each
    /// is: a short text alone ends in a line that is not full, which makes the rate too high. Telling the
    /// first paragraphs whole held up the frame they are first drawn in.
    private func sampled() -> CGFloat {
        var sample = ""
        var left = Self.sample
        for paragraph in paragraphs {
            // One of the characters that are left is the space between two texts.
            let room = sample.isEmpty ? left : left - 1
            guard room > 0 else {
                break
            }
            let piece = (known[paragraph.id]?.text ?? "").prefix(room)
            guard !piece.isEmpty else {
                continue
            }
            if !sample.isEmpty {
                sample.append(" ")
            }
            sample.append(contentsOf: piece)
            left = room - piece.count
        }
        let bytes = sample.utf8.count
        guard bytes > 0 else {
            return 0
        }
        return (ParagraphView.height(of: sample, width: column) - ParagraphView.nameLine) / CGFloat(bytes)
    }

    /// Has every height that is still a guess told away from the main thread. A telling that is under
    /// way is given up: it may be for another width, or for texts that have changed.
    private func start() {
        telling?.cancel()
        telling = nil
        let guessed = paragraphs.filter { known[$0.id]?.exact == false }
        guard !guessed.isEmpty else {
            return
        }
        let ids = guessed.map(\.id)
        let texts = guessed.map { known[$0.id]?.text ?? "" }
        let width = column
        round += 1
        let round = self.round
        telling = Task { [weak self] in
            let began = ContinuousClock.now
            let told = await TextHeights.heights(of: texts, width: width)
            guard !Task.isCancelled, let self, self.round == round else {
                return
            }
            let took: Double = began.duration(to: ContinuousClock.now) / Duration.milliseconds(1)
            self.logger.debug("Told \(told.count) heights for \(Double(width)) pt in \(took) ms")
            self.telling = nil
            if let layout = self.layout {
                layout.told { self.take(told, of: ids, texts) }
            } else {
                self.take(told, of: ids, texts)
            }
        }
    }

    /// Takes in the heights that were told away from the main thread. A paragraph that has another text
    /// by now is told again.
    private func take(_ told: [CGFloat], of ids: [TranscriptParagraph.ID], _ texts: [String]) {
        for (index, id) in ids.enumerated() {
            guard let entry = known[id], !entry.exact, entry.text == texts[index] else {
                continue
            }
            if let measured = entry.measured {
                // Drawn from a guess, before its height was told.
                compare(told: told[index], drawn: measured, of: id)
            }
            know(told[index], of: id, by: entry.text)
        }
        stack()
        if known.values.contains(where: { !$0.exact }) {
            start()
        }
    }

    /// Tells the heights of these texts, on up to four cores at once: more gained next to nothing when
    /// it was measured. All the measuring is in the group's own tasks, which never run on the main thread.
    private nonisolated static func heights(of texts: [String], width: CGFloat) async -> [CGFloat] {
        let parts = max(1, min(4, texts.count / 24))
        let size = (texts.count + parts - 1) / parts
        return await withTaskGroup(of: (Int, [CGFloat]).self) { group in
            for part in 0..<parts {
                let from = min(part * size, texts.count)
                let chunk = Array(texts[from..<min(from + size, texts.count)])
                group.addTask {
                    let tall = chunk.map { text -> CGFloat in
                        // Given up, what comes out is thrown away: there is no use in going on.
                        Task.isCancelled ? 0 : ParagraphView.height(of: text, width: width)
                    }
                    return (part, tall)
                }
            }
            var told = [[CGFloat]](repeating: [], count: parts)
            for await (part, tall) in group {
                told[part] = tall
            }
            return told.flatMap { $0 }
        }
    }

    /// Puts the paragraphs' heights together: where each starts, and how long the text is.
    private func stack() {
        let tall = paragraphs.map { known[$0.id]?.height ?? 0 }
        table = RowHeights(tall, lead: TextLayout.gap + head, gap: TextLayout.gap, trail: TextLayout.margin - TextLayout.gap)
    }

    // MARK: Where a line is

    /// How far down the text a line starts: where its paragraph does, and its share of the paragraph's
    /// height. Nil before the heights are for a width (`column`), and for a line that is in no paragraph.
    func place(of line: Int) -> CGFloat? {
        guard column > 0, let row = Transcript.paragraph(of: line, in: paragraphs) else {
            return nil
        }
        let share = Transcript.share(before: line, in: paragraphs[row], of: segments)
        return table.top(of: row) + table[row] * CGFloat(share)
    }

    /// The first paragraph seen under the row of people with the text scrolled to a place, and how far
    /// under the paragraph's start that place is: above 0 only for one that starts over what is in sight.
    func seen(at place: CGFloat) -> RowAnchor? {
        guard var row = table.row(at: place + head) else {
            return nil
        }
        // Of a paragraph that ends there only the room under it is seen.
        if row + 1 < table.count, table.end(of: row) <= place + head + 0.5 {
            row += 1
        }
        return RowAnchor(row: row, under: place - table.top(of: row))
    }

    /// A place in the text as it is now, told by the first paragraph seen there (`seen`). Nil before the
    /// heights are for a width (`column`).
    /// - Parameter line: Its paragraph is taken instead, wherever it is. Nothing for a line that is in none.
    func anchor(at place: CGFloat, holding line: Int? = nil) -> LineAnchor? {
        let held = line.flatMap { Transcript.paragraph(of: $0, in: paragraphs) }
            .map { RowAnchor(row: $0, under: place - table.top(of: $0)) }
        guard column > 0, let top = held ?? seen(at: place) else {
            return nil
        }
        let line = paragraphs[top.row].id
        guard segments.indices.contains(line) else {
            return nil
        }
        return LineAnchor(start: segments[line].start, nth: Transcript.nth(of: line, in: segments), under: top.under)
    }

    /// The number an anchor's line has in the transcript as it is now: it is known again by when it
    /// starts, and by which of the lines that start then it is. When no line starts then any more, as
    /// after a correction took it out, it is the next line that is left, which is what the paragraph
    /// starts with now.
    func line(of anchor: LineAnchor) -> Int? {
        Transcript.line(startingAt: anchor.start, nth: anchor.nth, in: segments)
    }

    /// Where an anchor's place is in the transcript as it is now. When its paragraph isn't shown, as when
    /// only another speaker's are, it is where the next one that is shown starts right under the row of people.
    func place(of anchor: LineAnchor) -> CGFloat? {
        guard column > 0, let now = line(of: anchor) else {
            return nil
        }
        if let start = place(of: now) {
            return start + anchor.under
        }
        return Transcript.paragraph(atOrAfter: now, in: paragraphs).map { table.top(of: $0) - head - TextLayout.gap }
    }

    /// The number that a line of the transcript as it was has in the transcript as it is now.
    /// Nil for a line it didn't have, and for none.
    /// - Parameter old: The lines of the transcript as it was.
    func line(_ line: Int?, of old: [Segment]) -> Int? {
        guard let line else {
            return nil
        }
        return Transcript.line(line, of: old, in: segments)
    }
}
