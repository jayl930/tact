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
                sentence: Palette.sentence,
                word: Palette.word,
                found: Palette.found,
                current: Palette.foundCurrent,
                // Asked for only where the played line is: the word moves several times a second.
                playing: text.played == nil ? nil : cursor.word,
                upcoming: asOne ? nil : upcoming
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
/// which `HighlightRenderer` knows the ones that are still to come. The sentence being played is made word by
/// word, each word marked with its place.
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

    /// Whether anything may be drawn behind words in it, other than for the sentence being played.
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
        for (index, word) in Transcript.words(of: sentence.segment, language: language).enumerated() {
            if index > 0 {
                text = Text("\(text)\(mark(piece(gap, of: sentence), word: nil, in: sentence))")
            }
            let part = mark(piece(word.text, of: sentence), word: index, in: sentence)
                .customAttribute(WordMark(on: sentence.marks.contains(index)))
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

    /// In the sentence being played, every piece is marked, and each word with its place: the text stays the
    /// same from word to word.
    private func mark(_ text: Text, word: Int?, in sentence: Sentence) -> Text {
        guard sentence.place == played else {
            return text
        }
        return text.customAttribute(PlayHighlight(word: word))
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

/// Marks every sentence with its place in the paragraph, whether anything plays or not. Marked only while it
/// plays, the text would change at Play and be laid out again.
struct SentenceMark: TextAttribute {
    let place: Int
}

/// Marks the sentence being played, and in it each word by its place.
struct PlayHighlight: TextAttribute {
    let word: Int?
}

/// Marks a word Replace all would change.
struct WordMark: TextAttribute {
    let on: Bool
}

/// Draws the highlight behind the sentence being played, with the same room above and below its text
/// on every line it wraps to. A background color in the text itself also covers the line spacing under
/// it, which left more room below than above. The letters of what is still to come are drawn dimmed.
///
/// Every text in sight gets a new one for each line that is played. They can be compared, so that a text
/// isn't drawn again for one that draws the same.
struct HighlightRenderer: TextRenderer, Equatable {
    let sentence: Color
    let word: Color
    /// Behind words a search found, and around the one being looked at.
    var found: Color = .clear
    var current: Color = .clear
    /// The place in its sentence of the word being said.
    var playing: Int?
    /// The place of the first sentence that is still to come. Nil when none is.
    var upcoming: Int?

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            var marked: CGRect?
            var words: [CGRect] = []
            for run in line {
                if let hit = run[FoundHighlight.self] {
                    let bounds = RoundedRectangle(cornerRadius: 3).path(in: run.typographicBounds.rect.insetBy(dx: -1, dy: -2))
                    context.fill(bounds, with: .color(found))
                    if hit.current {
                        context.stroke(bounds, with: .color(current), lineWidth: 1.5)
                    }
                }
                if run[WordMark.self]?.on == true {
                    words.append(run.typographicBounds.rect)
                }
                guard let mark = run[PlayHighlight.self] else {
                    continue
                }
                let bounds = run.typographicBounds.rect
                marked = marked.map { $0.union(bounds) } ?? bounds
                if let word = mark.word, word == playing {
                    words.append(bounds)
                }
            }
            if let marked {
                context.fill(RoundedRectangle(cornerRadius: 5).path(in: marked.insetBy(dx: -2, dy: -3)), with: .color(sentence))
            }
            for bounds in words {
                context.fill(RoundedRectangle(cornerRadius: 4).path(in: bounds.insetBy(dx: -1, dy: -1)), with: .color(word))
            }
            drawLetters(of: line, in: &context)
        }
    }

    /// Draws a line's letters over what was drawn behind them. Only they are dimmed: a word that a search
    /// found keeps its background as it is, also in a sentence that is still to come.
    private func drawLetters(of line: Text.Layout.Line, in context: inout GraphicsContext) {
        let places = upcoming == nil ? [] : line.compactMap { $0[SentenceMark.self]?.place }
        guard let upcoming, let first = places.min(), let last = places.max(), last >= upcoming else {
            context.draw(line)
            return
        }
        // A copy draws to the same place. What is changed in it doesn't reach the one it was made from.
        var dim = context
        dim.opacity *= Palette.upcoming
        guard first < upcoming else {
            dim.draw(line)
            return
        }
        // On this line the sentence being played ends, and one that is still to come begins.
        for run in line {
            if let place = run[SentenceMark.self]?.place, place >= upcoming {
                dim.draw(run)
            } else {
                context.draw(run)
            }
        }
    }
}
