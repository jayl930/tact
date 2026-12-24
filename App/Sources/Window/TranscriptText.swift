import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

/// A transcript's text in its scroll view: the paragraphs near what is in sight, with room over and
/// under them as tall as all the others (`TextLayout`). As the text is scrolled, paragraphs come and go
/// at the edges of that, and the ones that stay are left as they are.
///
/// It scrolls itself to the line being played while `following` is on, and to the places the list's
/// search finds. Everything about where the text is belongs to this view and is new with it. The page
/// keeps only where the text was (`TextPlace`): the text is put there when it comes back after the
/// summary was shown in its place.
struct TranscriptText<Row: View>: View {
    private let paragraphs: [TranscriptParagraph]
    private let result: MeetingResult
    private let language: String
    private let search: String
    @Binding private var found: FoundPlaces
    private let cursor: TranscriptCursor
    private let following: TextFollowing
    private let editing: TranscriptParagraph.ID?
    private let offered: TranscriptParagraph.ID?
    private let stamp: RowStamp
    private let row: (TranscriptParagraph) -> Row
    @State private var layout: TextLayout
    @State private var position = ScrollPosition()
    /// Counted up each time the text is put somewhere (`act`). The layout is asked for a line that waits
    /// a moment after the update that puts the text there. Each count draws this view's body once more,
    /// which costs little: the paragraphs have a view of their own, which is not drawn again for it.
    @State private var puts = 0
    /// Has paragraphs drawn wider around what is in sight once the text has rested.
    @State private var rest = TextRest()

    /// - Parameters:
    ///   - search: What the list is searched for. `found` gets every place the transcript says it.
    ///   - place: Where the text was when it was last shown. It is put there again.
    ///   - editing: The paragraph being corrected. It stays drawn wherever the text is scrolled to:
    ///     made again, its text box would have lost the caret and what can be undone.
    ///   - offered: A paragraph with an offer line drawn under it, which makes it taller than its text.
    ///   - stamp: A new one each time the page around the text is drawn again. Only then are the
    ///     paragraphs that stay made again, as all of them are in a stack that holds them itself.
    init(paragraphs: [TranscriptParagraph], result: MeetingResult, language: String, search: String,
         found: Binding<FoundPlaces>, cursor: TranscriptCursor, following: TextFollowing, place: TextPlace,
         editing: TranscriptParagraph.ID?, offered: TranscriptParagraph.ID?, stamp: RowStamp,
         @ViewBuilder row: @escaping (TranscriptParagraph) -> Row) {
        self.paragraphs = paragraphs
        self.result = result
        self.language = language
        self.search = search
        _found = found
        self.cursor = cursor
        self.following = following
        self.editing = editing
        self.offered = offered
        self.stamp = stamp
        self.row = row
        // Only the first one is kept, for as long as the text is shown.
        _layout = State(initialValue: TextLayout(place: place))
    }

    var body: some View {
        // A transcript that is new or has changed is taken in before anything is drawn from it.
        layout.take(paragraphs, in: result.segments, language: language, taller: (editing, offered), stamp: stamp)
        return ScrollView {
            TextRows(layout: layout, paragraphs: paragraphs, segments: result.segments, stamp: stamp,
                     act: { act($0) }, settle: { settle() }, row: row)
                .equatable()
        }
        .findsPlaces(of: search, in: result, found: $found) { line in
            // Going to a place the search found is the user's own move, like scrolling there: playback
            // doesn't take the text back from it.
            following.on = false
            act(layout.find(line))
        }
        .scrollPosition($position)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { act(layout.size($0)) }
        .onScrollGeometryChange(for: TextSight.self) { geometry in
            TextSight(rect: geometry.visibleRect, length: geometry.contentSize.height)
        } action: { _, sight in
            moved(layout.show(sight))
            rest.stirs(in: layout)
        }
        .onScrollPhaseChange { _, phase in
            // The user moves the text: playback no longer takes it along.
            if layout.moves(phase) {
                following.on = false
            }
            rest.moves(phase, in: layout)
        }
        .task(id: layout.width) {
            try? await Task.sleep(for: TextLayout.settle)
            if !Task.isCancelled {
                act(layout.refit())
            }
        }
        // The wait starts with the update that puts the text there, not when that was asked for. So the
        // scroll view has had the update, and its time to say where the text is, and a glide to the line
        // that waited is never asked for together with the put.
        .task(id: puts) {
            guard puts > 0 else {
                return
            }
            try? await Task.sleep(for: ScrollCourse.grace)
            if !Task.isCancelled {
                act(layout.next())
            }
        }
        .background {
            LineTracker(cursor: cursor) { played($0) }
        }
        // Last, so that it is the scroll view with all of the above that fills its room.
        .filled()
    }

    /// Playback got to another line.
    private func played(_ line: Int?) {
        let clicked = line != nil && line == following.clicked
        following.clicked = nil
        if clicked {
            // The sentence is in view, so the text stays: also when it was on its way elsewhere.
            act(layout.stay())
        } else if following.on, let line {
            act(layout.aim(at: line))
        }
    }

    /// The scroll view said where the text is.
    private func moved(_ said: (arrived: Bool, ask: TextLayout.Ask?)) {
        // Paragraphs drawn on the way may have turned out other heights than they were told: the line
        // is looked for once more from where the text came to rest. What `show` worked out before that
        // is older, and dropped.
        if said.arrived, following.on, let line = cursor.line, let ask = layout.aim(at: line) {
            act(ask)
            return
        }
        act(said.ask)
    }

    /// A transcript or heights that changed were drawn for where the text belongs now. A line that
    /// was left alone while the heights were guesses is brought into view by this too.
    private func settle() {
        act(layout.settled())
        rest.stirs(in: layout)
    }

    /// Does what `TextLayout` asks for: the one place where the text is put or sent somewhere, to the
    /// line being played and to one the search found, near or far. The layout knows where every line
    /// is before its paragraph is drawn.
    private func act(_ ask: TextLayout.Ask?) {
        guard let ask else {
            return
        }
        switch ask {
        case .put(let place):
            TextLayout.still {
                position.scrollTo(y: place)
                // The scroll view says where the text is only when that changes. Put where it was already,
                // the text gets no word from it, and a line that waits for that would wait on. Counted in
                // here because the count draws this view's body again: the put and the count are then one
                // update, with nothing animated in it.
                puts += 1
            }
        case .glide(let place):
            withAnimation(Motion.scroll) {
                position.scrollTo(y: place)
            }
        }
    }
}

/// Stands for one drawing of the page around a transcript's text.
final class RowStamp: Sendable {}

/// A paragraph that is drawn, or with no paragraph the room between a kept one and the others.
private struct Piece: Identifiable {
    /// When a paragraph starts, and which of the lines that start at that moment its first one is.
    struct Mark: Hashable {
        var start: Double
        var nth: Int
    }

    let paragraph: TranscriptParagraph?
    /// The paragraph's own, so that it stays the same view when it is kept and the others move on. Not
    /// its number: a correction that takes a line out gives every later paragraph another one. Made
    /// again for that between a click's press and its release, a paragraph would lose the click. The
    /// room's is one that no paragraph has.
    let id: Mark
}

/// The paragraphs that are drawn, between room as tall as all the others. A view of its own: while the text is scrolled, paragraphs come and
/// go, and only this is drawn again for it. The scroll view, with all that is attached to it, stays as it is.
private struct TextRows<Row: View>: View, Equatable {
    let layout: TextLayout
    let paragraphs: [TranscriptParagraph]
    let segments: [Segment]
    let stamp: RowStamp
    /// Does what the layout asks for (`TranscriptText.act`).
    let act: (TextLayout.Ask?) -> Void
    /// A transcript or heights that were taken in have been drawn.
    let settle: () -> Void
    let row: (TranscriptParagraph) -> Row

    nonisolated static func == (old: TextRows, new: TextRows) -> Bool {
        old.stamp === new.stamp
    }

    var body: some View {
        let shown = layout.window
        VStack(alignment: .leading, spacing: 0) {
            // As wide as the column the paragraphs are in, which their heights are told for.
            Color.clear
                .frame(height: shown.over)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { act(layout.fit($0)) }
                .accessibilityHidden(true)
            ForEach(pieces(shown)) { piece in
                if let paragraph = piece.paragraph {
                    RowSlot(id: paragraph.id, stamp: stamp) {
                        act(layout.measured(paragraph.id, as: $0))
                    } content: {
                        row(paragraph)
                    }
                    .equatable()
                } else {
                    Color.clear
                        .frame(height: shown.between)
                        .accessibilityHidden(true)
                }
            }
            Color.clear
                .frame(height: shown.under)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, TextLayout.margin)
        .onChange(of: layout.reads) { settle() }
    }

    /// The paragraphs that are drawn, in order, with the room between a kept one and the others.
    private func pieces(_ shown: RowWindow) -> [Piece] {
        let near = paragraphs[shown.rows].map { piece($0) }
        guard let kept = shown.kept else {
            return near
        }
        let row = piece(paragraphs[kept])
        let room = Piece(paragraph: nil, id: Piece.Mark(start: -.infinity, nth: 0))
        return kept < shown.rows.lowerBound ? [row, room] + near : near + [room, row]
    }

    /// A paragraph to draw, known by its first line's start.
    private func piece(_ paragraph: TranscriptParagraph) -> Piece {
        Piece(paragraph: paragraph, id: Piece.Mark(start: paragraph.start, nth: Transcript.nth(of: paragraph.id, in: segments)))
    }
}

/// One paragraph of the text, with the room under it and what says how tall it is. The same as the one
/// it takes the place of unless the page around the text was drawn again since: other paragraphs coming
/// and going don't make it again, nor what is around it.
private struct RowSlot<Content: View>: View, Equatable {
    let id: TranscriptParagraph.ID
    let stamp: RowStamp
    /// The paragraph is this tall.
    let measured: (CGFloat) -> Void
    @ViewBuilder let content: () -> Content

    nonisolated static func == (old: RowSlot, new: RowSlot) -> Bool {
        old.id == new.id && old.stamp === new.stamp
    }

    var body: some View {
        content()
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measured($0) }
            .padding(.bottom, TextLayout.gap)
    }
}

private extension View {
    /// Fills the room it is given, without being asked how big it would like to be or where its alignment guides are: it lies over
    /// a clear view, which answers for both.
    ///
    /// The window takes its smallest size from what it shows. So whenever something in it changes, the whole page is asked for its
    /// size again: at the window's smallest width, at the widest there could be, and at none. A scroll view passes each question on
    /// to what it scrolls. A lazy stack answers without its rows, but the paragraphs here answered by laying their texts out at
    /// widths they are never shown at: measured, a long paragraph was laid out three times where once is enough.
    ///
    /// A layout of its own that returned the room it was offered kept those questions from the paragraphs too. But it was asked
    /// again each time paragraphs came or went, and with it the whole page: 17 times in one turn of the wheel, measured, where
    /// the page around a lazy stack is not asked at all. What lies over a view has no say in how big the two are, and the page is
    /// asked nothing (measured).
    func filled() -> some View {
        Color.clear.overlay(alignment: .topLeading) { self }
    }
}
