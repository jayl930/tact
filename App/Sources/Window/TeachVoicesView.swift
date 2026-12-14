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
        content.onLeave(teacher.stopPlaying)
    }

    @ViewBuilder
    private var content: some View {
        switch teacher.phase {
        case .idle:
            TeachStart(done: done)
        case .analyzing(let fraction):
            VStack(alignment: .leading, spacing: 14) {
                BackLink(tr("Teach voices", "목소리 학습")) { teacher.reset() }
                Text(tr("Splitting \(teacher.title) by voice…", "\(teacher.title)의 목소리를 참석자별로 나누는 중…")).font(.system(size: 13))
                ProgressView(value: fraction).tint(Palette.on).frame(maxWidth: 360)
                Spacer()
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        case .failed(let message):
            VStack(alignment: .leading, spacing: 14) {
                BackLink(tr("Teach voices", "목소리 학습")) { teacher.reset() }
                Text(ErrorText.show(message)).font(.system(size: 13)).foregroundStyle(Palette.warning)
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
        library.recordings.filter { $0.status == .done && $0.result?.speakers.isEmpty == false && !$0.audioDeleted }
    }

    var body: some View {
        GeometryReader { space in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    BackLink(tr("People", "사람"), action: done)
                    Text(tr("Teach voices", "목소리 학습"))
                        .font(.system(size: 20, weight: .semibold))
                        .kerning(-0.3)
                        .padding(.top, 8)
                    Text(tr("Pick a recording to listen to. You choose which parts each voice learns from.",
                            "녹음을 고르면 참석자별로 나눠서 보여드려요. 학습에 쓸 부분은 직접 선택해요."))
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.secondary)
                        .padding(.top, 4)
                    sectionTitle(tr("From a transcript", "회의록에서"), note: tr("Already split by voice", "참석자별로 이미 나뉘어 있어요"))
                    if transcripts.isEmpty {
                        Text(tr("No transcripts with audio yet.", "아직 오디오가 있는 회의록이 없어요."))
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.secondary)
                            .frame(height: 54)
                    }
                    ForEach(showAll ? transcripts : Array(transcripts.prefix(4))) { recording in
                        transcriptRow(recording)
                    }
                    if transcripts.count > 4 && !showAll {
                        LinkButton(tr("All transcripts", "모든 회의록")) { showAll = true }
                            .padding(.top, 8)
                    }
                    sectionTitle(tr("From an audio file", "오디오 파일에서"), note: tr("Any recording with these people", "이 사람들의 목소리가 담긴 녹음"))
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tr("Choose a file", "파일 선택")).font(.system(size: 13))
                            Text(tr("Tact splits it by voice first. This takes about a minute.", "먼저 참석자별로 나눠요. 1분 정도 걸려요."))
                                .font(.system(size: 11))
                                .foregroundStyle(Palette.secondary)
                        }
                        Spacer()
                        OutlineButton(tr("Choose…", "선택…"), action: choose)
                    }
                    .frame(height: 54)
                    Spacer(minLength: 26)
                    Text(tr("Tact never adds to a voice by itself. It only learns from the parts you keep.",
                            "선택한 부분으로만 학습해요. 자동으로 추가되지 않아요."))
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.secondary)
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 22)
                .frame(maxWidth: 620, minHeight: space.size.height, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func sectionTitle(_ title: String, note: String) -> some View {
        VStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(note).font(.system(size: 11)).foregroundStyle(Palette.secondary)
            }
            Rectangle().fill(Palette.hairline).frame(height: 1)
        }
        .padding(.top, 26)
        .padding(.bottom, 4)
    }

    private func transcriptRow(_ recording: Recording) -> some View {
        let speakers = recording.result?.speakers ?? []
        let known = speakers.compactMap { $0.personID.flatMap(library.person) }
        return HoverRow(radius: 10, selected: false) {
            teacher.start(recording)
        } content: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(recording.title).font(.system(size: 13, weight: .semibold))
                        Text(when(recording.startedAt))
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.secondary)
                            .layoutPriority(1)
                    }
                    Text(note(known: known, unknown: speakers.count - known.count))
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                PeopleAvatars(ids: known.map(\.id), size: 20)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium)).foregroundStyle(Palette.secondary)
            }
            .padding(.horizontal, 14)
            .frame(height: 54)
        }
        .padding(.horizontal, -14)
    }

    /// "Today 10:02", "8 Dec"
    private func when(_ date: Date) -> String {
        let recent = Calendar.current.isDateInToday(date) || Calendar.current.isDateInYesterday(date)
        return recent ? AppLanguage.current.dayAndTime(date) : AppLanguage.current.date(date)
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
            parts.append(tr("\(unknown) unknown \(unknown == 1 ? "speaker" : "speakers")", "모르는 참석자 \(unknown)명"))
        }
        return parts.isEmpty ? tr("All voices known", "모든 목소리 등록됨") : parts.joined(separator: " · ")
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

/// Every part of one voice: hear it, keep it or leave it out, then add the kept parts. Who a voice is
/// gets picked in the list on the left, from the same grid of people as the popover.
private struct TeachParts: View {
    @Environment(VoiceTeacher.self) private var teacher
    @Environment(Library.self) private var library
    @Environment(ProcessingQueue.self) private var queue
    /// The voice whose picker is open under it.
    @State private var picking: Int?

    var body: some View {
        HStack(spacing: 0) {
            voiceList
                .frame(width: 250)
            Rectangle().fill(Palette.hairline).frame(width: 1)
            if let voice = teacher.voices.first(where: { $0.id == teacher.selected }) {
                VoicePartsList(voice: voice).id(voice.id)
            } else {
                Spacer()
            }
        }
        .onAppear {
            // Someone has to be picked before anything can be added.
            if let voice = teacher.voices.first(where: { $0.id == teacher.selected }), voice.personID == nil {
                picking = voice.id
            }
        }
    }

    private var voiceList: some View {
        VStack(alignment: .leading, spacing: 0) {
            BackLink(tr("Teach voices", "목소리 학습")) { teacher.reset() }
                .padding(.horizontal, 8)
            Text(teacher.title)
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(2)
                .padding(EdgeInsets(top: 8, leading: 8, bottom: 2, trailing: 8))
            Text(teacher.subtitle)
                .font(.system(size: 11))
                .foregroundStyle(Palette.secondary)
                .padding(EdgeInsets(top: 0, leading: 8, bottom: 14, trailing: 8))
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(teacher.voices) { voice in
                        voiceRow(voice)
                        if picking == voice.id {
                            VoicePersonPicker(current: voice.personID, taken: taken(besides: voice), pick: { person in
                                name(voice, as: person)
                                picking = nil
                            }, cancel: { picking = nil })
                            .padding(.top, 2)
                            .padding(.bottom, 6)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                }
                .padding(.bottom, 12)
                .animation(.easeOut(duration: 0.18), value: picking)
            }
            .scrollIndicators(.never)
        }
        .padding(.horizontal, 10)
        .padding(.top, 18)
    }

    /// A click selects the voice; on the selected one it opens or closes "who is this".
    private func voiceRow(_ voice: VoiceTeacher.Voice) -> some View {
        let person = voice.personID.flatMap(library.person)
        let selected = teacher.selected == voice.id
        let open = picking == voice.id
        return HoverRow(radius: 8, selected: selected) {
            if selected {
                // While its parts are being added, they would land on the person picked before.
                guard teacher.adding != voice.id else {
                    return
                }
                picking = open ? nil : voice.id
            } else {
                teacher.stopPlaying()
                teacher.selected = voice.id
                picking = person == nil ? voice.id : nil
            }
        } content: {
            HStack(spacing: 10) {
                SpeakerAvatar(person: person, number: voice.number, size: 26, background: selected ? Palette.control : Palette.tile)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(person?.name ?? voice.label)
                            .font(.system(size: 13, weight: selected ? .semibold : .medium))
                            .foregroundStyle(person == nil ? Palette.secondary : Palette.text)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(Palette.secondary)
                            .rotationEffect(.degrees(open ? 180 : 0))
                            .opacity(selected || open || person == nil ? 1 : 0)
                    }
                    if let sub = sub(voice, person: person) {
                        Text(sub).font(.system(size: 11)).foregroundStyle(Palette.secondary)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 48)
        }
        .help(selected ? tr("Choose who this is", "누구인지 선택") : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Only what helps: who still needs picking, a first voice, and what was just added.
    private func sub(_ voice: VoiceTeacher.Voice, person: Person?) -> String? {
        if teacher.added[voice.id] != nil {
            return "✓ " + tr("Added to voice", "학습 완료")
        }
        guard let person else {
            return tr("Pick who this is", "누구인지 선택")
        }
        return library.voiceStrength(of: person.id) == .none ? tr("New voice", "새 목소리") : nil
    }

    private func taken(besides voice: VoiceTeacher.Voice) -> Set<UUID> {
        Set(teacher.voices.filter { $0.id != voice.id }.compactMap(\.personID))
    }

    /// Names the voice here and, for a transcript, in the transcript too.
    private func name(_ voice: VoiceTeacher.Voice, as person: UUID) {
        teacher.setPerson(person, for: voice.id)
        if let id = teacher.recordingID, let recording = library.recordings.first(where: { $0.id == id }) {
            _ = try? queue.relabel(id, speaker: voice.id, as: person, languageName: Languages.name(recording.language))
        }
    }
}

private struct VoicePartsList: View {
    @Environment(VoiceTeacher.self) private var teacher
    @Environment(Library.self) private var library
    let voice: VoiceTeacher.Voice

    var body: some View {
        let person = voice.personID.flatMap(library.person)
        let kept = teacher.keptParts(of: voice)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                SpeakerAvatar(person: person, number: voice.number, size: 36)
                VStack(alignment: .leading, spacing: 3) {
                    Text(person?.name ?? voice.label).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    if let line = voiceLine(person) {
                        Text(line).font(.system(size: 12)).foregroundStyle(Palette.secondary)
                    }
                }
                Spacer()
            }
            .padding(EdgeInsets(top: 18, leading: 24, bottom: 14, trailing: 24))
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(voice.parts, content: partRow)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
                .opacity(person == nil ? 0.35 : 1)
                .disabled(person == nil)
            }
            .overlay {
                if person == nil {
                    Text(tr("Pick who this is in the list first", "왼쪽 목록에서 누구인지 먼저 선택해 주세요"))
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 14)
                        .frame(height: 32)
                        .background(Palette.tile, in: Capsule())
                }
            }
            Rectangle().fill(Palette.hairline).frame(height: 1)
            footer(person: person, kept: kept)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
        }
    }

    private func voiceLine(_ person: Person?) -> String? {
        guard let person else {
            return tr("Pick who this is", "누구인지 선택")
        }
        if teacher.added[voice.id] != nil {
            return "✓ " + tr("Added to voice", "학습 완료")
        }
        let samples = library.clips(of: person.id).count
        let count = AppLanguage.clips(samples)
        switch library.voiceStrength(of: person.id) {
        case .none: return tr("New voice", "새 목소리")
        case .strong: return tr("Voice is strong · \(count). More is optional.", "학습 충분 · \(count). 더 추가하지 않아도 돼요.")
        default: return tr("Voice known · \(count)", "등록된 목소리 · \(count)")
        }
    }

    private func partRow(_ part: VoicePart) -> some View {
        let isKept = teacher.kept[voice.id]?.contains(part.id) ?? false
        let isPlaying = teacher.playing == VoiceTeacher.PartID(voice: voice.id, part: part.id)
        return HoverRow(radius: 8, selected: isPlaying) {
            teacher.toggle(part.id, of: voice.id)
        } content: {
            HStack(spacing: 12) {
                CheckBox(on: isKept)
                // The play button goes here, on top of the row.
                Color.clear.frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(PlayerBar.clock(part.range.start))
                    Text(AppLanguage.current.secondsLength(part.range.duration))
                }
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(Palette.secondary)
                .frame(minWidth: 44, alignment: .leading)
                Text(part.text ?? "")
                    .font(.system(size: 13))
                    .lineSpacing(2)
                    .lineLimit(3)
                    .opacity(isKept ? 1 : 0.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let problem = part.problem {
                    Text(problem.title(.current))
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.secondary)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
        }
        .accessibilityValue(isKept ? tr("Kept", "선택됨") : tr("Left out", "선택 안 됨"))
        .overlay(alignment: .leading) {
            Button { teacher.togglePlay(part, of: voice) } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 9))
                    .frame(width: 26, height: 26)
                    .background(isPlaying ? Palette.control : Palette.tile, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPlaying ? tr("Stop", "정지") : tr("Play part", "이 부분 재생"))
            .padding(.leading, 38)
        }
    }

    private func addLabel(person: Person?, added: Bool, adding: Bool) -> String {
        if added {
            return tr("Added", "학습 완료")
        }
        if adding {
            return tr("Adding…", "학습 중…")
        }
        return person.map { tr("Add to \($0.name)’s voice", "\($0.name) 목소리 학습") } ?? tr("Add to voice", "목소리 학습")
    }

    private func footer(person: Person?, kept: [VoicePart]) -> some View {
        let seconds = VoiceParts.seconds(kept)
        let added = teacher.added[voice.id] != nil
        let adding = teacher.adding == voice.id
        let addError = teacher.addErrors[voice.id]
        // One voice is added at a time.
        let off = person == nil || kept.isEmpty || teacher.adding != nil
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("\(kept.count) of \(voice.parts.count) parts kept", "\(voice.parts.count)개 중 \(kept.count)개 선택")
                    + " · \(AppLanguage.current.secondsLength(seconds))")
                    .font(.system(size: 12))
                if let addError {
                    Text(ErrorText.show(addError))
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.warning)
                } else if seconds < VoiceParts.recommended, !kept.isEmpty {
                    Text(tr("20 s or more is more reliable.", "20초 이상이면 더 정확해요."))
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.secondary)
                }
            }
            Spacer()
            Button {
                teacher.add(voice)
            } label: {
                HStack(spacing: 5) {
                    if added {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                    }
                    Text(addLabel(person: person, added: added, adding: adding))
                }
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 18)
                .frame(height: 32)
                .foregroundStyle(off ? Palette.secondary : Palette.buttonForeground)
                .background(off ? Palette.tile : Palette.buttonBackground, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.pressable)
            .disabled(off || added)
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
