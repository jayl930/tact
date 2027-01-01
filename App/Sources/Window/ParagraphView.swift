import AppKit
import DesignSystem
import SwiftUI
import TactAudio
import TactCore
import TactEngineKit

/// One paragraph: who says it, from when, and the text. Click the avatar or the name to say who it is, a
/// sentence to hear it, the pencil to correct the text.
struct ParagraphView: View {
    let recording: Recording
    let result: MeetingResult
    let paragraph: TranscriptParagraph
    let person: Person?
    let name: String
    let number: Int
    let cursor: TranscriptCursor
    /// Handed on to the text (`SpokenText`), like the cursor. What they say is not asked for here: every
    /// paragraph would be made again when playback starts, stops or gets to another line.
    let player: TrackPlayer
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
    /// Shows the paragraphs around this one again, while only one speaker's are shown.
    var reveal: (() -> Void)?
    @State private var hovering = false
    /// The pointer is over the avatar, or over the name.
    @State private var overAvatar = false
    @State private var overName = false
    /// The menu that says who it is. The paragraph's own, so the page isn't drawn again for it.
    @State private var choosing = false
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
            avatar
            VStack(alignment: .leading, spacing: 4) {
                // The play and edit buttons sit at the end of this line, clear of the text below.
                HStack(spacing: 8) {
                    nameButton
                        .layoutPriority(1)
                    Text(PlayerBar.clock(paragraph.start))
                        .textRole(.small)
                        .monospacedDigit()
                        .foregroundStyle(Palette.secondary)
                        .layoutPriority(1)
                    Spacer(minLength: 8)
                    actions.opacity(hovering || draft != nil ? 1 : 0)
                }
                .frame(height: 24)
                .padding(.top, -4)
                .padding(.bottom, -2)
                if let draft {
                    editor(draft)
                } else {
                    SpokenText(sentences: sentences, lines: paragraph.lines, cursor: cursor, player: player)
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
        .onChange(of: canEdit) {
            // The transcript is about to be replaced.
            choosing = false
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: Who it is

    /// Whether the avatar and the name show that they can be clicked: both do, whichever the pointer is over.
    private var lit: Bool { canEdit && (overAvatar || overName || choosing) }
    private var hint: String { tr("Choose who this is", "사람 선택") }

    private var avatar: some View {
        Button { choosing.toggle() } label: {
            SpeakerAvatar(person: person, number: number, size: Self.avatar)
                .overlay {
                    // 1.5 wide, 2 away from the avatar.
                    Circle().inset(by: -3.5).strokeBorder(Palette.outline, lineWidth: 1.5)
                        .opacity(lit ? 1 : 0)
                        .animation(Motion.hovering(lit), value: lit)
                }
                .contentShape(Circle())
        }
        .buttonStyle(BareButton())
        .onHover { overAvatar = $0 }
        .disabled(!canEdit)
        .help(canEdit ? hint : "")
        .accessibilityLabel(name)
        .accessibilityHint(hint)
        .tactMenu(isPresented: $choosing, width: LineMenu.width, room: LineMenu.room) { height in
            if let group = result.group(of: paragraph.speaker) {
                LineMenu(recording: recording, result: result, group: group, lines: paragraph.lines, height: height)
            }
        }
    }

    private var nameButton: some View {
        Button { choosing.toggle() } label: {
            Text(name)
                .textRole(.secondary, emphasized: true)
                .foregroundStyle(person == nil ? Palette.secondary : Palette.text)
                .lineLimit(1)
                // Named as the speaker menu closes: the new name replaces the old one
                // instead of the two fading through each other.
                .contentTransition(.identity)
                .background {
                    // It reaches past the text, so nothing moves for it.
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Palette.rowHover)
                        .opacity(lit ? 1 : 0)
                        .animation(Motion.hovering(lit), value: lit)
                        .padding(.horizontal, -6)
                        .padding(.vertical, -2)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(BareButton())
        .onHover { overName = $0 }
        .disabled(!canEdit)
        .help(canEdit ? hint : "")
        // The avatar says the name and opens the same menu.
        .accessibilityHidden(true)
    }

    private var actions: some View {
        HStack(spacing: 2) {
            if draft != nil {
                ActionButton(tr("Save", "저장"), systemImage: "checkmark", kind: .quiet, iconOnly: true, size: Metrics.smallControl, action: save)
            } else {
                if let reveal {
                    revealButton(reveal)
                }
                if canPlay {
                    PlayButton { play(paragraph.id) }
                }
                if canEdit {
                    ActionButton(tr("Edit", "수정"), systemImage: "pencil", kind: .quiet, iconOnly: true, size: Metrics.smallControl, action: edit)
                }
            }
        }
    }

    /// In words where they fit beside the whole name and time, or else an icon like the ones after it.
    private func revealButton(_ reveal: @escaping () -> Void) -> some View {
        let title = tr("Show in conversation", "앞뒤 대화 보기")
        return ViewThatFits(in: .horizontal) {
            Button(action: reveal) {
                Text(title)
                    .textRole(.small)
                    .foregroundStyle(Palette.text)
                    .padding(.horizontal, Space.small)
                    .frame(height: 22)
                    .background(Palette.tile, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.pressable)
            .fixedSize()
            .padding(.trailing, Space.tight)
            ActionButton(title, systemImage: "text.bubble", kind: .quiet, iconOnly: true, size: Metrics.smallControl, action: reveal)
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

    /// What the text says, and what is marked in it.
    private var sentences: Sentences {
        let all = paragraph.lines.enumerated().map { place, line in
            Sentence(
                place: place,
                segment: result.segments[line],
                link: canPlay ? Transcript.link(to: line, in: result.segments) : nil,
                marks: marks[line] ?? [],
                current: found?.current.line == line ? found?.current.nth : nil
            )
        }
        return Sentences(all: all, language: recording.language, found: found?.text)
    }
}

/// ▶ beside a paragraph. It rests while recording, like the player's. A view of its own, so that only it is drawn
/// again when a recording starts or ends, and not the text beside it.
private struct PlayButton: View {
    @Environment(RecorderController.self) private var recorder
    let action: () -> Void

    var body: some View {
        ActionButton(recorder.isRecording ? PlayerBar.whyItRests : tr("Play", "재생"), systemImage: "play.fill", kind: .quiet, iconOnly: true,
                     size: Metrics.smallControl, action: action)
            .disabled(recorder.isRecording)
    }
}

/// Leaves its label as it is, also while it can't be clicked: a name isn't greyed out for that, as a plain
/// button's is.
private struct BareButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}
