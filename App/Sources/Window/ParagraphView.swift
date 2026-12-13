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
    let cursor: TranscriptCursor?
    let playing: Bool
    let canPlay: Bool
    let canEdit: Bool
    /// The text being corrected, while it is.
    let draft: Binding<String>?
    let play: (Int) -> Void
    let edit: () -> Void
    let save: () -> Void
    let cancel: () -> Void
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            SpeakerAvatar(person: person, number: number, size: 26)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(person == nil ? Palette.secondary : Palette.text)
                        .lineLimit(1)
                        // Named as the speaker menu closes: the new name replaces the old one
                        // instead of the two fading through each other.
                        .contentTransition(.identity)
                    Text(PlayerBar.clock(paragraph.start))
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(Palette.secondary)
                }
                if let draft {
                    editor(draft)
                } else {
                    Text(attributed)
                        .font(.system(size: 14))
                        .lineSpacing(7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .environment(\.openURL, OpenURLAction { url in
                            if let line = Int(url.lastPathComponent) {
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
        .overlay(alignment: .topTrailing) {
            actions
                .opacity(hovering || draft != nil ? 1 : 0)
                .offset(x: 8, y: -4)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
    }

    private var actions: some View {
        HStack(spacing: 2) {
            if draft != nil {
                SmallIconButton(systemImage: "checkmark", label: tr("Save", "저장"), action: save)
            } else {
                if canPlay {
                    SmallIconButton(systemImage: "play.fill", size: 9, label: tr("Play", "재생")) { play(paragraph.id) }
                }
                if canEdit {
                    SmallIconButton(systemImage: "pencil", label: tr("Edit", "수정"), action: edit)
                }
            }
        }
        .padding(1)
        .background(Palette.background, in: Capsule())
    }

    /// The box grows with the text: the same text, laid out invisibly, gives it its height.
    private func editor(_ text: Binding<String>) -> some View {
        Text(text.wrappedValue + " ")
            .font(.system(size: 14))
            .lineSpacing(7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .hidden()
            .overlay {
                TextEditor(text: text)
                    .font(.system(size: 14))
                    .lineSpacing(7)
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

    /// Every sentence is a link to its time. While playing, what is still to come is dimmed.
    private var attributed: AttributedString {
        let gap = Transcript.separator(language: recording.language)
        var text = AttributedString()
        for line in paragraph.lines {
            var sentence = AttributedString()
            if let cursor, cursor.line == line {
                for (index, word) in Transcript.words(of: result.segments[line], language: recording.language).enumerated() {
                    if index > 0 {
                        sentence += AttributedString(gap)
                    }
                    var part = AttributedString(word.text)
                    if index == cursor.word {
                        part[background] = Palette.word
                    }
                    sentence += part
                }
                for run in sentence.runs where run[background] == nil {
                    sentence[run.range][background] = Palette.sentence
                }
            } else {
                sentence = AttributedString(result.segments[line].text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            let upcoming = playing && line > (cursor?.line ?? -1)
            sentence[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = upcoming ? Palette.upcoming : Palette.text
            if canPlay {
                sentence.link = URL(string: "tact://line/\(line)")
            }
            if line != paragraph.lines.first {
                text += AttributedString(gap)
            }
            text += sentence
        }
        return text
    }

    private var background: AttributeScopes.SwiftUIAttributes.BackgroundColorAttribute.Type {
        AttributeScopes.SwiftUIAttributes.BackgroundColorAttribute.self
    }
}
