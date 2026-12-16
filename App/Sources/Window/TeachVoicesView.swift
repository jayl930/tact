import AppKit
import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

/// People › Teach voices, on one page: the recordings to teach from on the left, and on the right one
/// row per voice in the picked one, to hear it, say who it is and learn it. A few good parts of each
/// voice are picked already; opening its parts is only for changing them.
struct TeachVoicesView: View {
    @Environment(VoiceTeacher.self) private var teacher
    @Environment(Library.self) private var library
    let done: () -> Void
    /// "From an audio file" is picked in the list, and no file is chosen yet.
    @State private var choosingFile = false

    private var transcripts: [Recording] { Self.sources(in: library) }

    /// Transcripts with voices and audio to teach from, newest first.
    static func sources(in library: Library) -> [Recording] {
        library.recordings.filter { $0.status == .done && $0.result?.speakers.isEmpty == false && !$0.audioDeleted }
    }

    /// Opens the newest transcript, the one most often taught from.
    static func begin(_ teacher: VoiceTeacher, library: Library) {
        if teacher.phase == .idle, let first = sources(in: library).first {
            teacher.start(first)
        }
    }

    var body: some View {
        ListDetail {
            TeachSources(transcripts: transcripts, choosingFile: $choosingFile, done: done)
        } detail: {
            detail
        }
        .onAppear {
            // The newest recording is the one most often taught from.
            if teacher.phase == .idle, !choosingFile {
                if let first = transcripts.first {
                    teacher.start(first)
                } else {
                    choosingFile = true
                }
            }
        }
        .onLeave(teacher.stopPlaying)
    }

    @ViewBuilder private var detail: some View {
        switch teacher.phase {
        case .idle:
            if choosingFile {
                FileDrop()
            }
        case .analyzing(let fraction):
            Splitting(fraction: fraction) {
                teacher.reset()
                choosingFile = true
            }
        case .failed(let message):
            VStack(spacing: Space.medium) {
                Text(ErrorText.show(message)).textRole(.body).foregroundStyle(Palette.warning)
                ActionButton(tr("Choose another file…", "다른 파일 선택…")) {
                    teacher.reset()
                    choosingFile = true
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .ready:
            TeachVoices()
        }
    }
}

/// The name a person goes by here: "Me" for the user, as everywhere they are one of the speakers.
@MainActor func teachName(_ person: Person) -> String {
    person.isMe ? tr("Me", "나") : person.name
}

/// The list: recordings with their voices and audio, then "From an audio file…".
private struct TeachSources: View {
    @Environment(VoiceTeacher.self) private var teacher
    @Environment(Library.self) private var library
    let transcripts: [Recording]
    @Binding var choosingFile: Bool
    let done: () -> Void
    @Namespace private var selectionSpace

    private var fileSelected: Bool {
        choosingFile || (teacher.recordingID == nil && teacher.phase != .idle)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HeaderBand(inset: Metrics.listInset) {
                ActionButton(tr("Back to People", "사람으로 돌아가기"), systemImage: "chevron.left", kind: .quiet, iconOnly: true, action: done)
                    .padding(.leading, -Space.tight)
                PageTitle(tr("Teach voices", "목소리 학습"))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(transcripts) { recording in
                        row(recording)
                    }
                    if !transcripts.isEmpty {
                        Hairline().padding(.horizontal, Space.small).padding(.vertical, 6)
                    }
                    HoverRow(radius: 8, selected: fileSelected) {
                        teacher.reset()
                        choosingFile = true
                    } content: {
                        HStack(spacing: Space.small) {
                            Image(systemName: "waveform").foregroundStyle(Palette.secondary)
                            Text(tr("From an audio file…", "오디오 파일에서…"))
                                .font(.system(size: 13, weight: fileSelected ? .semibold : .regular))
                                .transaction { $0.animation = nil }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: Metrics.row)
                    }
                }
                .padding(.horizontal, Space.small)
                .padding(.bottom, Space.medium)
                .environment(\.selectionSpace, selectionSpace)
            }
            .scrollIndicators(.never)
        }
    }

    private func row(_ recording: Recording) -> some View {
        let on = teacher.recordingID == recording.id && !choosingFile
        return HoverRow(radius: 8, selected: on) {
            guard !on else {
                return
            }
            choosingFile = false
            teacher.start(recording)
        } content: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: Space.small) {
                    Text(recording.title)
                        .font(.system(size: 13, weight: on ? .semibold : .medium))
                        .transaction { $0.animation = nil }
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                    Text(when(recording.startedAt)).textRole(.small).foregroundStyle(Palette.secondary).fixedSize()
                }
                Text(note(recording)).textRole(.small).foregroundStyle(Palette.secondary)
            }
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: Metrics.twoLineRow)
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// "Today 10:02", "8 Dec"
    private func when(_ date: Date) -> String {
        let recent = Calendar.current.isDateInToday(date) || Calendar.current.isDateInYesterday(date)
        return recent ? AppLanguage.current.dayAndTime(date) : AppLanguage.current.date(date)
    }

    /// What there is to teach: new voices, unknown ones, or nothing left.
    private func note(_ recording: Recording) -> String {
        let speakers = recording.result?.speakers ?? []
        let known = speakers.compactMap { $0.personID.flatMap(library.person) }
        let fresh = known.filter { library.voiceStrength(of: $0.id) == .none }.map(teachName)
        let unknown = speakers.count - known.count
        var parts: [String] = []
        if !fresh.isEmpty {
            parts.append(tr("New: \(fresh.joined(separator: ", "))", "새 목소리: \(fresh.joined(separator: ", "))"))
        }
        if unknown > 0 {
            parts.append(tr("\(unknown) unknown", "모르는 참석자 \(unknown)명"))
        }
        return parts.isEmpty ? tr("All voices known", "모든 목소리 등록됨") : parts.joined(separator: " · ")
    }
}

/// "From an audio file": drop one here or choose it.
private struct FileDrop: View {
    @Environment(VoiceTeacher.self) private var teacher
    @State private var targeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HeaderBand { PageTitle(tr("From an audio file", "오디오 파일에서")) }
            Text(tr("Any recording with these people. Tact splits it by voice first, in about a minute.",
                    "이 사람들의 목소리가 담긴 녹음이면 돼요. 먼저 참석자별로 나눠요. 1분 정도 걸려요."))
                .textRole(.secondary)
                .foregroundStyle(Palette.secondary)
                .padding(.horizontal, Metrics.inset)
                .padding(.top, -Space.small)
                .padding(.bottom, Space.medium)
            Hairline()
            VStack(spacing: Space.medium) {
                Image(systemName: "waveform")
                    .font(.system(size: 20))
                    .foregroundStyle(Palette.secondary)
                    .frame(width: 44, height: 44)
                    .background(Palette.tile, in: RoundedRectangle(cornerRadius: 12))
                Text(tr("Drop an audio file here", "오디오 파일을 여기에 놓으세요")).textRole(.section)
                ActionButton(tr("Choose File…", "파일 선택…"), action: choose)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(targeted ? Palette.rowHover : Palette.tile.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
            .padding(Metrics.inset)
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first else {
                    return false
                }
                teacher.analyze(url)
                return true
            } isTargeted: { targeted = $0 }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .mpeg4Movie, .quickTimeMovie]
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        teacher.analyze(url)
    }
}

/// A file being split by voice. The list stays where it is.
private struct Splitting: View {
    @Environment(VoiceTeacher.self) private var teacher
    let fraction: Double
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HeaderBand { PageTitle(teacher.title) }
            Hairline()
            VStack(spacing: Space.medium) {
                Text(tr("Splitting by voice…", "참석자별로 나누는 중…")).textRole(.section)
                ProgressBar(fraction: fraction).frame(width: 260)
                Text("\(Int(fraction * 100))%").textRole(.secondary).monospacedDigit().foregroundStyle(Palette.secondary)
                ActionButton(tr("Cancel", "취소"), kind: .quiet, action: cancel)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, 60)
        }
    }
}

/// The picked recording's voices, one row each, most talk first.
private struct TeachVoices: View {
    @Environment(VoiceTeacher.self) private var teacher
    @Environment(Library.self) private var library
    @Environment(ProcessingQueue.self) private var queue
    /// The voice whose parts are open under it, and the one whose "who is this" is open.
    @State private var open: Int?
    @State private var picking: Int?
    /// Narrow: the parts button shows only how many, so the name keeps some room.
    @State private var compact = false

    var body: some View {
        let ready = teacher.voices.filter(teacher.needsLearning)
        VStack(alignment: .leading, spacing: 0) {
            HeaderBand {
                PageTitle(teacher.title)
                Spacer(minLength: Space.small)
                // The title stays while learning, so the button keeps its size.
                if ready.count > 1 || (teacher.adding != nil && !ready.isEmpty) {
                    ActionButton(tr("Learn all \(ready.count)", "\(ready.count)명 모두 학습"), kind: .primary) { teacher.addAll() }
                        .disabled(teacher.adding != nil)
                        .transaction { $0.animation = nil }
                }
            }
            Text(teacher.subtitle)
                .textRole(.secondary)
                .foregroundStyle(Palette.secondary)
                .padding(.horizontal, Metrics.inset)
                .padding(.top, -Space.small)
                .padding(.bottom, Space.medium)
            Hairline()
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(teacher.voices) { voice in
                        VoiceRow(voice: voice, compact: compact, open: $open, picking: $picking, name: { name(voice, as: $0) })
                    }
                }
                .padding(.horizontal, Metrics.inset)
                .padding(.bottom, Space.large)
                .animation(Motion.row, value: open)
                .animation(Motion.row, value: picking)
            }
            .onGeometryChange(for: Bool.self) { $0.size.width < 560 } action: { compact = $0 }
        }
        .onChange(of: teacher.recordingID) {
            open = nil
            picking = nil
        }
    }

    /// Names the voice here and, for a transcript, in the transcript too.
    private func name(_ voice: VoiceTeacher.Voice, as person: UUID) {
        teacher.setPerson(person, for: voice.id)
        picking = nil
        if let id = teacher.recordingID, let recording = library.recordings.first(where: { $0.id == id }) {
            _ = try? queue.relabel(id, speaker: voice.id, as: person, languageName: Languages.name(recording.language))
        }
    }
}

/// One voice: who, how well it is known, a listen, its picked parts and Learn. The listen, parts and
/// Learn sit in columns of their own, so they line up from row to row whatever the row says.
private struct VoiceRow: View {
    @Environment(VoiceTeacher.self) private var teacher
    @Environment(Library.self) private var library
    let voice: VoiceTeacher.Voice
    let compact: Bool
    @Binding var open: Int?
    @Binding var picking: Int?
    let name: (UUID) -> Void

    private static let actionWidth: CGFloat = 104
    private var partsWidth: CGFloat { compact ? 48 : 124 }

    var body: some View {
        let person = voice.personID.flatMap(library.person)
        let kept = teacher.keptParts(of: voice)
        let learned = teacher.added[voice.id] != nil
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.small) {
                SpeakerAvatar(person: person, number: voice.number, size: 28)
                    .padding(.trailing, Space.tight)
                VStack(alignment: .leading, spacing: 2) {
                    who(person)
                    Text(state(person))
                        .textRole(.small)
                        .foregroundStyle(stateColor(person))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // ZStacks, not Groups: an empty Group is no view at all, and its column would go with it.
                ZStack { listen(kept.first ?? voice.parts.first) }
                    .frame(width: 26)
                ZStack {
                    if !learned {
                        partsButton(kept)
                    }
                }
                .frame(width: partsWidth, alignment: .trailing)
                action(person: person, learned: learned)
                    .frame(width: Self.actionWidth, alignment: .trailing)
            }
            .padding(.vertical, 10)
            .frame(minHeight: 56)
            if picking == voice.id {
                VoicePersonPicker(current: voice.personID, taken: taken, pick: name, cancel: { picking = nil })
                    .frame(maxWidth: 360, alignment: .leading)
                    .padding(.leading, 40)
                    .padding(.bottom, Space.medium)
                    .transition(.opacity)
            }
            if open == voice.id {
                parts
                    .padding(.bottom, Space.small)
                    .transition(Motion.reveal)
            }
            Hairline()
        }
        .clipped()
    }

    /// The name, and a way to change who it is: a wrong pick can be put right here.
    @ViewBuilder
    private func who(_ person: Person?) -> some View {
        if let person {
            Button {
                picking = picking == voice.id ? nil : voice.id
                open = nil
            } label: {
                HStack(spacing: 4) {
                    Text(teachName(person)).textRole(.body, emphasized: true)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(Palette.secondary)
                }
                .lineLimit(1)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(tr("Change who this is", "다른 사람으로 바꾸기"))
        } else {
            Text(voice.label)
                .textRole(.body, emphasized: true)
                .foregroundStyle(Palette.secondary)
                .lineLimit(1)
        }
    }

    /// "4 parts · 48 s ⌄": opens the parts to change them.
    private func partsButton(_ kept: [VoicePart]) -> some View {
        let count = tr("\(kept.count) parts", "구간 \(kept.count)개")
        let seconds = AppLanguage.current.secondsLength(VoiceParts.seconds(kept))
        return Button {
            open = open == voice.id ? nil : voice.id
            picking = nil
        } label: {
            HStack(spacing: 5) {
                Text(compact ? "\(kept.count)" : count + " · " + seconds)
                    .monospacedDigit()
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .rotationEffect(.degrees(open == voice.id ? 180 : 0))
            }
            .textRole(.secondary)
            .foregroundStyle(Palette.secondary)
        }
        .buttonStyle(ActionStyle(kind: .quiet))
        .help(tr("Choose the parts · \(count) · \(seconds)", "구간 고르기 · \(count) · \(seconds)"))
        .accessibilityLabel(count + " · " + seconds)
    }

    @ViewBuilder
    private func action(person: Person?, learned: Bool) -> some View {
        if person == nil {
            ActionButton(tr("Who is this?", "누구인지 선택")) {
                picking = picking == voice.id ? nil : voice.id
                open = nil
            }
        } else if learned {
            Label(tr("Learned", "학습 완료"), systemImage: "checkmark")
                .textRole(.secondary)
                .foregroundStyle(Palette.secondary)
                .lineLimit(1)
        } else {
            ActionButton(teacher.adding == voice.id ? tr("Learning…", "학습 중…") : tr("Learn", "학습")) { teacher.add(voice) }
                .disabled(!teacher.canAdd(voice) || teacher.adding != nil)
                .transaction { $0.animation = nil }
        }
    }

    /// The picked parts first, so what will be learned is in sight; then the others, by time.
    private var parts: some View {
        let picked = VoiceParts.pick(voice.parts)
        let first = voice.parts.filter { picked.contains($0.id) }
        let rest = voice.parts.filter { !picked.contains($0.id) }
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(first) { part in
                PartRow(voice: voice, part: part)
            }
            if !rest.isEmpty {
                Text(tr("Other parts", "다른 구간"))
                    .textRole(.small)
                    .foregroundStyle(Palette.secondary)
                    .padding(.horizontal, 10)
                    .padding(.top, Space.medium)
                    .padding(.bottom, Space.tight)
                ForEach(rest) { part in
                    PartRow(voice: voice, part: part)
                }
            }
        }
    }

    /// Plays the first picked part: enough to hear whose voice it is.
    @ViewBuilder
    private func listen(_ part: VoicePart?) -> some View {
        if let part {
            let playing = teacher.playing?.voice == voice.id
            Button {
                if playing {
                    teacher.stopPlaying()
                } else {
                    teacher.togglePlay(part, of: voice)
                }
            } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 9))
                    .frame(width: 26, height: 26)
                    .background(playing ? Palette.control : Palette.tile, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(playing ? tr("Stop", "정지") : tr("Listen", "목소리 듣기"))
        }
    }

    private var taken: Set<UUID> {
        Set(teacher.voices.filter { $0.id != voice.id }.compactMap(\.personID))
    }

    private func state(_ person: Person?) -> String {
        if let error = teacher.addErrors[voice.id] {
            return ErrorText.show(error)
        }
        guard let person else {
            return tr("Unknown", "모르는 참석자")
        }
        if teacher.added[voice.id] != nil {
            return tr("Voice known", "등록된 목소리")
        }
        let count = AppLanguage.clips(library.clips(of: person.id).count)
        switch library.voiceStrength(of: person.id) {
        case .none: return tr("New voice", "새 목소리")
        case .strong: return tr("Voice is strong · \(count)", "학습 충분 · \(count)")
        default: return tr("Voice known · \(count)", "등록된 목소리 · \(count)")
        }
    }

    private func stateColor(_ person: Person?) -> Color {
        if teacher.addErrors[voice.id] != nil {
            return Palette.warning
        }
        guard let person, teacher.added[voice.id] == nil else {
            return Palette.secondary
        }
        return library.voiceStrength(of: person.id) == .none ? Palette.warning : Palette.secondary
    }
}

/// One part of a voice, opened under its row: tick it to learn from it, play it to hear it.
private struct PartRow: View {
    @Environment(VoiceTeacher.self) private var teacher
    let voice: VoiceTeacher.Voice
    let part: VoicePart

    var body: some View {
        let isKept = teacher.kept[voice.id]?.contains(part.id) ?? false
        let isPlaying = teacher.playing == VoiceTeacher.PartID(voice: voice.id, part: part.id)
        HoverRow(radius: 8, selected: isPlaying) {
            teacher.toggle(part.id, of: voice.id)
        } content: {
            HStack(alignment: .top, spacing: 12) {
                CheckBox(on: isKept).padding(.top, 2)
                // The play button goes here, on top of the row.
                Color.clear.frame(width: 26, height: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(PlayerBar.clock(part.range.start) + " · " + AppLanguage.current.secondsLength(part.range.duration))
                    if let problem = part.problem {
                        Text(problem.title(.current)).foregroundStyle(Palette.warning)
                    }
                }
                .textRole(.small)
                .monospacedDigit()
                .foregroundStyle(Palette.secondary)
                .fixedSize()
                .frame(minWidth: 96, alignment: .leading)
                Text(part.text ?? "")
                    .textRole(.body)
                    .lineLimit(isPlaying ? nil : 2)
                    .opacity(isKept ? 1 : 0.5)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .help(part.text ?? "")
            }
            .animation(Motion.row, value: isPlaying)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .accessibilityValue(isKept ? tr("Kept", "선택됨") : tr("Left out", "선택 안 됨"))
        .overlay(alignment: .topLeading) {
            Button { teacher.togglePlay(part, of: voice) } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 8))
                    .frame(width: 22, height: 22)
                    .background(isPlaying ? Palette.control : Palette.tile, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPlaying ? tr("Stop", "정지") : tr("Play part", "이 부분 재생"))
            .padding(.leading, 40)
            .padding(.top, 7)
        }
    }
}

/// The tick in front of a part.
private struct CheckBox: View {
    let on: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4)
        shape
            .fill(on ? Palette.buttonBackground : .clear)
            .overlay { shape.strokeBorder(on ? .clear : Palette.off, lineWidth: 1.5) }
            .overlay {
                if on {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Palette.buttonForeground)
                }
            }
            .frame(width: 16, height: 16)
    }
}
