import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

/// "Teach voices" under a note's title, beside its folder and just as quiet. It opens the panel with everyone
/// who speaks in the note.
struct LearnChip: View {
    let recording: Recording
    let result: MeetingResult
    /// Nothing is left to learn, and everyone has a name.
    let done: Bool
    /// The short title, where there is no room for the other.
    var short = false
    /// Kept by the heading: the chip is another one when its row is laid out another way.
    @Binding var open: Bool
    let chooseSegments: () -> Void
    @State private var hovering = false

    private var title: String {
        if done {
            return tr("Learned", "학습 완료")
        }
        return short ? tr("Teach", "학습") : tr("Teach voices", "목소리 학습")
    }

    var body: some View {
        Button { open.toggle() } label: {
            HeaderChip(symbol: done ? "checkmark" : "waveform", title: title, lit: hovering || open, opens: true)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(done ? title : tr("Teach voices", "목소리 학습"))
        .tactMenu(isPresented: $open, width: LearnPanel.width, room: LearnPanel.room) { height in
            LearnPanel(recording: recording, result: result, height: height, chooseSegments: chooseSegments)
        }
    }
}

/// Everyone who speaks in a note, a row each: hear them, say who they are, learn their voice. It stays open
/// for all of that, and learning goes on once it is closed.
struct LearnPanel: View {
    @Environment(Library.self) private var library
    @Environment(VoiceTeacher.self) private var teacher
    @Environment(\.closeMenu) private var closeMenu
    let recording: Recording
    let result: MeetingResult
    let height: CGFloat
    let chooseSegments: () -> Void
    /// The speaker whose name is being picked, in place of the rows.
    @State private var naming: Int?
    /// How many "Learn all" was pressed for. It stays there with that number until the panel closes.
    @State private var asked: Int?

    static let width: CGFloat = 300
    /// The height under which it opens upward, if there is more room there: four rows and what is under them.
    static let room: CGFloat = 4 * Metrics.row + footer(all: true) + edges
    /// Over and under the rows, together with what the menu's panel adds.
    private static let edges: CGFloat = 10
    /// The most rows without scrolling. With more, half a row follows and says that the list scrolls.
    private static let mostRows = 8

    private static func footer(all: Bool) -> CGFloat {
        SpeakerPeople.divider + CGFloat(all ? 2 : 1) * Metrics.control
    }

    var body: some View {
        let lessons = teacher.lessons(in: recording, result: result)
        VStack(alignment: .leading, spacing: 0) {
            if let lesson = lessons.first(where: { $0.id == naming }) {
                SpeakerPeople(recording: recording, result: result, group: lesson.group, height: height - Self.edges, stays: true) {
                    naming = nil
                }
                .id(lesson.id)
            } else {
                rows(lessons)
            }
        }
        // The panel around it has the rest.
        .padding(Self.edges / 2 - Space.tight)
    }

    @ViewBuilder
    private func rows(_ lessons: [Lesson]) -> some View {
        let count = asked ?? lessons.left
        let most = lessons.count > Self.mostRows ? CGFloat(Self.mostRows) + 0.5 : CGFloat(lessons.count)
        ScrollView {
            VStack(spacing: 0) {
                ForEach(lessons) { lesson in
                    LessonRow(recording: recording, result: result, lesson: lesson) { naming = lesson.id }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.never)
        .frame(height: min(most * Metrics.row, max(Metrics.row, height - Self.edges - Self.footer(all: count > 1))))
        MenuDivider()
        if count > 1 {
            MenuRow(title: tr("Learn all \(count)", "\(count)명 모두 학습"), muted: asked != nil, stays: true) {
                asked = count
                teacher.learnEveryone(in: recording.id)
            } icon: {
                Image(systemName: "waveform").textRole(.small).frame(width: 18)
            }
            .disabled(asked != nil)
        }
        MenuRow(title: tr("Choose segments", "구간 직접 선택"), trailing: "chevron.right") {
            closeMenu?()
            chooseSegments()
        } icon: {
            Image(systemName: "slider.horizontal.3").textRole(.small).frame(width: 18)
        }
    }
}

/// One speaker in the panel.
private struct LessonRow: View {
    @Environment(Library.self) private var library
    @Environment(VoiceTeacher.self) private var teacher
    @Environment(VoiceListener.self) private var listener
    let recording: Recording
    let result: MeetingResult
    let lesson: Lesson
    /// Shows the people to pick from.
    let name: () -> Void

    /// The end of the row, as wide for every state: the listen buttons line up.
    private var column: CGFloat { AppLanguage.current == .korean ? 82 : 107 }

    var body: some View {
        let main = lesson.group.main
        let person = lesson.group.personID.flatMap(library.person)
        let label = TranscriptRenderer.label(for: main, in: result, names: library.names, language: .current)
        HStack(spacing: 9) {
            SpeakerAvatar(person: person, number: TranscriptRenderer.number(of: main, in: result, names: library.names), size: 18)
            Text(label)
                .textRole(.body)
                .foregroundStyle(person == nil ? Palette.secondary : Palette.text)
                .lineLimit(1)
                .help(label)
                .frame(maxWidth: .infinity, alignment: .leading)
            ListenButton(size: 22, playing: isPlaying, resting: Palette.control, action: listen)
            state.frame(width: column, alignment: .trailing)
        }
        .padding(.horizontal, Space.small)
        .frame(height: Metrics.row)
    }

    @ViewBuilder private var state: some View {
        switch lesson.state {
        case .unnamed:
            button(tr("Choose person", "사람 선택"), action: name)
        case .ready:
            button(tr("Learn", "학습"), action: learn)
        case .failed:
            button(tr("Try again", "다시 시도"), action: learn)
        case .learning:
            note(tr("Learning…", "학습 중…"))
        case .learned:
            HStack(spacing: 5) {
                Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).accessibilityHidden(true)
                note(tr("Learned", "학습 완료"))
            }
            .foregroundStyle(Palette.secondary)
        case .unclear:
            note(tr("Too little audio", "음성 부족"))
        }
    }

    private func button(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: TextRole.secondary.size, weight: .medium))
                .fixedSize()
                .padding(.horizontal, 10)
                .frame(height: Metrics.smallControl)
                // The usual button is the menu's own colour in the dark.
                .background(Palette.control, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }

    private func note(_ text: String) -> some View {
        Text(text).textRole(.secondary).foregroundStyle(Palette.secondary).lineLimit(1)
    }

    private func learn() {
        guard let person = lesson.group.personID else {
            return
        }
        Task { await teacher.learn(from: recording, speaker: lesson.speaker, as: person) }
    }

    private var isPlaying: Bool {
        listener.playing?.owner == recording.id && listener.playing?.voice == lesson.id
    }

    private func listen() {
        if isPlaying {
            listener.stop()
        } else if let part = teacher.sample(of: lesson, in: result) {
            listener.toggle(VoiceListener.Place(owner: recording.id, voice: lesson.id, part: part.id),
                            in: teacher.audioPath(of: lesson.speaker, in: recording, result: result),
                            from: part.range.start, for: part.range.duration)
        }
    }
}

/// Plays a bit of a voice, and stops it. Not while recording: the mic would record it.
struct ListenButton: View {
    @Environment(RecorderController.self) private var recorder
    let size: CGFloat
    let playing: Bool
    var resting = Palette.tile
    var label = tr("Listen", "목소리 듣기")
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.system(size: size < 26 ? 8 : 9))
                .symbolSwap(playing)
                .frame(width: size, height: size)
                .background(playing ? Palette.control : resting, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(recorder.isRecording)
        .opacity(recorder.isRecording ? 0.4 : 1)
        .accessibilityLabel(playing ? tr("Stop", "정지") : label)
    }
}
