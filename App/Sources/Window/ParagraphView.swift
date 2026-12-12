import AppKit
import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

/// One paragraph: who says it, from when, and the text. Click a sentence to hear it, the name to change
/// it, the pencil to correct the text.
struct ParagraphView: View {
    let recording: Recording
    let result: MeetingResult
    let paragraph: TranscriptParagraph
    let person: Person?
    let name: String
    let cursor: TranscriptCursor?
    let playing: Bool
    let canPlay: Bool
    let speakerOpen: Bool
    /// The text being corrected, while it is.
    let draft: Binding<String>?
    let toggleSpeaker: () -> Void
    let setPerson: (UUID?) -> Void
    let play: (Int) -> Void
    let edit: () -> Void
    let save: () -> Void
    let cancel: () -> Void
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            SpeakerAvatar(person: person, size: 26)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    SpeakerName(name: name, known: person != nil, open: speakerOpen, action: toggleSpeaker)
                    Text(PlayerBar.clock(paragraph.start))
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(Palette.secondary)
                }
                if speakerOpen {
                    SpeakerRow(recording: recording, result: result, speaker: paragraph.speaker, person: person, pick: setPerson)
                        .padding(.top, 4)
                        .padding(.bottom, 8)
                        .transition(.opacity)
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
                            Button(tr("Edit", "수정"), action: edit)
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
                SmallIconButton(systemImage: "pencil", label: tr("Edit", "수정"), action: edit)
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
                    .focused($focused)
                    .onExitCommand(perform: cancel)
                    .accessibilityLabel(tr("Text", "내용"))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Palette.faint, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.outline))
            .padding(.leading, -13)
            .padding(.top, 2)
            .onAppear { focused = true }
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

private struct SpeakerName: View {
    let name: String
    let known: Bool
    let open: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(name)
                    .font(.system(size: 12, weight: .semibold))
                    .underline(hovering)
                    .foregroundStyle(known ? Palette.text : Palette.secondary)
                Image(systemName: "chevron.down")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(Palette.secondary)
                    .opacity(open ? 1 : 0.6)
                    .rotationEffect(.degrees(open ? 180 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityHint(known ? tr("Change who this is, or learn their voice", "사람을 바꾸거나 목소리를 학습합니다") : tr("Pick who this is", "누구인지 고릅니다"))
    }
}

/// Opens under a speaker's name. Someone named: change who it is, or learn their voice from here.
/// Nobody yet: pick who it is.
private struct SpeakerRow: View {
    @Environment(Library.self) private var library
    @Environment(VoiceTeacher.self) private var teacher
    let recording: Recording
    let result: MeetingResult
    let speaker: Int
    let person: Person?
    let pick: (UUID?) -> Void
    @State private var changing = false
    @State private var learning = false
    @State private var failed = false

    var body: some View {
        FlowLayout(spacing: 6) {
            if let person, !changing {
                pill("pencil", tr("Change", "변경")) { changing = true }
                if !recording.audioDeleted {
                    learnPill(person)
                }
            } else {
                ForEach(people) { candidate in
                    PersonChip(person: candidate, selected: candidate.id == person?.id) { choose(candidate.id) }
                }
                if person != nil {
                    Button { choose(nil) } label: {
                        Text(tr("Unknown", "모름"))
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.secondary)
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .overlay(Capsule().strokeBorder(Palette.off, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: changing)
    }

    /// Whoever isn't a speaker here already comes first.
    private var people: [Person] {
        let taken = Set(result.speakers.compactMap(\.personID))
        return library.people.filter { !taken.contains($0.id) } + library.people.filter { taken.contains($0.id) }
    }

    private func choose(_ id: UUID?) {
        failed = false
        changing = false
        pick(id)
    }

    private func learnPill(_ person: Person) -> some View {
        let learned = library.learnedVoice(of: person.id, from: recording.id)
        let unclear = !learned && (failed || !teacher.canLearn(from: recording, speaker: speaker))
        let title = learned ? tr("Learned", "학습됨")
            : learning ? tr("Learning…", "학습 중…")
            : unclear ? tr("Too unclear to learn", "또렷한 말소리가 부족합니다")
            : tr("Learn voice", "목소리 학습")
        return pill(learned ? "checkmark" : "waveform", title, muted: learned || unclear || learning) {
            learning = true
            Task {
                let outcome = try? await teacher.learnAll(from: recording, speaker: speaker, person: person.id)
                failed = outcome != .learned
                learning = false
            }
        }
        .disabled(learned || unclear || learning)
        .help(tr("Adds this speaker's clear parts to their voice.", "이 화자의 또렷한 구간을 목소리에 추가합니다."))
    }

    private func pill(_ icon: String, _ title: String, muted: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 10, weight: .semibold))
                Text(title).font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(muted ? Palette.secondary : Palette.text)
            .padding(.horizontal, 11)
            .frame(height: 26)
            .background(Palette.faint, in: Capsule())
            .overlay(Capsule().strokeBorder(muted ? Palette.hairline : Palette.outline, lineWidth: 1.5))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct PersonChip: View {
    let person: Person
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                SpeakerAvatar(person: person, size: 18)
                Text(person.name).font(.system(size: 12)).lineLimit(1)
            }
            .padding(.leading, 4)
            .padding(.trailing, 10)
            .frame(height: 26)
            .background(hovering ? Palette.control : Palette.tile, in: Capsule())
            .overlay(Capsule().strokeBorder(selected ? Palette.outlineHover : .clear, lineWidth: 1.5))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
