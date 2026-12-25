import AppKit
import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

/// One paragraph: who says it, from when, and the text. Click a sentence to hear it, the pencil to
/// correct the text. Who a speaker is changes in the row above the transcript, not here.
struct ParagraphView: View {
    let recording: Recording
    let result: MeetingResult
    let paragraph: TranscriptParagraph
    let person: Person?
    let name: String
    let number: Int
    let cursor: TranscriptCursor
    let playing: Bool
    let canPlay: Bool
    let canEdit: Bool
    /// The text being corrected, while it is.
    let draft: Binding<String>?
    /// Words to mark, by line and place in the line: where Replace all would write a corrected word.
    var marks: [Int: Set<Int>] = [:]
    /// What the list is searched for, wherever this paragraph says it.
    var found: FoundMark?
    let play: (Int) -> Void
    let edit: () -> Void
    let save: () -> Void
    let cancel: () -> Void
    @State private var hovering = false
    @FocusState private var focused: Bool
    /// The avatar's size, and the room beside it. Like the rest that a paragraph's height is told from,
    /// they are read away from the main thread too.
    nonisolated static let avatar: CGFloat = 26
    private nonisolated static let beside: CGFloat = 14
    /// How much narrower than the column the text's lines are.
    nonisolated static var aside: CGFloat { avatar + beside }
    /// Room between the text's lines.
    private nonisolated static let lineSpacing: CGFloat = 7
    /// What the name's line adds to the height of the text's lines: it is 24 high and drawn 6 into the
    /// room around it, with 4 under it.
    nonisolated static let nameLine: CGFloat = 22

    var body: some View {
        HStack(alignment: .top, spacing: Self.beside) {
            SpeakerAvatar(person: person, number: number, size: Self.avatar)
            VStack(alignment: .leading, spacing: 4) {
                // The play and edit buttons sit at the end of this line, clear of the text below.
                HStack(spacing: 8) {
                    Text(name)
                        .textRole(.secondary, emphasized: true)
                        .foregroundStyle(person == nil ? Palette.secondary : Palette.text)
                        .lineLimit(1)
                        // Named as the speaker menu closes: the new name replaces the old one
                        // instead of the two fading through each other.
                        .contentTransition(.identity)
                    Text(PlayerBar.clock(paragraph.start))
                        .textRole(.small)
                        .monospacedDigit()
                        .foregroundStyle(Palette.secondary)
                    Spacer(minLength: 8)
                    actions.opacity(hovering || draft != nil ? 1 : 0)
                }
                .frame(height: 24)
                .padding(.top, -4)
                .padding(.bottom, -2)
                if let draft {
                    editor(draft)
                } else {
                    SpokenText(text: transcript, cursor: cursor, isPlayed: cursor.line.map { paragraph.lines.contains($0) } ?? false)
                        .textRole(.transcript)
                        .lineSpacing(Self.lineSpacing)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        // The link says when its sentence starts. It is looked up in the transcript this
                        // paragraph was drawn from, so a click that began before a correction was saved
                        // plays the sentence that was clicked.
                        .environment(\.openURL, OpenURLAction { url in
                            if let line = Transcript.line(of: url, in: result.segments) {
                                play(line)
                            }
                            return .handled
                        })
                        .contextMenu {
                            if canEdit {
                                Button(tr("Edit", "수정"), action: edit)
                            }
                            Button(tr("Copy", "복사")) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(plain, forType: .string)
                            }
                        }
                }
            }
        }
        .contentShape(Rectangle())
        .tracksHover($hovering)
        .accessibilityElement(children: .contain)
    }

    private var actions: some View {
        HStack(spacing: 2) {
            if draft != nil {
                ActionButton(tr("Save", "저장"), systemImage: "checkmark", kind: .quiet, iconOnly: true, size: Metrics.smallControl, action: save)
            } else {
                if canPlay {
                    ActionButton(tr("Play", "재생"), systemImage: "play.fill", kind: .quiet, iconOnly: true, size: Metrics.smallControl) {
                        play(paragraph.id)
                    }
                }
                if canEdit {
                    ActionButton(tr("Edit", "수정"), systemImage: "pencil", kind: .quiet, iconOnly: true, size: Metrics.smallControl, action: edit)
                }
            }
        }
    }

    /// The box grows with the text: the same text, laid out invisibly, gives it its height.
    private func editor(_ text: Binding<String>) -> some View {
        Text(text.wrappedValue + " ")
            .textRole(.transcript)
            .lineSpacing(Self.lineSpacing)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .hidden()
            .overlay {
                TextEditor(text: text)
                    .textRole(.transcript)
                    .lineSpacing(Self.lineSpacing)
                    .scrollContentBackground(.hidden)
                    .scrollDisabled(true)
                    // TextEditor insets its text by 5 pt; take that back so nothing shifts.
                    .padding(.horizontal, -5)
                    .typing($focused)
                    // A text view turns Esc into word completion before it reaches onExitCommand.
                    .onKeyPress(.escape) {
                        cancel()
                        return .handled
                    }
                    .accessibilityLabel(tr("Text", "내용"))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Palette.faint, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.outline))
            .padding(.leading, -13)
            .padding(.top, 2)
            .onChange(of: focused) { _, now in
                if !now {
                    save()
                }
            }
    }

    private var plain: String {
        Transcript.text(of: paragraph, in: result.segments, language: recording.language)
    }

    /// How tall a paragraph with this text is in a column this wide, told without laying it out: its
    /// text in the same font and width, measured by AppKit, under the name's line. The transcript's
    /// length and every paragraph's place in it are told by this before the paragraphs are drawn
    /// (`TextHeights`), and a paragraph that turns out another height when it is drawn says so there.
    ///
    /// It is called away from the main thread too, for several texts at once: measuring a string is safe
    /// there, and gave the same heights as on the main thread when the two were compared.
    nonisolated static func height(of text: String, width: CGFloat) -> CGFloat {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        style.lineBreakStrategy = .standard
        let font = NSFont.systemFont(ofSize: TextRole.transcript.size)
        let column = CGSize(width: max(1, width - aside), height: .greatestFiniteMagnitude)
        let lines = NSAttributedString(string: text, attributes: [.font: font, .paragraphStyle: style])
            .boundingRect(with: column, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        return max(avatar, nameLine + lines.height.rounded(.up))
    }

    /// Every sentence is a link to its time. While playing, what is still to come is dimmed, and the
    /// sentence being played and its word are marked for `HighlightRenderer`.
    private var transcript: Text {
        let gap = Transcript.separator(language: recording.language)
        var text = Text(verbatim: "")
        for line in paragraph.lines {
            let upcoming = playing && line > (cursor.line ?? -1)
            let color = upcoming ? Palette.upcoming : Palette.text
            var sentence: Text
            let marked = marks[line] ?? []
            if cursor.line == line || !marked.isEmpty {
                sentence = Text(verbatim: "")
                for (index, word) in Transcript.words(of: result.segments[line], language: recording.language).enumerated() {
                    if index > 0 {
                        sentence = Text("\(sentence)\(mark(piece(gap, line: line, color: color), word: nil, in: line))")
                    }
                    let part = mark(piece(word.text, line: line, color: color), word: index, in: line)
                        .customAttribute(WordMark(on: marked.contains(index)))
                    sentence = Text("\(sentence)\(part)")
                }
            } else {
                sentence = searched(result.segments[line].text.trimmingCharacters(in: .whitespacesAndNewlines), line: line, color: color)
            }
            if line != paragraph.lines.first {
                text = Text("\(text)\(Text(verbatim: gap))")
            }
            text = Text("\(text)\(sentence)")
        }
        return text
    }

    /// A sentence with the words the list is searched for marked, each time it says them.
    private func searched(_ string: String, line: Int, color: Color) -> Text {
        guard let found else {
            return piece(string, line: line, color: color)
        }
        let ranges = TextMatch.ranges(of: found.text, in: string)
        guard !ranges.isEmpty else {
            return piece(string, line: line, color: color)
        }
        var text = Text(verbatim: "")
        var start = string.startIndex
        for (nth, range) in ranges.enumerated() {
            let hit = piece(String(string[range]), line: line, color: color)
                .customAttribute(FoundHighlight(current: found.current == FoundPlaces.Place(line: line, nth: nth)))
            text = Text("\(text)\(piece(String(string[start..<range.lowerBound]), line: line, color: color))\(hit)")
            start = range.upperBound
        }
        return Text("\(text)\(piece(String(string[start...]), line: line, color: color))")
    }

    /// In the sentence being played, every piece is marked, and each word with its place: the text stays the
    /// same from word to word.
    private func mark(_ text: Text, word: Int?, in line: Int) -> Text {
        guard cursor.line == line else {
            return text
        }
        return text.customAttribute(PlayHighlight(word: word))
    }

    /// Part of a sentence, linked to the sentence's time. The link does not carry the line's number,
    /// because a correction that takes a line out gives every later line another one.
    private func piece(_ string: String, line: Int, color: Color) -> Text {
        var part = AttributedString(string)
        part[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = color
        if canPlay {
            part.link = Transcript.link(to: line, in: result.segments)
        }
        return Text(part)
    }
}

/// A paragraph's text with the word being said marked. A view of its own, so a new word only draws it again;
/// making the text of a long paragraph and laying it out for each word was much of what playing cost.
private struct SpokenText: View {
    let text: Text
    let cursor: TranscriptCursor
    /// The sentence being played is in it.
    let isPlayed: Bool

    var body: some View {
        text.textRenderer(HighlightRenderer(sentence: Palette.sentence, word: Palette.word, found: Palette.found,
                                            current: Palette.foundCurrent, playing: isPlayed ? cursor.word : nil))
    }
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
/// it, which left more room below than above.
struct HighlightRenderer: TextRenderer {
    let sentence: Color
    let word: Color
    /// Behind words a search found, and around the one being looked at.
    var found: Color = .clear
    var current: Color = .clear
    /// The place in its sentence of the word being said.
    var playing: Int?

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
            context.draw(line)
        }
    }
}
