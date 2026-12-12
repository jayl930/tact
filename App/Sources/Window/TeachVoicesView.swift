import AppKit
import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

/// People › Teach voices: pick a transcript or an audio file, then choose which parts each voice learns from.
struct TeachVoicesView: View {
    @Environment(VoiceTeacher.self) private var teacher
    let done: () -> Void

    var body: some View {
        switch teacher.phase {
        case .idle:
            TeachStart(done: done)
        case .analyzing(let fraction):
            VStack(alignment: .leading, spacing: 14) {
                BackLink(tr("Teach voices", "목소리 학습")) { teacher.reset() }
                Text(tr("Splitting \(teacher.title) by voice…", "\(teacher.title)의 목소리를 나누는 중…")).font(.system(size: 13))
                ProgressView(value: fraction).tint(Palette.on).frame(maxWidth: 360)
                Spacer()
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        case .failed(let message):
            VStack(alignment: .leading, spacing: 14) {
                BackLink(tr("Teach voices", "목소리 학습")) { teacher.reset() }
                Text(message).foregroundStyle(Palette.warning)
                Spacer()
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        case .ready:
            TeachParts()
        }
    }
}

struct BackLink: View {
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                Text(title).font(.system(size: 12))
            }
            .foregroundStyle(Palette.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Where to teach from: a recent transcript, or any audio file.
private struct TeachStart: View {
    @Environment(VoiceTeacher.self) private var teacher
    @Environment(Library.self) private var library
    let done: () -> Void
    @State private var showAll = false

    private var transcripts: [Recording] {
        library.recordings.filter { $0.status == .done && $0.result != nil && !$0.audioDeleted }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    BackLink(tr("People", "사람"), action: done)
                    Text(tr("Teach voices", "목소리 학습")).font(.system(size: 20, weight: .semibold)).padding(.top, 6)
                    Text(tr("Pick a recording to listen to. You choose which parts each voice learns from.", "들어 볼 녹음을 고르세요. 어느 구간으로 목소리를 학습할지 직접 정합니다."))
                        .font(.system(size: 13)).foregroundStyle(Palette.secondary)
                }
                VStack(alignment: .leading, spacing: 6) {
                    sectionTitle(tr("From a transcript", "회의록에서"), note: tr("Already split by voice", "목소리가 이미 나뉘어 있음"))
                    if transcripts.isEmpty {
                        Text(tr("No transcripts with audio yet.", "오디오가 있는 회의록이 아직 없습니다.")).font(.system(size: 12)).foregroundStyle(Palette.secondary)
                    }
                    ForEach(showAll ? transcripts : Array(transcripts.prefix(4))) { recording in
                        transcriptRow(recording)
                    }
                    if transcripts.count > 4 && !showAll {
                        Button(tr("All transcripts", "모든 회의록")) { showAll = true }
                            .buttonStyle(.plain)
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.secondary)
                            .padding(.top, 2)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    sectionTitle(tr("From an audio file", "오디오 파일에서"), note: tr("Any recording with these people", "이 사람들이 나오는 아무 녹음"))
                    HStack(spacing: 12) {
                        Image(systemName: "waveform").font(.system(size: 14)).foregroundStyle(Palette.secondary).frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tr("Choose a file", "파일 선택")).font(.system(size: 13, weight: .medium))
                            Text(tr("Tact splits it by voice first. This takes about a minute.", "먼저 목소리별로 나눕니다. 1분쯤 걸립니다."))
                                .font(.system(size: 11)).foregroundStyle(Palette.secondary)
                        }
                        Spacer()
                        PlainButton(tr("Choose…", "선택…")) { choose() }
                    }
                    .padding(10)
                    .background(Palette.faint, in: RoundedRectangle(cornerRadius: 10))
                }
                Text(tr("Tact never adds to a voice by itself. It only learns from the parts you keep.", "목소리에 저절로 추가되는 것은 없습니다. 남겨 둔 구간으로만 학습합니다."))
                    .font(.system(size: 11)).foregroundStyle(Palette.secondary)
            }
            .padding(24)
            .frame(maxWidth: 620, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func sectionTitle(_ title: String, note: String) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 12, weight: .semibold))
            Text("· \(note)").font(.system(size: 12)).foregroundStyle(Palette.secondary)
        }
        .padding(.bottom, 2)
    }

    private func transcriptRow(_ recording: Recording) -> some View {
        let speakers = recording.result?.speakers ?? []
        let known = speakers.compactMap { $0.personID.flatMap(library.person) }
        return Button { teacher.start(recording) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(recording.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Text(note(known: known, unknown: speakers.count - known.count))
                        .font(.system(size: 11)).foregroundStyle(Palette.secondary).lineLimit(1)
                }
                Spacer()
                PeopleAvatars(ids: known.map(\.id), size: 20)
                Text(AppLanguage.current.dayAndTime(recording.startedAt))
                    .font(.system(size: 11)).foregroundStyle(Palette.secondary)
                Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(Palette.secondary)
            }
            .padding(10)
            .background(Palette.faint, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// "New voices: 준호, 서연 · 1 unknown speaker"
    private func note(known: [Person], unknown: Int) -> String {
        let voiceless = known.filter { library.voiceStrength(of: $0.id) == .none }.map(\.name)
        var parts: [String] = []
        if !voiceless.isEmpty {
            let names = voiceless.joined(separator: ", ")
            parts.append(tr("\(voiceless.count == 1 ? "New voice" : "New voices"): \(names)", "새 목소리: \(names)"))
        }
        if unknown > 0 {
            parts.append(tr("\(unknown) unknown \(unknown == 1 ? "speaker" : "speakers")", "모르는 화자 \(unknown)명"))
        }
        return parts.isEmpty ? tr("All voices known", "모두 아는 목소리") : parts.joined(separator: " · ")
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

/// Every part of one voice: hear it, keep it or leave it out, then add the kept parts.
private struct TeachParts: View {
    @Environment(VoiceTeacher.self) private var teacher
    @Environment(Library.self) private var library

    static let lanes: [Color] = [0x7A93C2, 0xD08A5C, 0x6FAE8A, 0xA08CC8, 0xB9B27A, 0x8FA9B0]
        .map { Color(nsColor: NSColor(srgbRed: CGFloat(($0 >> 16) & 0xFF) / 255, green: CGFloat(($0 >> 8) & 0xFF) / 255, blue: CGFloat($0 & 0xFF) / 255, alpha: 1)) }

    var body: some View {
        HStack(spacing: 0) {
            voiceList
                .frame(width: 236)
            Rectangle().fill(Palette.hairline).frame(width: 1)
            if let voice = teacher.voices.first(where: { $0.id == teacher.selected }) {
                VoicePartsList(voice: voice).id(voice.id)
            } else {
                Spacer()
            }
        }
    }

    private var voiceList: some View {
        VStack(alignment: .leading, spacing: 4) {
            BackLink(tr("Teach voices", "목소리 학습")) { teacher.reset() }
            Text(teacher.title).font(.system(size: 15, weight: .semibold)).lineLimit(2).padding(.top, 8)
            Text(teacher.subtitle).font(.system(size: 11)).foregroundStyle(Palette.secondary).padding(.bottom, 10)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Array(teacher.voices.enumerated()), id: \.element.id) { position, voice in
                        voiceRow(voice, lane: Self.lanes[position % Self.lanes.count])
                    }
                }
            }
        }
        .padding(16)
    }

    private func voiceRow(_ voice: VoiceTeacher.Voice, lane: Color) -> some View {
        let person = voice.personID.flatMap(library.person)
        let selected = teacher.selected == voice.id
        return HStack(spacing: 10) {
            Avatar(initial: person?.initial ?? "?", color: person.map { Palette.person($0.colorIndex) } ?? Palette.off, size: 26, ring: .clear)
            VStack(alignment: .leading, spacing: 2) {
                Text(voice.label).font(.system(size: 13, weight: .medium)).lineLimit(1)
                if let sub = sub(voice) {
                    Text(sub).font(.system(size: 11)).foregroundStyle(Palette.secondary)
                }
            }
            Spacer()
            RoundedRectangle(cornerRadius: 2).fill(lane).frame(width: 8, height: 8)
        }
        .padding(8)
        .background(selected ? Palette.tile : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture {
            teacher.stopPlaying()
            teacher.selected = voice.id
        }
    }

    /// Nothing for someone whose voice Tact hasn't learned.
    private func sub(_ voice: VoiceTeacher.Voice) -> String? {
        if teacher.added.contains(voice.id) {
            return tr("Added to voice", "목소리에 추가됨")
        }
        guard let person = voice.personID else {
            return tr("Who is this?", "누구인가요?")
        }
        switch library.voiceStrength(of: person) {
        case .none: return nil
        case .strong: return tr("Voice is strong", "목소리가 충분함")
        default: return tr("Voice known", "아는 목소리")
        }
    }
}

private struct VoicePartsList: View {
    @Environment(VoiceTeacher.self) private var teacher
    @Environment(Library.self) private var library
    @Environment(ProcessingQueue.self) private var queue
    let voice: VoiceTeacher.Voice

    var body: some View {
        let person = voice.personID.flatMap(library.person)
        let kept = teacher.keptParts(of: voice)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Avatar(initial: person?.initial ?? "?", color: person.map { Palette.person($0.colorIndex) } ?? Palette.off, size: 36, ring: .clear)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(person?.name ?? voice.label).font(.system(size: 16, weight: .semibold))
                            personMenu(person)
                        }
                        if let line = voiceLine(person) {
                            Text(line).font(.system(size: 12)).foregroundStyle(Palette.secondary)
                        }
                    }
                    Spacer()
                }
                Text(tr("Keep the parts where only \(person?.name ?? "this person") is talking, clearly. Click a part to hear it.",
                        "\(person?.name ?? "이 사람") 혼자 또렷하게 말하는 구간만 남기세요. 구간을 클릭하면 들을 수 있습니다."))
                    .font(.system(size: 12)).foregroundStyle(Palette.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 12)
            Rectangle().fill(Palette.hairline).frame(height: 1)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(voice.parts) { part in
                        partRow(part)
                    }
                }
                .padding(.horizontal, 12)
            }
            Rectangle().fill(Palette.hairline).frame(height: 1)
            footer(person: person, kept: kept)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
        }
    }

    private func personMenu(_ person: Person?) -> some View {
        Menu {
            ForEach(library.people) { candidate in
                Button(candidate.name) { name(candidate.id) }
            }
        } label: {
            Text(person.map { tr("Not \($0.name)?", "\($0.name) 아닌가요?") } ?? tr("Pick a person", "사람 고르기")).font(.system(size: 12)).underline()
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .foregroundStyle(Palette.secondary)
        .fixedSize()
    }

    /// Names the voice here and, for a transcript, in the transcript too.
    private func name(_ person: UUID) {
        teacher.setPerson(person, for: voice.id)
        if let id = teacher.recordingID, let recording = library.recordings.first(where: { $0.id == id }) {
            _ = try? queue.relabel(id, speaker: voice.id, as: person, languageName: Languages.name(recording.language))
        }
    }

    private func voiceLine(_ person: Person?) -> String? {
        guard let person else {
            return tr("Pick who this is first.", "먼저 누구인지 고르세요.")
        }
        let samples = library.clips(of: person.id).count
        let count = tr(samples == 1 ? "1 sample" : "\(samples) samples", "샘플 \(samples)개")
        switch library.voiceStrength(of: person.id) {
        case .none: return nil
        case .strong: return tr("Voice is strong · \(count). More is optional.", "목소리가 충분함 · \(count). 더 추가하지 않아도 됩니다.")
        default: return tr("Voice known · \(count)", "아는 목소리 · \(count)")
        }
    }

    private func partRow(_ part: VoicePart) -> some View {
        let isKept = teacher.kept[voice.id]?.contains(part.id) ?? false
        let isPlaying = teacher.playing == VoiceTeacher.PartID(voice: voice.id, part: part.id)
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: isKept ? "checkmark.square.fill" : "square")
                .font(.system(size: 14))
                .foregroundStyle(isKept ? Palette.on : Palette.secondary)
                .padding(.top, 1)
                .accessibilityLabel(isKept ? tr("Kept", "포함됨") : tr("Left out", "제외됨"))
            Button { teacher.togglePlay(part, of: voice) } label: {
                Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(Palette.buttonForeground)
                    .frame(width: 20, height: 20)
                    .background(Palette.buttonBackground, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPlaying ? tr("Stop", "중지") : tr("Play part", "구간 재생"))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("\(TranscriptRenderer.timestamp(part.range.start)) · \(AppLanguage.current.secondsLength(part.range.duration))")
                        .font(.system(size: 11)).monospacedDigit().foregroundStyle(Palette.secondary)
                    if let problem = part.problem {
                        Text(problem.title(.current))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Palette.warning)
                            .padding(.horizontal, 6)
                            .frame(height: 16)
                            .background(Palette.warning.opacity(0.12), in: Capsule())
                    }
                }
                if let text = part.text {
                    Text(text).font(.system(size: 13)).lineLimit(3)
                        .foregroundStyle(isKept ? Palette.text : Palette.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 8)
        .background(isPlaying ? Palette.tile : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture { teacher.toggle(part.id, of: voice.id) }
    }

    private func footer(person: Person?, kept: [VoicePart]) -> some View {
        let seconds = VoiceParts.seconds(kept)
        let added = teacher.added.contains(voice.id)
        let adding = teacher.adding == voice.id
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("\(kept.count) of \(voice.parts.count) parts kept", "\(voice.parts.count)개 중 \(kept.count)개 구간 남김")
                    + " · \(AppLanguage.current.secondsLength(seconds))")
                    .font(.system(size: 12, weight: .medium))
                Text(teacher.addError.map(ErrorText.show) ?? (seconds < VoiceParts.recommended
                    ? tr("Keep at least 20 s for a reliable voice.", "20초 이상 남겨야 목소리를 잘 알아봅니다.")
                    : tr("Parts marked too short, noisy or overlapping start unticked.", "너무 짧거나 시끄럽거나 겹치는 구간은 처음에 빠져 있습니다.")))
                    .font(.system(size: 11))
                    .foregroundStyle(teacher.addError == nil ? Palette.secondary : Palette.warning)
            }
            Spacer()
            Button {
                teacher.add(voice)
            } label: {
                HStack(spacing: 5) {
                    if added {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                    }
                    Text(added ? tr("Added", "추가됨") : adding ? tr("Adding…", "추가 중…") : person.map { tr("Add to \($0.name)'s voice", "\($0.name) 목소리에 추가") } ?? tr("Add to voice", "목소리에 추가"))
                }
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 14)
                .frame(height: 28)
                .foregroundStyle(Palette.buttonForeground)
                .background(Palette.buttonBackground, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(person == nil || kept.isEmpty || added || adding)
            .opacity(person == nil || kept.isEmpty || adding ? 0.4 : 1)
        }
    }

}
