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
    /// What the paragraph says. The line being played is filled in here.
    let sentences: Sentences
    let cursor: TranscriptCursor
    let player: TrackPlayer

    var body: some View {
        let line = cursor.line
        var text = sentences
        // The texts of the other paragraphs aren't told which line it is, so they stay as they are.
        text.played = line.flatMap { sentences.lines.contains($0) ? $0 : nil }
        let upcoming = Upcoming(of: sentences.lines, played: line, playing: player.isPlaying)
        // A paragraph that is still to come from its first word to its last is dimmed as one picture, which
        // doesn't even draw its text again. At Play that is nearly every paragraph in sight. Not with words
        // marked in it, because what is behind them keeps its full strength.
        let asOne = upcoming == .everything && sentences.marks.isEmpty && sentences.found == nil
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
                upcoming: asOne ? .nothing : upcoming
            ))
            .opacity(asOne ? Palette.upcoming : 1)
    }
}

/// What a paragraph says, as one text. Every sentence is a link to its time and is marked with its line's
/// number, by which `HighlightRenderer` knows the ones that are still to come. The sentence being played is
/// made word by word, each word marked with its place.
///
/// Making this text and laying it out is what costs the most in a paragraph. So it compares what it is made
/// from, and stays as it is when only something else changes: the pointer comes or goes, playback starts or
/// stops, or it gets to another line in another paragraph.
struct Sentences: View, Equatable {
    /// The paragraph's lines.
    let lines: [Int]
    /// The whole transcript's. Only those of the paragraph's lines are shown and compared.
    let segments: [Segment]
    let language: String
    /// Whether a click on a sentence plays it.
    let links: Bool
    /// Words to mark, by line and place in the line: where Replace all would write a corrected word.
    let marks: [Int: Set<Int>]
    /// What the list is searched for, wherever this paragraph says it.
    let found: FoundMark?
    /// The line being played, when it is one of these. Only that sentence is made word by word, since that
    /// makes a text heavier.
    var played: Int?

    /// A link says when its line starts and which of the lines that start then it is, so that is compared too.
    nonisolated static func == (old: Sentences, new: Sentences) -> Bool {
        guard old.lines == new.lines, old.language == new.language, old.links == new.links, old.marks == new.marks,
              old.found == new.found, old.played == new.played else {
            return false
        }
        return old.lines.allSatisfy { line in
            old.segments[line] == new.segments[line]
                && Transcript.nth(of: line, in: old.segments) == Transcript.nth(of: line, in: new.segments)
        }
    }

    var body: some View {
        let gap = Transcript.separator(language: language)
        var text = Text(verbatim: "")
        for line in lines {
            var sentence: Text
            let marked = marks[line] ?? []
            if line == played || !marked.isEmpty {
                sentence = Text(verbatim: "")
                for (index, word) in Transcript.words(of: segments[line], language: language).enumerated() {
                    if index > 0 {
                        sentence = Text("\(sentence)\(mark(piece(gap, line: line), word: nil, in: line))")
                    }
                    let part = mark(piece(word.text, line: line), word: index, in: line)
                        .customAttribute(WordMark(on: marked.contains(index)))
                    sentence = Text("\(sentence)\(part)")
                }
            } else {
                sentence = searched(segments[line].text.trimmingCharacters(in: .whitespacesAndNewlines), line: line)
            }
            if line != lines.first {
                text = Text("\(text)\(Text(verbatim: gap))")
            }
            text = Text("\(text)\(sentence)")
        }
        return text
    }

    /// A sentence with the words the list is searched for marked, each time it says them.
    private func searched(_ string: String, line: Int) -> Text {
        guard let found else {
            return piece(string, line: line)
        }
        let ranges = TextMatch.ranges(of: found.text, in: string)
        guard !ranges.isEmpty else {
            return piece(string, line: line)
        }
        var text = Text(verbatim: "")
        var start = string.startIndex
        for (nth, range) in ranges.enumerated() {
            let hit = piece(String(string[range]), line: line)
                .customAttribute(FoundHighlight(current: found.current == FoundPlaces.Place(line: line, nth: nth)))
            text = Text("\(text)\(piece(String(string[start..<range.lowerBound]), line: line))\(hit)")
            start = range.upperBound
        }
        return Text("\(text)\(piece(String(string[start...]), line: line))")
    }

    /// In the sentence being played, every piece is marked, and each word with its place: the text stays the
    /// same from word to word.
    private func mark(_ text: Text, word: Int?, in line: Int) -> Text {
        guard line == played else {
            return text
        }
        return text.customAttribute(PlayHighlight(word: word))
    }

    /// Part of a sentence, linked to the sentence's time. The link does not carry the line's number,
    /// because a correction that takes a line out gives every later line another one. The mark does: with
    /// other numbers the text is made again.
    private func piece(_ string: String, line: Int) -> Text {
        var part = AttributedString(string)
        // A link that has no color of its own is drawn in the accent color.
        part[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = Palette.text
        if links {
            part.link = Transcript.link(to: line, in: segments)
        }
        return Text(part).customAttribute(SentenceMark(line: line))
    }
}

/// Which of a paragraph's sentences are still to come while the recording plays.
///
/// It says no more than what matters to that paragraph. So for most paragraphs it stays the same as playback
/// goes from line to line, and only the ones it changes for are drawn again.
enum Upcoming: Equatable {
    /// Nothing plays, or playback has got to the paragraph's last line or past it.
    case nothing
    /// Playback has yet to get to the paragraph.
    case everything
    /// The sentences after this line. It is the one being played, and in the paragraph.
    case after(Int)

    /// - Parameters:
    ///   - lines: The paragraph's lines.
    ///   - played: The line being played, in whichever paragraph it is. Nil before the first one.
    init(of lines: [Int], played: Int?, playing: Bool) {
        let played = played ?? -1
        if !playing || lines.allSatisfy({ $0 <= played }) {
            self = .nothing
        } else if lines.allSatisfy({ $0 > played }) {
            self = .everything
        } else {
            self = .after(played)
        }
    }
}

/// Marks every sentence with its line's number, whether anything plays or not. Marked only while it plays,
/// the text would change at Play and be laid out again.
struct SentenceMark: TextAttribute {
    let line: Int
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
    var upcoming = Upcoming.nothing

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
        // A copy draws to the same place. What is changed in it doesn't reach the one it was made from.
        var dim = context
        dim.opacity *= Palette.upcoming
        switch upcoming {
        case .nothing:
            context.draw(line)
        case .everything:
            dim.draw(line)
        case .after(let played):
            let sentences = line.compactMap { $0[SentenceMark.self]?.line }
            if let first = sentences.min(), first > played {
                dim.draw(line)
            } else if let last = sentences.max(), last > played {
                // The played sentence, or one before it, ends on this line, and one that is to come begins.
                for run in line {
                    if let mark = run[SentenceMark.self], mark.line > played {
                        dim.draw(run)
                    } else {
                        context.draw(run)
                    }
                }
            } else {
                context.draw(line)
            }
        }
    }
}
