import Foundation
import Observation
import os
import TactEngineKit

/// Learns people's voices from transcripts. Naming a speaker there learns their voice from its clear parts, as
/// "Learn voice" does, and naming the speaker otherwise takes that back. It knows what is being learned and
/// what went wrong wherever that was asked for, so everything that shows it says the same. A page on which
/// parts are picked by hand has a `TeachingSession` of its own.
@MainActor
@Observable
public final class VoiceTeacher {
    private struct SpeakerKey: Hashable {
        let recording: Recording.ID
        let speaker: Int
    }

    private struct TroubleKey: Hashable {
        let recording: Recording.ID
        let person: Person.ID
    }

    /// Why the last try failed, and how much clear speech there was then: other lines may do better. That is
    /// enough to tell them by, and the lines themselves would keep a whole transcript in memory.
    private struct Trouble {
        let kind: LessonState.Trouble
        let speech: ClearSpeech
    }

    enum LearnOutcome {
        case learned
        /// Too little clear speech to learn from.
        case unclear
    }

    /// Voices being learned, kept here so a menu closed and opened again can't start a second time.
    private var learning: Set<SpeakerKey> = []
    /// Voices that wait for others of their transcript. One can wait twice, named again meanwhile.
    private var waiting: [UUID: SpeakerKey] = [:]
    private var troubles: [TroubleKey: Trouble] = [:]

    @ObservationIgnored let library: Library
    @ObservationIgnored let engine: any Engine
    /// Holds copies of the audio files being taught from: the helper only reads from Application Support.
    @ObservationIgnored let sourcesDirectory: URL
    /// Copies an audio file and tells its length in seconds.
    @ObservationIgnored let copyAudio: @Sendable (_ from: URL, _ to: URL) async throws -> Double
    @ObservationIgnored private let currentLanguage: @MainActor () -> AppLanguage
    /// The last lessons of each recording, until they are over. The next one waits for them.
    @ObservationIgnored private(set) var lessons: [Recording.ID: (turn: UUID, task: Task<Void, Never>)] = [:]
    /// The clear speech of the lines last asked about: the page over a transcript asks each time it is drawn.
    @ObservationIgnored private var measured: (segments: [Segment], speech: ClearSpeech)?
    @ObservationIgnored let logger = Logger(subsystem: "Kryptic.Tact", category: "VoiceTeacher")

    public init(library: Library, engine: any Engine, sourcesDirectory: URL,
                language: @escaping @MainActor () -> AppLanguage,
                copyAudio: @escaping @Sendable (_ from: URL, _ to: URL) async throws -> Double) {
        self.library = library
        self.engine = engine
        self.sourcesDirectory = sourcesDirectory
        self.copyAudio = copyAudio
        currentLanguage = language
    }

    var language: AppLanguage { currentLanguage() }

    // MARK: What is left to learn

    /// Everyone in a transcript, in the order of the people over it, and how far learning their voice is.
    public func lessons(in recording: Recording, result: MeetingResult) -> [Lesson] {
        result.groups.map { lesson(of: $0, in: recording, result: result) }
    }

    public func lesson(of group: SpeakerGroup, in recording: Recording, result: MeetingResult) -> Lesson {
        let speech = speech(in: result)
        let speaker = speech.clearest(among: group.voices)?.index ?? group.main.index
        let person = group.personID.flatMap(library.person)?.id
        let state = LessonState(
            isNamed: person != nil,
            isLearnedHere: person.map { library.learnedVoice(of: $0, from: recording.id) } ?? false,
            isLearning: isLearning(group.voices.map(\.index), in: recording.id),
            isStrong: person.map { library.voiceStrength(of: $0) == .strong } ?? false,
            hasEnough: !recording.audioDeleted && speech.isEnough(of: speaker),
            trouble: person.flatMap { trouble(with: $0, in: recording.id, result: result) }
        )
        return Lesson(group: group, speaker: speaker, state: state)
    }

    /// Whether one of these voices is being learned, or waits for it.
    func isLearning(_ speakers: [Int], in recording: Recording.ID) -> Bool {
        let keys = Set(speakers.map { SpeakerKey(recording: recording, speaker: $0) })
        return !keys.isDisjoint(with: learning) || waiting.values.contains(where: keys.contains)
    }

    private func trouble(with person: Person.ID, in recording: Recording.ID, result: MeetingResult) -> LessonState.Trouble? {
        guard let trouble = troubles[TroubleKey(recording: recording, person: person)], trouble.speech == speech(in: result) else {
            return nil
        }
        return trouble.kind
    }

    /// Lets go of the transcript measured last, once no page shows it.
    public func dropMeasured() {
        measured = nil
    }

    private func speech(in result: MeetingResult) -> ClearSpeech {
        if let measured, measured.segments == result.segments {
            return measured.speech
        }
        let speech = ClearSpeech(result.segments)
        measured = (result.segments, speech)
        return speech
    }

    // MARK: Hearing a voice

    /// A speaker's lines as parts, which say who else talks over them.
    func parts(of speaker: Int, in result: MeetingResult) -> [VoicePart] {
        let names = library.names
        return VoiceParts.parts(of: speaker, in: result) { other in
            guard let speaker = result.speakers.first(where: { $0.index == other }) else {
                return language.pick("someone", "다른 사람")
            }
            return TranscriptRenderer.label(for: speaker, in: result, names: names, language: language)
        }
    }

    /// The best part to hear whose voice it is: the longest clear one, or the longest when none is.
    public func sample(of lesson: Lesson, in result: MeetingResult) -> VoicePart? {
        let parts = parts(of: lesson.speaker, in: result)
        let clear = parts.filter(\.isClear)
        return (clear.isEmpty ? parts : clear).max { $0.range.duration < $1.range.duration }
    }

    /// The audio file a speaker is heard in.
    public func audioPath(of speaker: Int, in recording: Recording, result: MeetingResult) -> String {
        let track = result.segments.first { $0.speaker == speaker }?.track ?? .mic
        return track == .system ? recording.systemURL.path : recording.micURL.path
    }

    // MARK: Learning

    /// The user just said who a speaker of a transcript is, or that it is nobody they know. What was
    /// learned from it for the person it was before goes, and the new one's voice is learned by itself.
    public func named(_ speaker: Int, in recording: Recording.ID, insteadOf old: Person.ID?) {
        if let old {
            try? takeBack(old, from: recording, for: person(of: speaker, in: recording))
        }
        // Shown as being learned from this moment, also while it waits.
        let turn = UUID()
        if let next = lessonByItself(speaker, in: recording) {
            waiting[turn] = SpeakerKey(recording: recording, speaker: next.speaker)
        }
        afterLessons(of: recording) {
            await self.learnByItself(speaker, in: recording)
            self.waiting[turn] = nil
        }
    }

    /// Some lines of a transcript went from this person to someone else. If those were all they had, what was
    /// learned from it for them was someone else's voice.
    public func linesTaken(from old: Person.ID, in recording: Recording.ID) {
        try? takeBack(old, from: recording, for: nil)
    }

    /// Takes back what was learned from a transcript for someone who isn't in it any more. With the audio gone it
    /// can't be learned again: it goes to the person who is there instead, or stays when that is nobody.
    private func takeBack(_ old: Person.ID, from id: Recording.ID, for new: Person.ID?) throws {
        guard let recording = library.recording(id), let result = recording.result,
              !result.speakers.contains(where: { $0.personID == old }) else {
            return
        }
        if !recording.audioDeleted {
            try library.forgetVoice(of: old, from: id)
        } else if let new {
            try handOver(old, to: new, in: id)
        }
    }

    /// Gives what was learned from a transcript for one person to another. One sample of a note is enough.
    func handOver(_ old: Person.ID, to new: Person.ID, in recording: Recording.ID) throws {
        guard !library.learnedVoice(of: new, from: recording) else {
            try library.forgetVoice(of: old, from: recording)
            return
        }
        for var clip in library.clips(of: old) where clip.recordingID == recording {
            clip.personID = new
            try library.update(clip)
        }
    }

    /// The voices of a speaker were taken apart. What was learned for the person may be one of the others, so it
    /// is learned again from the voice that kept the name.
    public func wasSplit(_ group: SpeakerGroup, in id: Recording.ID) {
        guard let person = group.personID, library.recording(id)?.audioDeleted == false,
              self.person(of: group.main.index, in: id) == person, library.learnedVoice(of: person, from: id) else {
            return
        }
        try? library.forgetVoice(of: person, from: id)
        learn(group.main.index, in: id, as: person)
    }

    /// "Learn all": every voice that is left, one after another. One that fails doesn't keep the rest.
    public func learnEveryone(in id: Recording.ID) {
        guard let recording = library.recording(id), let result = recording.result else {
            return
        }
        learn(lessons(in: recording, result: result).filter(\.state.isLeft).compactMap { lesson in
            lesson.group.personID.map { (lesson.speaker, $0) }
        }, in: id)
    }

    /// "Learn voice" for one speaker. What came of it is in their lesson.
    public func learn(_ speaker: Int, in recording: Recording.ID, as person: Person.ID) {
        if !isLearning([speaker], in: recording) {
            learn([(speaker, person)], in: recording)
        }
    }

    /// One after another, also when asked for one by one: each reads the whole audio file. All of them are
    /// shown as being learned from this moment.
    private func learn(_ voices: [(speaker: Int, person: Person.ID)], in id: Recording.ID) {
        let turns = voices.map { (id: UUID(), voice: $0) }
        for turn in turns {
            waiting[turn.id] = SpeakerKey(recording: id, speaker: turn.voice.speaker)
        }
        afterLessons(of: id) {
            for turn in turns {
                let (speaker, person) = turn.voice
                // Named otherwise while it waited: whoever it is now has a lesson of their own.
                if let recording = self.library.recording(id), self.person(of: speaker, in: id) == person,
                   !self.library.learnedVoice(of: person, from: id) {
                    await self.learnNow(speaker, from: recording, as: person)
                }
                self.waiting[turn.id] = nil
            }
        }
    }

    private func learnNow(_ speaker: Int, from recording: Recording, as person: Person.ID) async {
        let speech = recording.result.map(speech) ?? ClearSpeech([])
        let key = TroubleKey(recording: recording.id, person: person)
        do {
            let outcome = try await learnAll(from: recording, speaker: speaker, person: person)
            troubles[key] = outcome == .unclear ? Trouble(kind: .unclear, speech: speech) : nil
        } catch is CancellationError {
            // Already learning from this speaker, or it is someone else by now.
        } catch {
            logger.error("Learning a voice failed: \(error.localizedDescription, privacy: .public)")
            // What the engine says of the audio stays true. Anything else may go better another time.
            let unclear = switch error as? EngineError {
            case .noSpeech, .unclearVoice, .unreadableAudio: true
            case .failed, .permanent, .crashed, .cancelled, nil: false
            }
            troubles[key] = Trouble(kind: unclear ? .unclear : .failed, speech: speech)
        }
    }

    /// Until what was asked for so far in a transcript is learned. For tests.
    func finishLessons(of recording: Recording.ID) async {
        await lessons[recording]?.task.value
    }

    private func afterLessons(of recording: Recording.ID, _ learn: @escaping @MainActor () async -> Void) {
        let before = lessons[recording]?.task
        let turn = UUID()
        let task = Task {
            await before?.value
            await learn()
            // Unless others wait for this one by now.
            if self.lessons[recording]?.turn == turn {
                self.lessons[recording] = nil
            }
        }
        lessons[recording] = (turn, task)
    }

    /// Learns the voice of whoever the speaker is by now: they may have been named again while this waited.
    private func learnByItself(_ speaker: Int, in id: Recording.ID) async {
        if let recording = library.recording(id), let lesson = lessonByItself(speaker, in: id) {
            await learnNow(lesson.speaker, from: recording, as: lesson.person)
        }
    }

    /// What naming a speaker teaches, if anything. Only the voices the user named count: one that Tact found
    /// itself could teach a voice to the wrong person.
    private func lessonByItself(_ speaker: Int, in id: Recording.ID) -> (speaker: Int, person: Person.ID)? {
        guard let recording = library.recording(id), !recording.audioDeleted, let result = recording.result,
              let group = result.group(of: speaker), let person = group.personID, !library.learnedVoice(of: person, from: id) else {
            return nil
        }
        let speech = speech(in: result)
        guard let voice = speech.clearest(among: group.voices.filter { $0.named == true })?.index, speech.isEnough(of: voice) else {
            return nil
        }
        return (voice, person)
    }

    /// All of a speaker's clear parts, at once. Throws a `CancellationError` when it is being learned already,
    /// or was named otherwise meanwhile.
    private func learnAll(from recording: Recording, speaker index: Int, person: UUID) async throws -> LearnOutcome {
        guard begin(index, in: recording.id) else {
            throw CancellationError()
        }
        defer { end(index, in: recording.id) }
        guard let result = (library.recording(recording.id) ?? recording).result, !recording.audioDeleted else {
            return .unclear
        }
        let parts = parts(of: index, in: result).filter(\.isClear)
        guard VoiceParts.seconds(parts) >= VoiceParts.minimumToLearn else {
            return .unclear
        }
        let path = audioPath(of: index, in: recording, result: result)
        let clip = try await listen(to: parts, audioPath: path, person: person, source: recording.title, recordingID: recording.id)
        guard self.person(of: index, in: recording.id) == person else {
            // Someone else by now. Learning them was refused while this ran, so it gets its turn here.
            named(index, in: recording.id, insteadOf: nil)
            throw CancellationError()
        }
        // Another voice of theirs may have been learned meanwhile: one sample of a note is enough.
        if !library.learnedVoice(of: person, from: recording.id) {
            try library.save(clip)
        }
        return .learned
    }

    /// Marks a voice as being learned. False when it is already.
    func begin(_ speaker: Int, in recording: Recording.ID) -> Bool {
        learning.insert(SpeakerKey(recording: recording, speaker: speaker)).inserted
    }

    func end(_ speaker: Int, in recording: Recording.ID) {
        learning.remove(SpeakerKey(recording: recording, speaker: speaker))
    }

    /// Who a speaker of a transcript is by now.
    func person(of speaker: Int, in recording: Recording.ID) -> Person.ID? {
        library.recording(recording)?.result?.group(of: speaker)?.personID
    }

    /// What the engine hears in the parts, as a sample of the person's voice. It isn't saved yet: whoever
    /// asked looks first whether it is still wanted.
    func listen(to parts: [VoicePart], audioPath: String, person: UUID, source: String, recordingID: UUID?) async throws -> VoiceClip {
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
}
