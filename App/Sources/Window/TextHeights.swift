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
/// not wait for. So only the few heights that are needed now are told at once. The others are told
/// away from the main thread, and a guess stands in for each until it is in: `TextLayout` then puts
/// the text where what is at the top of what is in sight stays there (`TextLayout.told`).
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

    /// How far down from a place the heights are told at once: more than any window shows.
    private static let near: CGFloat = 2_000
    /// How many changed paragraphs are told at once. More of them, as when a word is replaced everywhere
    /// or two speakers are named as one person, are told away from the main thread.
    private static let few = 12

    private(set) var paragraphs: [TranscriptParagraph] = []
    private(set) var segments: [Segment] = []
    private(set) var language = ""
    /// The heights put together: where each paragraph starts, and how long the text is.
    private(set) var table = RowHeights()
    /// The column's width that the heights are for. 0 until the text has been laid out once.
    private(set) var column: CGFloat = 0
    /// The layout of the text while it is shown. It is told when heights come in, to keep the text in
    /// its place.
    weak var layout: TextLayout?

    private var known: [TranscriptParagraph.ID: Known] = [:]
    /// Where each paragraph is among them.
    private var order: [TranscriptParagraph.ID: Int] = [:]
    /// The telling that is under way, away from the main thread.
    private var telling: Task<Void, Never>?
    /// Counted up for every telling, so that one that was given up is known by its number.
    private var round = 0
    /// How long the texts are that were told for this column, and how tall their lines came out. The
    /// guesses are made from these two.
    private var toldBytes = 0
    private var toldTall: CGFloat = 0
    private let logger = Logger(subsystem: "Kryptic.Tact", category: "Text")

    /// Some heights are still guesses. Once the column's width is known and `tell(near:)` was called, a
    /// telling is under way for as long as there are any.
    var guessing: Bool { telling != nil }

    /// Whether this is the transcript the heights are of.
    func holds(_ paragraphs: [TranscriptParagraph], in segments: [Segment], language: String) -> Bool {
        paragraphs == self.paragraphs && segments == self.segments && language == self.language
    }

    /// Where a paragraph is among them. Nil for one the transcript doesn't have.
    func row(of id: TranscriptParagraph.ID) -> Int? {
        order[id]
    }

    // MARK: What the heights are of

    /// Takes a transcript in. A paragraph whose text is as it was keeps its height. One that is drawn
    /// and still has the lines it had keeps the height it was measured at, and says so itself when that
    /// changes. A few changed ones are told here. Of many, the old heights stand in for the new ones.
    ///
    /// The layout calls `tell(near:)` right after, which sees to the heights that are still guesses.
    func read(_ paragraphs: [TranscriptParagraph], in segments: [Segment], language: String, drawn: Set<TranscriptParagraph.ID>) {
        var known: [TranscriptParagraph.ID: Known] = [:]
        known.reserveCapacity(paragraphs.count)
        var order: [TranscriptParagraph.ID: Int] = [:]
        order.reserveCapacity(paragraphs.count)
        var changed: [TranscriptParagraph.ID] = []
        for (row, paragraph) in paragraphs.enumerated() {
            let text = Transcript.text(of: paragraph, in: segments, language: language)
            let old = self.known[paragraph.id]
            order[paragraph.id] = row
            if let old, old.text == text, old.lines == paragraph.lines {
                known[paragraph.id] = old
                continue
            }
            let stays = old?.lines == paragraph.lines && drawn.contains(paragraph.id)
            known[paragraph.id] = Known(text: text, lines: paragraph.lines, told: old?.told ?? 0, exact: false,
                                        measured: stays ? old?.measured : nil)
            changed.append(paragraph.id)
        }
        self.paragraphs = paragraphs
        self.segments = segments
        self.language = language
        self.known = known
        self.order = order
        if column > 0, changed.count <= Self.few {
            for id in changed {
                tellNow(id)
            }
        }
        if column > 0, toldBytes > 0 {
            // The layout looks for its place in the text before anything more is told. With no height
            // at all for the new paragraphs, that place would be far off. With nothing told yet for
            // this width there is nothing to guess from: the `tell(near:)` that follows tells the
            // heights near the text's place, and guesses the rest from those. A guess of one line made
            // here would stay, since `guess` only fills in heights that have none.
            _ = guess()
        }
        stack()
    }

    /// The column's width is known for the first time.
    func fit(_ width: CGFloat) {
        column = width
        toldBytes = 0
        toldTall = 0
        for paragraph in paragraphs {
            known[paragraph.id]?.told = 0
            known[paragraph.id]?.exact = false
            known[paragraph.id]?.measured = nil
        }
        stack()
    }

    /// The column has another width, and has stayed at it. The heights told for the old one become
    /// guesses for the new one: a text makes more lines as its column narrows. The paragraphs in
    /// `drawn` are at the new width already, and keep the height they were measured at.
    func refit(_ width: CGFloat, drawn: Set<TranscriptParagraph.ID>) {
        let scale = max(1, column - ParagraphView.aside) / max(1, width - ParagraphView.aside)
        column = width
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

    /// A paragraph that is drawn is this tall. Says whether that changes where the ones under it are.
    func measured(_ height: CGFloat, of id: TranscriptParagraph.ID) -> Bool {
        guard let row = order[id], let entry = known[id] else {
            return false
        }
        if entry.exact, entry.measured == nil, abs(entry.told - height) > 0.5 {
            // Told right, the text never changes its length. An offer line or a text box makes a
            // paragraph taller than its text; anything else here is the telling gone wrong.
            let told = Double(entry.told)
            let wide = Double(column)
            logger.debug("Paragraph \(row): told \(told) pt, drawn \(Double(height)) pt, \(wide) pt wide")
        }
        known[id]?.measured = height
        return abs(table.set(height, of: row)) > 0.01
    }

    // MARK: Telling the heights

    /// Tells the heights that are needed now: those of the paragraphs from a place in the text down to
    /// further than a window shows. What is at the place doesn't move for that. Every other paragraph
    /// without a height gets a guess, and the real ones are told away from the main thread.
    func tell(near place: CGFloat) {
        guard column > 0 else {
            return
        }
        var changed = false
        if let first = table.row(at: place) {
            // Counted from the place, not from where its paragraph starts: that one may be longer than
            // a window by itself, and the ones after it are needed too.
            var covered = table.top(of: first) - place
            for paragraph in paragraphs[first...] {
                guard covered < Self.near else {
                    break
                }
                if let entry = known[paragraph.id], !entry.exact, entry.measured == nil {
                    tellNow(paragraph.id)
                    changed = true
                }
                covered += (known[paragraph.id]?.height ?? 0) + TextLayout.gap
            }
        }
        if guess() {
            changed = true
        }
        if changed {
            stack()
        }
        start()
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
        let rate = toldBytes > 0 ? toldTall / CGFloat(toldBytes) : 0
        // With nothing to go by, each is as tall as a paragraph of one line.
        let least = rate > 0 ? ParagraphView.avatar : ParagraphView.height(of: "", width: column)
        for paragraph in unknown {
            let bytes = known[paragraph.id]?.text.utf8.count ?? 0
            known[paragraph.id]?.told = max(least, ParagraphView.nameLine + rate * CGFloat(bytes))
        }
        return true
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
        table = RowHeights(tall, lead: TextLayout.gap, gap: TextLayout.gap, trail: TextLayout.margin - TextLayout.gap)
    }
}
