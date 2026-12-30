import Foundation
import Observation
import TactEngineKit

/// One page on which voices are taught from parts the user picks, and how far it got. People has one for an
/// audio file, and a note one for its own speakers: neither knows of the other.
@MainActor
@Observable
public final class TeachingSession: Identifiable {
    public enum Phase: Equatable, Sendable {
        case idle
        case analyzing(Double)
        case ready
        case failed(String)
    }

    /// One speaker of the recording being taught from.
    public struct Voice: Identifiable, Equatable, Sendable {
        public let id: Int
        /// The 2 in "Speaker 2", for a voice without a name.
        public let number: Int
        /// "Speaker 2", or the transcript's name for them.
        public internal(set) var label: String
        public internal(set) var personID: UUID?
        public let parts: [VoicePart]
        /// The audio file the parts are in.
        public let audioPath: String
        /// The voice of theirs that the parts are of, and all of them.
        let speaker: Int
        let speakers: [Int]
    }

    /// A voice being added, and whose it is by now. It outlasts the page.
    private final class Addition {
        let voice: Int
        var person: Person.ID

        init(voice: Int, person: Person.ID) {
            self.voice = voice
            self.person = person
        }
    }

    /// Tells what plays on this page from what plays elsewhere.
    public let id = UUID()
    public private(set) var phase: Phase = .idle
    /// What is taught from: while a file is split by voice, and if that fails, only its name.
    public private(set) var subtitle = ""
    public private(set) var voices: [Voice] = []
    /// Voice id -> ids of the parts the user keeps.
    public private(set) var kept: [Int: Set<Int>] = [:]
    /// The voice being added right now.
    public private(set) var adding: Int?
    /// Why adding a voice, or moving it to another person, didn't work, by voice.
    public private(set) var errors: [Int: String] = [:]
    /// The recording's title, or the audio file's name.
    private var title = ""
    /// The transcript being taught from; nil for an audio file.
    private var recordingID: Recording.ID?
    /// What was learned here from an audio file, by voice. What was from a transcript is found in the library.
    private var added: [Int: VoiceClip] = [:]

    @ObservationIgnored private let teacher: VoiceTeacher
    /// A copy of the audio file being taught from, removed on reset.
    @ObservationIgnored private var fileCopy: URL?
    /// Splitting a file by voice.
    @ObservationIgnored private(set) var analyzing: Task<Void, Never>?
    /// A new one on every reset, so a voice still being added then doesn't show up in the next recording.
    @ObservationIgnored private var run = UUID()
    @ObservationIgnored private var addition: Addition?

    private var library: Library { teacher.library }
    private var language: AppLanguage { teacher.language }

    public init(teacher: VoiceTeacher) {
        self.teacher = teacher
    }

    // MARK: Sources

    /// Teach from a transcript: its speakers and lines are already there.
    public func start(_ listed: Recording) {
        reset()
        // The list's rows come without their transcripts.
        guard let recording = library.recording(listed.id), let result = recording.result else {
            return
        }
        recordingID = recording.id
        title = recording.title
        voices = voices(of: recording, result: result)
        subtitle = language.dayAndTime(recording.startedAt) + " · " + summary(recording.duration)
        keepClearParts()
        phase = .ready
    }

    /// A transcript's speakers as over its text, most talk first. Of someone heard as several voices, the
    /// clearest one is taught from, as "Learn voice" does.
    private func voices(of recording: Recording, result: MeetingResult) -> [Voice] {
        let names = library.names
        return teacher.lessons(in: recording, result: result).map { lesson in
            let main = lesson.group.main
            return Voice(
                id: main.index,
                number: TranscriptRenderer.number(of: main, in: result, names: names),
                label: TranscriptRenderer.label(for: main, in: result, names: names, language: language),
                personID: main.personID.flatMap(library.person)?.id,
                parts: teacher.parts(of: lesson.speaker, in: result),
                audioPath: teacher.audioPath(of: lesson.speaker, in: recording, result: result),
                speaker: lesson.speaker,
                speakers: lesson.group.voices.map(\.index)
            )
        }
    }

    /// "18 min · 4 voices"
    private func summary(_ seconds: Double) -> String {
        let count = voices.count
        return language.length(seconds) + " · " + language.pick(count == 1 ? "1 voice" : "\(count) voices", "\(count)명")
    }

    /// Teach from any audio file: Tact splits it by voice first.
    public func analyze(_ url: URL) {
        reset()
        title = url.deletingPathExtension().lastPathComponent
        subtitle = title
        phase = .analyzing(0)
        let run = run
        analyzing = Task {
            do {
                try FileManager.default.createDirectory(at: teacher.sourcesDirectory, withIntermediateDirectories: true)
                let copy = teacher.sourcesDirectory.appendingPathComponent("\(UUID().uuidString).\(url.pathExtension)")
                let duration = try await teacher.copyAudio(url, copy)
                guard !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: copy)
                    return
                }
                fileCopy = copy
                let result = try await teacher.engine.run(.diarizeClip(ClipJob(path: copy.path))) { progress in
                    Task { @MainActor in
                        // Not of a file that was let go of meanwhile.
                        if run == self.run, case .analyzing = self.phase {
                            self.phase = .analyzing(progress.fraction)
                        }
                    }
                }
                guard case .clip(let clip) = result else {
                    throw EngineError.failed("Unexpected engine result.")
                }
                try Task.checkCancellation()
                voices = clip.speakers.enumerated().map { position, speaker in
                    Voice(id: speaker.index, number: position + 1, label: TranscriptRenderer.unknown(position + 1, language), personID: nil,
                          parts: VoiceParts.parts(of: speaker), audioPath: copy.path, speaker: speaker.index, speakers: [speaker.index])
                }
                subtitle = title + " · " + summary(duration)
                keepClearParts()
                phase = .ready
            } catch {
                // Closed while analyzing: reset already cleared the page.
                if !Task.isCancelled {
                    phase = .failed(error.localizedDescription)
                }
            }
        }
    }

    /// Clears the page and removes the working copy of an audio file.
    public func reset() {
        analyzing?.cancel()
        analyzing = nil
        if let fileCopy {
            try? FileManager.default.removeItem(at: fileCopy)
        }
        fileCopy = nil
        phase = .idle
        title = ""
        subtitle = ""
        voices = []
        recordingID = nil
        kept = [:]
        added = [:]
        adding = nil
        addition = nil
        errors = [:]
        run = UUID()
    }

    // MARK: Choosing

    /// A few of the longest clear parts start ticked; too short, noisy or overlapping ones never do.
    private func keepClearParts() {
        kept = Dictionary(uniqueKeysWithValues: voices.map { ($0.id, VoiceParts.pick($0.parts)) })
    }

    public func toggle(_ part: Int, of voice: Int) {
        kept[voice, default: []].formSymmetricDifference([part])
    }

    /// The parts of a voice the user keeps, and the others.
    public func parts(of voice: Voice) -> (kept: [VoicePart], others: [VoicePart]) {
        VoiceParts.split(voice.parts, keeping: kept[voice.id] ?? [])
    }

    /// Says who a voice is. A speaker of a transcript is named there first. Added to the wrong person: what was
    /// learned goes along to the right one.
    public func setPerson(_ person: Person.ID, for voice: Int) {
        guard let position = voices.firstIndex(where: { $0.id == voice }) else {
            return
        }
        errors[voice] = nil
        do {
            if let recordingID {
                let old = voices[position].personID
                follow(recordingID)
                if let old, old != person {
                    try move(from: old, to: person, in: recordingID)
                }
            } else {
                voices[position].personID = person
                voices[position].label = library.person(person)?.name ?? voices[position].label
                if let addition, addition.voice == voice {
                    addition.person = person
                }
                if var clip = added[voice], clip.personID != person {
                    clip.personID = person
                    try library.update(clip)
                    added[voice] = clip
                }
            }
        } catch {
            errors[voice] = error.localizedDescription
        }
    }

    /// Takes along what was learned from a transcript for someone who isn't in it any more.
    private func move(from old: Person.ID, to person: Person.ID, in recording: Recording.ID) throws {
        guard library.recording(recording)?.result?.speakers.contains(where: { $0.personID == old }) == false else {
            return
        }
        guard !library.learnedVoice(of: person, from: recording) else {
            try library.forgetVoice(of: old, from: recording)
            return
        }
        for var clip in library.clips(of: old) where clip.recordingID == recording {
            clip.personID = person
            try library.update(clip)
        }
    }

    /// The transcript's speakers as they are by now: two named as the same person are one. What was ticked for
    /// a voice stays.
    private func follow(_ id: Recording.ID) {
        guard let recording = library.recording(id), let result = recording.result else {
            return
        }
        var ticked: [Int: Set<Int>] = [:]
        for voice in voices {
            ticked[voice.speaker] = kept[voice.id]
        }
        voices = voices(of: recording, result: result)
        kept = Dictionary(uniqueKeysWithValues: voices.map { ($0.id, ticked[$0.speaker] ?? VoiceParts.pick($0.parts)) })
    }

    // MARK: Adding

    /// Its voice was learned from this recording.
    public func isLearned(_ voice: Voice) -> Bool {
        guard let recordingID else {
            return added[voice.id] != nil
        }
        return voice.personID.map { library.learnedVoice(of: $0, from: recordingID) } ?? false
    }

    /// It is being learned: here, or since it was asked for in the note.
    public func isLearning(_ voice: Voice) -> Bool {
        adding == voice.id || recordingID.map { teacher.isLearning(voice.speakers, in: $0) } ?? false
    }

    /// Someone picked, something kept, and not learned yet.
    public func canAdd(_ voice: Voice) -> Bool {
        voice.personID != nil && !isLearned(voice) && !isLearning(voice) && !(kept[voice.id] ?? []).isEmpty
    }

    /// Can be added, enough is ticked, and the person's voice isn't strong yet: what "Learn all" takes, here as in
    /// the note. With less ticked, it is still learned when asked for by itself.
    public func needsLearning(_ voice: Voice) -> Bool {
        guard canAdd(voice), let person = voice.personID,
              VoiceParts.seconds(parts(of: voice).kept) >= VoiceParts.minimumToLearn else {
            return false
        }
        return library.voiceStrength(of: person) != .strong
    }

    /// The first voice left to learn after another, from the top again when there is none below it.
    public func nextToLearn(after voice: Int? = nil) -> Int? {
        let position = voices.firstIndex { $0.id == voice }.map { $0 + 1 } ?? 0
        return (voices[position...] + voices[..<position]).first(where: needsLearning)?.id
    }

    /// Learns from the kept parts and adds them to the person's voice as one sample.
    @discardableResult
    public func add(_ voice: Voice) -> Task<Void, Never>? {
        add([voice.id])
    }

    /// "Learn all": every voice that still needs it, one after another.
    @discardableResult
    public func addAll() -> Task<Void, Never>? {
        add(voices.filter(needsLearning).map(\.id))
    }

    private func add(_ ids: [Int]) -> Task<Void, Never>? {
        guard adding == nil else {
            return nil
        }
        let run = run
        return Task {
            for id in ids {
                guard run == self.run, let voice = voices.first(where: { $0.id == id }), canAdd(voice) else {
                    continue
                }
                await addNow(voice, run: run)
            }
        }
    }

    private func addNow(_ voice: Voice, run: UUID) async {
        guard let person = voice.personID else {
            return
        }
        let recording = recordingID
        if let recording, !teacher.begin(voice.speaker, in: recording) {
            return
        }
        defer {
            if let recording {
                teacher.end(voice.speaker, in: recording)
            }
        }
        let addition = Addition(voice: voice.id, person: person)
        self.addition = addition
        adding = voice.id
        errors[voice.id] = nil
        var problem: String?
        var clip: VoiceClip?
        do {
            var heard = try await teacher.listen(to: parts(of: voice).kept, audioPath: voice.audioPath, person: person,
                                                 source: title, recordingID: recording)
            // Whose it is by now: the name may have been put right meanwhile, also if the page is closed since.
            let now = if let recording {
                teacher.person(of: voice.speaker, in: recording)
            } else {
                addition.person
            }
            if let now, recording.map({ !library.learnedVoice(of: now, from: $0) }) ?? true {
                heard.personID = now
                try library.save(heard)
                clip = heard
            }
        } catch {
            teacher.logger.error("Adding a voice failed: \(error.localizedDescription, privacy: .public)")
            problem = error.localizedDescription
        }
        guard run == self.run else {
            return
        }
        adding = nil
        self.addition = nil
        errors[voice.id] = problem
        added[voice.id] = clip
    }
}
