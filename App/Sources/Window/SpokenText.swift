import DesignSystem
import SwiftUI
import TactAudio
import TactCore
import TactEngineKit

/// A paragraph's text as the recording is followed: the sentence being played and its word are marked, and
/// while it plays, what is still to come is dimmed.
///
/// In a paragraph, only this view asks where playback is and whether it plays. At Play and Pause that changes
/// how the text is drawn (`HighlightRenderer`), and the text itself (`Sentences`) stays as it is. When what
/// is still to come had a color of its own in the text, every text in sight was laid out again at each press,
/// which was most of the 50 ms or so that the main thread was held for (measured).
struct SpokenText: View {
    /// What the paragraph says. The sentence being played is filled in here.
    let sentences: Sentences
    /// Every sentence's line in the transcript.
    let lines: [Int]
    let cursor: TranscriptCursor
    let player: TrackPlayer

    var body: some View {
        let line = cursor.line
        var text = sentences
        // The texts of the other paragraphs aren't told which line it is, so they stay as they are.
        text.played = line.flatMap { lines.firstIndex(of: $0) }
        // From this sentence on, the paragraph is still to come. Nil when nothing in it is.
        let upcoming = player.isPlaying ? lines.firstIndex { $0 > line ?? -1 } : nil
        // A paragraph that is still to come from its first word to its last is dimmed as one picture, which
        // doesn't even draw its text again. At Play that is nearly every paragraph in sight. Not with words
        // marked in it, because what is behind them keeps its full strength.
        let asOne = upcoming == 0 && !sentences.marksWords
        return text
            .equatable()
            // The renderer reaches the text through the environment, so it can stay outside the view that
            // compares. That is why the text isn't laid out again for a new one: it finds the text as it was,
            // and only draws it.
            .textRenderer(HighlightRenderer(
                played: text.played,
                // Asked for only where the played line is: the word moves several times a second.
                word: text.played == nil ? nil : cursor.word,
                upcoming: asOne ? nil : upcoming,
                marksWords: sentences.marksWords
            ))
            .opacity(asOne ? Palette.upcoming : 1)
            // The renderer takes over in one frame, so this may not ease. It would when the pointer comes or
            // goes in the same moment, which eases all that changes in the paragraph then.
            .animation(nil, value: asOne)
    }
}

/// A sentence as a paragraph's text shows it.
struct Sentence: Equatable {
    /// Its place in the paragraph, counted from 0.
    let place: Int
    let segment: Segment
    /// What a click on it opens, to play it. Nil while there is nothing to play.
    let link: URL?
    /// The places in it of words to mark: where Replace all would write a corrected word.
    let marks: Set<Int>
    /// Which of the words that a search found in it is the one being looked at. Nil when none of them is.
    let current: Int?
}

/// What a paragraph says, as one text. Every sentence is a link to its time and is marked with its place, by
/// which `HighlightRenderer` knows the one being played and those that are still to come. The one being played
/// is made word by word, each word marked with its place.
///
/// Making this text and laying it out is what costs the most in a paragraph. So it compares what it is made
/// from, and stays as it is when only something else changes: the pointer comes or goes, playback starts or
/// stops, or it gets to another line in another paragraph. A line's number in the transcript is not in here.
/// A correction that takes a line out gives every later line another number, and all the texts after it would
/// be made again, right between press and release when it is the click on a sentence that saves it.
struct Sentences: View, Equatable {
    let all: [Sentence]
    let language: String
    /// What the list is searched for, wherever this paragraph says it.
    let found: String?
    /// The place of the sentence being played, when it is one of these. Only that one is made word by word,
    /// since that makes a text heavier.
    var played: Int?

    /// Whether anything may be drawn behind words in it besides the sentence being played and its word.
    var marksWords: Bool {
        found != nil || all.contains { !$0.marks.isEmpty }
    }

    var body: some View {
        var text = Text(verbatim: "")
        for sentence in all {
            if sentence.place > 0 {
                text = Text("\(text)\(Text(verbatim: gap))")
            }
            let said = sentence.place == played || !sentence.marks.isEmpty ? byWord(sentence) : searched(sentence)
            text = Text("\(text)\(said)")
        }
        return text
    }

    /// What goes between two sentences or words.
    private var gap: String { Transcript.separator(language: language) }

    /// A sentence made word by word.
    private func byWord(_ sentence: Sentence) -> Text {
        var text = Text(verbatim: "")
        for (place, word) in Transcript.words(of: sentence.segment, language: language).enumerated() {
            if place > 0 {
                text = Text("\(text)\(piece(gap, of: sentence))")
            }
            let part = piece(word.text, of: sentence)
                .customAttribute(WordMark(place: place, isMarked: sentence.marks.contains(place)))
            text = Text("\(text)\(part)")
        }
        return text
    }

    /// A sentence with the words the list is searched for marked, each time it says them.
    private func searched(_ sentence: Sentence) -> Text {
        let string = sentence.segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let ranges = found.map { TextMatch.ranges(of: $0, in: string) } ?? []
        guard !ranges.isEmpty else {
            return piece(string, of: sentence)
        }
        var text = Text(verbatim: "")
        var start = string.startIndex
        for (nth, range) in ranges.enumerated() {
            let hit = piece(String(string[range]), of: sentence)
                .customAttribute(FoundHighlight(current: nth == sentence.current))
            text = Text("\(text)\(piece(String(string[start..<range.lowerBound]), of: sentence))\(hit)")
            start = range.upperBound
        }
        return Text("\(text)\(piece(String(string[start...]), of: sentence))")
    }

    /// Part of a sentence, linked to the sentence's time.
    private func piece(_ string: String, of sentence: Sentence) -> Text {
        var part = AttributedString(string)
        // A link that has no color of its own is drawn in the accent color.
        part[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = Palette.text
        part.link = sentence.link
        return Text(part).customAttribute(SentenceMark(place: sentence.place))
    }
}

/// Marks all of a sentence with its place in the paragraph, whether anything plays or not. Marked only while
/// it plays, the text would change at Play and be laid out again.
struct SentenceMark: TextAttribute {
    let place: Int
}

/// Marks a word with its place in the sentence, in one that is made word by word. So the text stays the same
/// from word to word.
struct WordMark: TextAttribute {
    let place: Int
    /// Replace all would change it.
    let isMarked: Bool
}

/// Draws the highlight behind the sentence being played, with the same room above and below its text
/// on every line it wraps to. A background color in the text itself also covers the line spacing under
/// it, which left more room below than above. The letters of what is still to come are drawn dimmed.
///
/// Every text in sight gets a new one for each line that is played. They can be compared, so that a text
/// isn't drawn again for one that draws the same.
struct HighlightRenderer: TextRenderer, Equatable {
    /// The place of the sentence being played, and in it that of the word being said.
    var played: Int?
    var word: Int?
    /// The place of the first sentence that is still to come. Nil when none is.
    var upcoming: Int?
    /// Whether to look for words that a search found, and for those that Replace all would change.
    var marksWords = false

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        // Nearly every text, nearly always.
        guard played != nil || upcoming != nil || marksWords else {
            for line in layout {
                context.draw(line)
            }
            return
        }
        // Draws to the same place. What is changed in a copy doesn't reach the one it was made from.
        var dim = context
        dim.opacity *= Palette.upcoming
        for line in layout {
            // Which sentence every run belongs to. Asked for once: a long paragraph has hundreds of runs, and
            // it is drawn again for every word that is said. Nil for what goes between two sentences.
            let places = line.map { $0[SentenceMark.self]?.place }
            drawMarks(on: line, of: places, in: context)
            // Only the letters are dimmed. A word that a search found keeps what is behind it as it is, also in
            // a sentence that is still to come.
            let sentences = places.compactMap(\.self)
            guard let upcoming, let first = sentences.min(), let last = sentences.max(), last >= upcoming else {
                context.draw(line)
                continue
            }
            guard first < upcoming else {
                dim.draw(line)
                continue
            }
            // The sentence being played ends on this line, and one that is still to come begins.
            for (run, place) in zip(line, places) {
                if let place, place >= upcoming {
                    dim.draw(run)
                } else {
                    context.draw(run)
                }
            }
        }
    }

    /// Draws what is behind a line's letters: the words that a search found, then the sentence being played,
    /// then the word being said and those that Replace all would change.
    private func drawMarks(on line: Text.Layout.Line, of places: [Int?], in context: GraphicsContext) {
        var sentence: CGRect?
        var words: [CGRect] = []
        for (run, place) in zip(line, places) {
            let isPlayed = place != nil && place == played
            guard isPlayed || marksWords else {
                continue
            }
            let bounds = run.typographicBounds.rect
            if isPlayed {
                sentence = sentence?.union(bounds) ?? bounds
            }
            if let mark = run[WordMark.self] {
                if mark.isMarked {
                    words.append(bounds)
                }
                // A marked word that is being said gets it twice, so it stands out among the others.
                if isPlayed, mark.place == word {
                    words.append(bounds)
                }
            }
            if let hit = run[FoundHighlight.self] {
                let box = RoundedRectangle(cornerRadius: 3).path(in: bounds.insetBy(dx: -1, dy: -2))
                context.fill(box, with: .color(Palette.found))
                if hit.current {
                    context.stroke(box, with: .color(Palette.foundCurrent), lineWidth: 1.5)
                }
            }
        }
        if let sentence {
            let box = RoundedRectangle(cornerRadius: 5).path(in: sentence.insetBy(dx: -2, dy: -3))
            context.fill(box, with: .color(Palette.sentence))
        }
        for bounds in words {
            let box = RoundedRectangle(cornerRadius: 4).path(in: bounds.insetBy(dx: -1, dy: -1))
            context.fill(box, with: .color(Palette.word))
        }
    }
}
