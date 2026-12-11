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
                BackLink("Teach voices") { teacher.reset() }
                Text("Splitting \(teacher.title) by voice…").font(.system(size: 13))
                ProgressView(value: fraction).tint(Palette.on).frame(maxWidth: 360)
                Spacer()
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        case .failed(let message):
            VStack(alignment: .leading, spacing: 14) {
                BackLink("Teach voices") { teacher.reset() }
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
                    BackLink("People", action: done)
                    Text("Teach voices").font(.system(size: 20, weight: .semibold)).padding(.top, 6)
                    Text("Pick a recording to listen to. You choose which parts each voice learns from.")
                        .font(.system(size: 13)).foregroundStyle(Palette.secondary)
                }
                VStack(alignment: .leading, spacing: 6) {
                    sectionTitle("From a transcript", note: "Already split by voice")
                    if transcripts.isEmpty {
                        Text("No transcripts with audio yet.").font(.system(size: 12)).foregroundStyle(Palette.secondary)
                    }
                    ForEach(showAll ? transcripts : Array(transcripts.prefix(4))) { recording in
                        transcriptRow(recording)
                    }
                    if transcripts.count > 4 && !showAll {
                        Button("All transcripts") { showAll = true }
                            .buttonStyle(.plain)
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.secondary)
                            .padding(.top, 2)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    sectionTitle("From an audio file", note: "Any recording with these people")
                    HStack(spacing: 12) {
                        Image(systemName: "waveform").font(.system(size: 14)).foregroundStyle(Palette.secondary).frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Choose a file").font(.system(size: 13, weight: .medium))
                            Text("Tact splits it by voice first. This takes about a minute.")
                                .font(.system(size: 11)).foregroundStyle(Palette.secondary)
                        }
                        Spacer()
                        PlainButton("Choose…") { choose() }
                    }
                    .padding(10)
                    .background(Palette.faint, in: RoundedRectangle(cornerRadius: 10))
                }
                Text("Tact never adds to a voice by itself. It only learns from the parts you keep.")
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
                Text(recording.startedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.system(size: 11)).foregroundStyle(Palette.secondary)
                Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(Palette.secondary)
            }
            .padding(10)
            .background(Palette.faint, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// "준호 and 서연 have no voice yet. 1 unknown speaker."
    private func note(known: [Person], unknown: Int) -> String {
        let voiceless = known.filter { library.voiceStrength(of: $0.id) == .none }.map(\.name)
        var parts: [String] = []
        if !voiceless.isEmpty {
            let names = voiceless.count == 1 ? voiceless[0] : voiceless.dropLast().joined(separator: ", ") + " and " + voiceless[voiceless.count - 1]
            parts.append("\(names) \(voiceless.count == 1 ? "has" : "have") no voice yet.")
        }
        if unknown > 0 {
            parts.append("\(unknown) unknown \(unknown == 1 ? "speaker" : "speakers").")
        }
        return parts.isEmpty ? "All voices known" : parts.joined(separator: " ")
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
            BackLink("Teach voices") { teacher.reset() }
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
                Text(sub(voice)).font(.system(size: 11)).foregroundStyle(person == nil ? Palette.warning : Palette.secondary)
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

    private func sub(_ voice: VoiceTeacher.Voice) -> String {
        if teacher.added.contains(voice.id) {
            return "Added to voice"
        }
        guard let person = voice.personID else {
            return "Who is this?"
        }
        switch library.voiceStrength(of: person) {
        case .none: return "No voice yet"
        case .strong: return "Voice is strong"
        default: return "Voice known"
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
                        Text(voiceLine(person)).font(.system(size: 12)).foregroundStyle(Palette.secondary)
                    }
                    Spacer()
                }
                Text("Keep the parts where only \(person?.name ?? "this person") is talking, clearly. Click a part to hear it.")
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
            Text(person.map { "Not \($0.name)?" } ?? "Pick a person").font(.system(size: 12)).underline()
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

    private func voiceLine(_ person: Person?) -> String {
        guard let person else {
            return "Pick who this is first."
        }
        let samples = library.clips(of: person.id).count
        let count = "\(samples) \(samples == 1 ? "sample" : "samples")"
        switch library.voiceStrength(of: person.id) {
        case .none: return "No voice yet. This will be the first sample."
        case .strong: return "Voice is strong · \(count). More is optional."
        default: return "Voice known · \(count)"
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
                .accessibilityLabel(isKept ? "Kept" : "Left out")
            Button { teacher.togglePlay(part, of: voice) } label: {
                Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(Palette.buttonForeground)
                    .frame(width: 20, height: 20)
                    .background(Palette.buttonBackground, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPlaying ? "Stop" : "Play part")
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("\(TranscriptRenderer.timestamp(part.range.start)) · \(TeachTime.length(part.range.duration))")
                        .font(.system(size: 11)).monospacedDigit().foregroundStyle(Palette.secondary)
                    if let problem = part.problem {
                        Text(problem.title)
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
                Text("\(kept.count) of \(voice.parts.count) parts kept · \(TeachTime.length(seconds))")
                    .font(.system(size: 12, weight: .medium))
                Text(teacher.addError ?? (seconds < VoiceParts.recommended
                    ? "Keep at least 20 s for a reliable voice."
                    : "Parts marked too short, noisy or overlapping start unticked."))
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
                    Text(added ? "Added" : adding ? "Adding…" : person.map { "Add to \($0.name)'s voice" } ?? "Add to voice")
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

enum TeachTime {
    /// "12 s", "1 min 40 s".
    static func length(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return total < 60 ? "\(total) s" : "\(total / 60) min \(total % 60) s"
    }
}
