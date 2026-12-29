import AVFoundation
import Foundation
import Observation
import os
import TactCore
import TactEngineKit

/// People › Teach voices, and learning a voice from a transcript. Teach voices adds only the parts the
/// user keeps. Naming a speaker in a transcript learns their voice from its clear parts, as "Learn voice"
/// there does, and naming the speaker otherwise takes that back.
@MainActor
@Observable
final class VoiceTeacher {
    enum Phase: Equatable {
        case idle
        case analyzing(Double)
        case ready
        case failed(String)
    }

    /// One voice in the recording being taught from.
    struct Voice: Identifiable, Equatable {
        let id: Int
        /// The 2 in "Speaker 2", for a voice without a name.
        let number: Int
        /// "Speaker 2", or the transcript's name for them.
        var label: String
        var personID: UUID?
        var parts: [VoicePart]
        /// The audio file the parts are in.
        var audioPath: String
    }

    private(set) var phase: Phase = .idle
    /// Speakers "Learn voice" is working on, kept here so a menu closed and opened again can't start
    /// a second one.
    private(set) var learning: Set<SpeakerKey> = []
    private(set) var title = ""
    private(set) var subtitle = ""
    private(set) var voices: [Voice] = []
    /// The transcript being taught from; nil for an audio file.
    private(set) var recordingID: UUID?
    var selected: Int?
    /// Voice id -> ids of the parts the user keeps.
    var kept: [Int: Set<Int>] = [:]
    /// Voices added in this session, and what was learned from them.
    private(set) var added: [Int: VoiceClip] = [:]
    /// The voice being added right now.
    private(set) var adding: Int?
    /// Why adding a voice, or moving it to another person, didn't work, by voice.
    private(set) var addErrors: [Int: String] = [:]
    /// (voice, part) playing, if any.
    private(set) var playing: PartID?

    struct PartID: Hashable {
        let voice: Int
        let part: Int
    }

    @ObservationIgnored private let library: Library
    @ObservationIgnored private let engine: any Engine
    /// Holds a copy of the audio file being taught from, removed on reset.
    @ObservationIgnored private let sourcesDirectory: URL
    @ObservationIgnored private var fileCopy: URL?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// A new one on every reset, so a voice still being added then doesn't show up in the next recording.
    @ObservationIgnored private var session = UUID()
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var playStop: Task<Void, Never>?
    /// The last voice to learn by itself in each recording. The next one waits for it.
    @ObservationIgnored private var lessons: [Recording.ID: Task<Void, Never>] = [:]
    @ObservationIgnored private let logger = Logger(subsystem: "Kryptic.Tact", category: "VoiceTeacher")

    init(library: Library, engine: any Engine, sourcesDirectory: URL) {
        self.library = library
        self.engine = engine
        self.sourcesDirectory = sourcesDirectory
    }

    // MARK: Sources

    /// Teach from a transcript: its speakers and lines are already there.
    func start(_ listed: Recording) {
        reset()
        // The list's rows come without their transcripts.
        guard let recording = library.recording(listed.id), let result = recording.result else {
            return
        }
        recordingID = recording.id
        title = recording.title
        // A short voice that was found to be another one's has nothing to teach.
        let heard = result.speakers.filter { $0.joined == nil }
        subtitle = AppLanguage.current.dayAndTime(recording.startedAt)
            + " · " + Self.summary(recording.duration, voices: heard.count)
        let names = library.names
        let label = { (index: Int) -> String in
            guard let speaker = result.speakers.first(where: { $0.index == index }) else {
                return tr("Speaker", "참여자")
            }
            return TranscriptRenderer.label(for: speaker, in: result, names: names, language: .current)
        }
        voices = heard.sorted { $0.talkTime > $1.talkTime }.map { speaker in
            let track = result.segments.first { $0.speaker == speaker.index }?.track ?? .mic
            return Voice(
                id: speaker.index,
                number: TranscriptRenderer.number(of: speaker, in: result, names: names),
                label: label(speaker.index),
                personID: speaker.personID.flatMap { library.person($0) }?.id,
                parts: VoiceParts.parts(of: speaker.index, in: result, label: label),
                audioPath: track == .system ? recording.systemURL.path : recording.micURL.path
            )
        }
        keepClearParts()
        // Already learned from this transcript, here or with Learn voice: learning it again would only
        // add the same parts a second time.
        for voice in voices {
            if let person = voice.personID, let clip = library.clips(of: person).last(where: { $0.recordingID == recording.id }) {
                added[voice.id] = clip
            }
        }
        selected = voices.first?.id
        phase = .ready
    }

    /// "18 min · 4 voices"
    private static func summary(_ seconds: Double, voices: Int) -> String {
        AppLanguage.current.length(seconds) + " · " + tr(voices == 1 ? "1 voice" : "\(voices) voices", "목소리 \(voices)개")
    }

    /// Teach from any audio file: Tact splits it by voice first.
    func analyze(_ url: URL) {
        reset()
        title = url.deletingPathExtension().lastPathComponent
        phase = .analyzing(0)
        task = Task {
            do {
                // The helper only reads from Application Support, so copy the file there first.
                try FileManager.default.createDirectory(at: sourcesDirectory, withIntermediateDirectories: true)
                let copy = sourcesDirectory.appendingPathComponent("\(UUID().uuidString).\(url.pathExtension)")
                let duration = try await FileCopy.copy(url, to: copy)
                guard !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: copy)
                    return
                }
                fileCopy = copy
                let result = try await engine.run(.diarizeClip(ClipJob(path: copy.path))) { progress in
                    Task { @MainActor in
                        if case .analyzing = self.phase {
                            self.phase = .analyzing(progress.fraction)
                        }
                    }
                }
                guard case .clip(let clip) = result else {
                    throw EngineError.failed("Unexpected engine result.")
                }
                try Task.checkCancellation()
                subtitle = tr("Audio file", "오디오 파일") + " · " + Self.summary(duration, voices: clip.speakers.count)
                voices = clip.speakers.enumerated().map { position, speaker in
                    Voice(id: speaker.index, number: position + 1, label: TranscriptRenderer.unknown(position + 1, .current), personID: nil,
                          parts: VoiceParts.parts(of: speaker), audioPath: copy.path)
                }
                keepClearParts()
                selected = voices.first?.id
                phase = .ready
            } catch {
                // Closed while analyzing: reset already cleared the screen.
                if !Task.isCancelled {
                    phase = .failed(error.localizedDescription)
                }
            }
        }
    }

    /// A few of the longest clear parts start ticked; too short, noisy or overlapping ones never do.
    private func keepClearParts() {
        kept = Dictionary(uniqueKeysWithValues: voices.map { voice in
            (voice.id, VoiceParts.pick(voice.parts))
        })
    }

    // MARK: Choosing

    func setPerson(_ person: UUID, for voice: Int) {
        guard let position = voices.firstIndex(where: { $0.id == voice }) else {
            return
        }
        voices[position].personID = person
        voices[position].label = library.person(person)?.name ?? voices[position].label
        // Added to the wrong person: what was learned goes along to the right one.
        if var clip = added[voice], clip.personID != person {
            clip.personID = person
            do {
                try library.update(clip)
                added[voice] = clip
            } catch {
                addErrors[voice] = error.localizedDescription
            }
        }
    }

    func toggle(_ part: Int, of voice: Int) {
        if kept[voice, default: []].contains(part) {
            kept[voice]?.remove(part)
        } else {
            kept[voice, default: []].insert(part)
        }
    }

    func keptParts(of voice: Voice) -> [VoicePart] {
        let ids = kept[voice.id] ?? []
        return voice.parts.filter { ids.contains($0.id) }
    }

    // MARK: Listening

    /// Plays one part from start to end. Pressing it again, or another part, stops it.
    func togglePlay(_ part: VoicePart, of voice: Voice) {
        let id = PartID(voice: voice.id, part: part.id)
        let wasPlaying = playing == id
        stopPlaying()
        guard !wasPlaying else {
            return
        }
        // Shown at once. The sound follows when the output device is ready.
        playing = id
        let file = URL(fileURLWithPath: voice.audioPath)
        let range = part.range
        playStop = Task { [weak self] in
            let start = Task.detached(priority: .userInitiated) { Self.sound(of: file, from: range.start) }
            // A stop, or another part picked, reaches it while it starts.
            let sound = await withTaskCancellationHandler {
                await start.value
            } onCancel: {
                start.cancel()
            }
            guard !Task.isCancelled else {
                sound?.player.stop()
                return
            }
            if let sound {
                self?.player = sound.player
                try? await Task.sleep(for: .seconds(range.duration))
            }
            guard !Task.isCancelled else {
                return
            }
            self?.stopPlaying()
        }
    }

    /// A player that plays. Safe to hand over: whoever started it is done with it, and from then on only the
    /// main actor uses it.
    private struct Sound: @unchecked Sendable {
        let player: AVAudioPlayer
    }

    /// Starts a file at a place in it. Called away from the main actor: the output device takes a moment to
    /// start, and nothing on screen would move in that time. Nil when nothing plays: the file can't be read,
    /// the device doesn't start, or the task was cancelled in the meantime.
    private nonisolated static func sound(of file: URL, from start: Double) -> Sound? {
        guard let player = try? AVAudioPlayer(contentsOf: file), !Task.isCancelled else {
            return nil
        }
        player.currentTime = start
        guard player.play(), !Task.isCancelled else {
            player.stop()
            return nil
        }
        return Sound(player: player)
    }

    func stopPlaying() {
        playStop?.cancel()
        playStop = nil
        player?.stop()
        player = nil
        playing = nil
    }

    // MARK: Adding

    /// Learns from the kept parts and adds them to the person's voice as one sample.
    func add(_ voice: Voice) {
        guard canAdd(voice), adding == nil else {
            return
        }
        let session = session
        Task { await addNow(voice, session: session) }
    }

    /// "Learn all": every voice that still needs it, one after another.
    func addAll() {
        guard adding == nil else {
            return
        }
        let ids = voices.filter(needsLearning).map(\.id)
        let session = session
        Task {
            for id in ids {
                guard session == self.session, let voice = voices.first(where: { $0.id == id }), canAdd(voice) else {
                    continue
                }
                await addNow(voice, session: session)
            }
        }
    }

    /// Someone picked, something kept, and not added yet here.
    func canAdd(_ voice: Voice) -> Bool {
        voice.personID != nil && added[voice.id] == nil && !(kept[voice.id] ?? []).isEmpty
    }

    /// Can be added, and the person's voice isn't strong yet: what "Learn all" takes.
    func needsLearning(_ voice: Voice) -> Bool {
        guard canAdd(voice), let person = voice.personID else {
            return false
        }
        return library.voiceStrength(of: person) != .strong
    }

    private func addNow(_ voice: Voice, session: UUID) async {
        guard let person = voice.personID else {
            return
        }
        let parts = keptParts(of: voice)
        adding = voice.id
        addErrors[voice.id] = nil
        stopPlaying()
        var problem: String?
        var clip: VoiceClip?
        do {
            let heard = try await listen(to: parts, audioPath: voice.audioPath, person: person, source: title, recordingID: recordingID)
            try library.save(heard)
            clip = heard
        } catch {
            logger.error("Adding a voice failed: \(error.localizedDescription, privacy: .public)")
            problem = error.localizedDescription
        }
        guard session == self.session else {
            return
        }
        adding = nil
        addErrors[voice.id] = problem
        added[voice.id] = clip
    }

    struct SpeakerKey: Hashable {
        let recording: UUID
        let speaker: Int
    }

    func isLearning(_ recording: UUID, speaker: Int) -> Bool {
        learning.contains(SpeakerKey(recording: recording, speaker: speaker))
    }

    enum LearnOutcome {
        case learned
        /// Too little clear speech to learn from.
        case unclear
    }

    /// The user just said who a speaker of a transcript is, or that it is nobody they know. What was
    /// learned from it for the person it was before goes, and the new one's voice is learned, both without
    /// a word: "Learn voice" in the menu says whether it was.
    func named(_ speaker: Int, in recording: Recording.ID, insteadOf old: Person.ID?) {
        if let old, let result = library.recording(recording)?.result, !result.speakers.contains(where: { $0.personID == old }) {
            try? library.forgetVoice(of: old, from: recording)
        }
        let before = lessons[recording]
        lessons[recording] = Task {
            await before?.value
            await learnByItself(speaker, in: recording)
        }
    }

    /// Learns the voice of whoever the speaker is by now: they may have been named again while this waited.
    /// Only the voices the user named count: one that Tact found itself could teach a voice to the wrong person.
    private func learnByItself(_ speaker: Int, in id: Recording.ID) async {
        guard let recording = library.recording(id), let result = recording.result, let group = result.group(of: speaker),
              let person = group.personID, !library.learnedVoice(of: person, from: id) else {
            return
        }
        guard let voice = clearest(among: group.voices.filter { $0.named == true }, in: result),
              canLearn(from: recording, speaker: voice) else {
            return
        }
        _ = try? await learnAll(from: recording, speaker: voice, person: person)
    }

    /// "Learn voice" in a transcript: all of the speaker's clear parts, at once. Throws a
    /// `CancellationError` when it is being learned already, or was named otherwise meanwhile.
    func learnAll(from recording: Recording, speaker index: Int, person: UUID) async throws -> LearnOutcome {
        let key = SpeakerKey(recording: recording.id, speaker: index)
        guard learning.insert(key).inserted else {
            throw CancellationError()
        }
        defer { learning.remove(key) }
        guard let result = (library.recording(recording.id) ?? recording).result, !recording.audioDeleted else {
            return .unclear
        }
        let names = library.names
        let parts = VoiceParts.parts(of: index, in: result) { other in
            guard let speaker = result.speakers.first(where: { $0.index == other }) else {
                return tr("someone", "다른 사람")
            }
            return TranscriptRenderer.label(for: speaker, in: result, names: names, language: .current)
        }
        .filter(\.isClear)
        guard VoiceParts.seconds(parts) >= VoiceParts.minimumToLearn else {
            return .unclear
        }
        let track = result.segments.first { $0.speaker == index }?.track ?? .mic
        let path = track == .system ? recording.systemURL.path : recording.micURL.path
        let clip = try await listen(to: parts, audioPath: path, person: person, source: recording.title, recordingID: recording.id)
        guard library.recording(recording.id)?.result?.group(of: index)?.personID == person else {
            // Someone else by now. Learning them was refused while this ran, so it gets its turn here.
            named(index, in: recording.id, insteadOf: nil)
            throw CancellationError()
        }
        try library.save(clip)
        return .learned
    }

    /// Which of a speaker's voices "Learn voice" takes: the one with the most clear speech.
    func clearest(of group: SpeakerGroup, in result: MeetingResult) -> Int {
        clearest(among: group.voices, in: result) ?? group.main.index
    }

    private func clearest(among voices: [Speaker], in result: MeetingResult) -> Int? {
        guard voices.count > 1 else {
            return voices.first?.index
        }
        let seconds = voices.map { voice in
            (index: voice.index, clear: VoiceParts.seconds(VoiceParts.parts(of: voice.index, in: result) { _ in "" }.filter(\.isClear)))
        }
        return seconds.max { $0.clear < $1.clear }?.index
    }

    /// Whether "Learn voice" has anything to learn from for this speaker.
    func canLearn(from recording: Recording, speaker index: Int) -> Bool {
        guard let result = recording.result, !recording.audioDeleted else {
            return false
        }
        let parts = VoiceParts.parts(of: index, in: result) { _ in tr("someone", "다른 사람") }.filter(\.isClear)
        return VoiceParts.seconds(parts) >= VoiceParts.minimumToLearn
    }

    /// What the engine hears in the parts, as a sample of the person's voice. It isn't saved yet: whoever
    /// asked looks first whether it is still wanted.
    private func listen(
        to parts: [VoicePart],
        audioPath: String,
        person: UUID,
        source: String,
        recordingID: UUID?
    ) async throws -> VoiceClip {
        let result = try await engine.run(.embedParts(PartsJob(path: audioPath, parts: parts.map(\.range)))) { _ in }
        guard case .voice(let voice) = result else {
            throw EngineError.failed("Unexpected engine result.")
        }
        return VoiceClip(
            personID: person,
            source: source,
            duration: voice.seconds,
            embedding: voice.embedding,
            embeddingModelID: voice.embeddingModelID,
            parts: parts.count,
            recordingID: recordingID
        )
    }

    /// Clears the screen and removes the working copy of an audio file.
    func reset() {
        stopPlaying()
        task?.cancel()
        task = nil
        if let fileCopy {
            try? FileManager.default.removeItem(at: fileCopy)
        }
        fileCopy = nil
        phase = .idle
        title = ""
        subtitle = ""
        voices = []
        recordingID = nil
        selected = nil
        kept = [:]
        added = [:]
        adding = nil
        addErrors = [:]
        session = UUID()
    }
}
