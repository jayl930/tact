import Foundation
import Synchronization
import Testing
@testable import TactCore
@testable import TactEngineKit

/// Hears a voice in any parts, unless their file is one that fails. It can be held until the test goes on.
private final class HearingEngine: Engine {
    private struct State {
        var heard: [PartsJob] = []
        var failures: [String: EngineError] = [:]
        var isHeld = false
        var held: [CheckedContinuation<Void, Never>] = []
    }

    private let state = Mutex(State())
    var heard: [PartsJob] { state.withLock { $0.heard } }

    func fail(_ file: String, with error: EngineError?) { state.withLock { $0.failures[file] = error } }
    func hold() { state.withLock { $0.isHeld = true } }

    func letGo() {
        let held = state.withLock { state in
            defer { state.held = [] }
            state.isHeld = false
            return state.held
        }
        held.forEach { $0.resume() }
    }

    func run(_ job: EngineJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult {
        switch job {
        case .diarizeClip:
            let turns = (0..<3).map { TimeRange(start: Double($0) * 10, end: Double($0) * 10 + 8, quality: 0.9) }
            return .clip(ClipResult(speakers: [0, 1].map { ClipSpeaker(index: $0, turns: turns, embedding: [1]) }, embeddingModelID: "e"))
        case .embedParts(let parts):
            await withCheckedContinuation { continuation in
                let waits = state.withLock { state in
                    state.heard.append(parts)
                    if state.isHeld {
                        state.held.append(continuation)
                    }
                    return state.isHeld
                }
                if !waits {
                    continuation.resume()
                }
            }
            if let error = state.withLock({ $0.failures[URL(fileURLWithPath: parts.path).lastPathComponent] }) {
                throw error
            }
            let seconds = parts.parts.reduce(0) { $0 + $1.duration }
            return .voice(VoiceEmbedding(embedding: [1, 0], embeddingModelID: "e", seconds: seconds))
        default:
            throw EngineError.crashed
        }
    }
}

@MainActor
@Suite struct VoiceTeacherTests {
    private let library: Library
    private let engine = HearingEngine()
    private let teacher: VoiceTeacher
    private let queue: ProcessingQueue
    private let people = ["민준", "서윤", "지훈"].enumerated().map { Person(name: $1, colorIndex: $0) }

    init() throws {
        let library = try Library(db: AppDatabase.inMemory())
        self.library = library
        teacher = VoiceTeacher(library: library, engine: engine,
                               sourcesDirectory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
                               language: { .korean }, copyAudio: { _, _ in 600 })
        queue = ProcessingQueue(library: library, engine: engine) { nil }
        for person in people {
            try library.save(person)
        }
    }

    /// A transcript whose speakers say as many lines of 6 seconds as told, one after another. Every second
    /// speaker is heard on the Mac's side.
    private func note(_ speakers: [(person: Person?, lines: Int)]) throws -> Recording {
        var segments: [Segment] = []
        for (index, speaker) in speakers.enumerated() {
            for _ in 0..<speaker.lines {
                let start = Double(segments.count) * 10
                segments.append(Segment(start: start, end: start + 6, text: "말", speaker: index,
                                        track: index.isMultiple(of: 2) ? .mic : .system, quality: 0.9))
            }
        }
        var recording = Recording(title: "회의", meetingID: nil, startedAt: Date(), mode: .hybrid, language: "ko", folderID: nil,
                                  attendeeIDs: [], audioDirectory: "/tmp/none-\(UUID())", hasSystemTrack: true)
        recording.status = .done
        recording.result = MeetingResult(segments: segments, speakers: speakers.enumerated().map { index, speaker in
            Speaker(index: index, personID: speaker.person?.id, unknownNumber: speaker.person == nil ? index + 1 : nil, embedding: [],
                    talkTime: Double(speaker.lines * 6))
        }, modelID: "m", embeddingModelID: "e")
        try library.save(recording)
        return recording
    }

    private func lessons(of note: Recording) throws -> [Lesson] {
        let recording = try #require(library.recording(note.id))
        return teacher.lessons(in: recording, result: try #require(recording.result))
    }

    private func states(of note: Recording) throws -> [LessonState] { try lessons(of: note).map(\.state) }

    private func know(_ person: Person, seconds: Double) throws {
        try library.save(VoiceClip(personID: person.id, source: "s", duration: seconds, embedding: [1], embeddingModelID: "e"))
    }

    // MARK: States

    @Test func saysHowFarEachVoiceIs() {
        func state(named: Bool = true, here: Bool = false, learning: Bool = false, strong: Bool = false, enough: Bool = true,
                   trouble: LessonState.Trouble? = nil) -> LessonState {
            LessonState(isNamed: named, isLearnedHere: here, isLearning: learning, isStrong: strong, hasEnough: enough, trouble: trouble)
        }
        #expect(state(named: false, learning: true) == .unnamed)
        #expect(state() == .ready)
        #expect(state(here: true, enough: false, trouble: .failed) == .learned)
        #expect(state(learning: true, trouble: .failed) == .learning)
        #expect(state(strong: true, enough: false) == .learned)
        #expect(state(enough: false, trouble: .failed) == .unclear)
        #expect(state(trouble: .unclear) == .unclear)
        #expect(state(trouble: .failed) == .failed)
    }

    @Test func onlyNamedClearAndNotYetKnownVoicesAreLeft() throws {
        try know(people[1], seconds: 120)
        let note = try note([(people[0], 5), (people[1], 4), (nil, 3), (people[2], 1)])
        #expect(try states(of: note) == [.ready, .learned, .unnamed, .unclear])
        #expect(try lessons(of: note).left == 1)
        #expect(try !lessons(of: note).areDone)
    }

    @Test func nothingIsLeftOnceEveryoneIsNamedAndLearned() throws {
        try know(people[0], seconds: 120)
        let note = try note([(people[0], 5), (people[2], 1)])
        #expect(try lessons(of: note).areDone)
        #expect(try lessons(of: note).left == 0)
    }

    @Test func voicesAreTaughtOnlyFromAFinishedNoteWithItsAudio() throws {
        var note = try note([(nil, 3)])
        #expect(note.teachesVoices)
        for status in [Recording.Status.recording, .queued, .processing] {
            note.status = status
            #expect(!note.teachesVoices)
        }
        note.status = .done
        note.audioDeleted = true
        #expect(!note.teachesVoices)
        note.audioDeleted = false
        note.result?.speakers = []
        #expect(!note.teachesVoices)
        note.result = nil
        #expect(!note.teachesVoices)
    }

    /// The quick way finds what comparing every line with every other does.
    @Test(arguments: [7, 8, 9]) func findsTheSameOverlapsAsHoldingEachLineAgainstAll(_ seed: UInt64) {
        var random = SeededRandom(state: seed)
        var segments: [Segment] = []
        var start = 0.0
        for _ in 0..<400 {
            start += Double.random(in: 0...12, using: &random)
            segments.append(Segment(start: start, end: start + Double.random(in: 0.5...15, using: &random), text: "t",
                                    speaker: Int.random(in: 0..<4, using: &random), track: .mic,
                                    quality: Float.random(in: 0.3...1, using: &random)))
        }
        segments.shuffle(using: &random)
        let result = MeetingResult(segments: segments, speakers: [], modelID: "m", embeddingModelID: "e")
        let speech = ClearSpeech(segments)
        for speaker in 0..<4 {
            let parts = VoiceParts.parts(of: speaker, in: result) { "\($0)" }
            let others = segments.filter { $0.speaker != speaker }
            #expect(parts == segments.enumerated().filter { $0.element.speaker == speaker }.map { position, line in
                let over = others.first { VoiceParts.overlap(line, $0) }
                let range = TimeRange(start: line.start, end: line.end, quality: line.quality)
                return VoicePart(id: position, range: range, text: line.text,
                                 problem: VoiceParts.problem(range, overlapping: over.map { "\($0.speaker)" }))
            })
            let clear = VoiceParts.seconds(parts.filter(\.isClear))
            #expect(clear > 0)
            #expect(abs(speech.seconds(of: speaker) - clear) < 0.001)
        }
        #expect(ClearSpeech([]).seconds(of: 0) == 0)
    }

    // MARK: Learning

    @Test func learnsEveryoneLeftAndOneThatFailsDoesNotKeepTheRest() async throws {
        let note = try note([(people[0], 5), (people[1], 4), (people[2], 3)])
        engine.fail(note.systemURL.lastPathComponent, with: .crashed)
        teacher.learnEveryone(in: note.id)
        #expect(try states(of: note) == [.learning, .learning, .learning])
        await teacher.finishLessons(of: note.id)
        #expect(try states(of: note) == [.learned, .failed, .learned])
        #expect(engine.heard.count == 3)

        // Tried again, only that one is learned.
        engine.fail(note.systemURL.lastPathComponent, with: nil)
        teacher.learn(1, in: note.id, as: people[1].id)
        await teacher.finishLessons(of: note.id)
        #expect(try states(of: note) == [.learned, .learned, .learned])
        #expect(engine.heard.count == 4)
    }

    /// Only what the engine says of the audio is final. The rest can be tried again, and isn't done.
    @Test(arguments: [EngineError.noSpeech, .unclearVoice, .unreadableAudio, .failed("No models"), .crashed])
    func onlyTooLittleSpeechIsFinal(_ error: EngineError) async throws {
        let note = try note([(people[0], 5)])
        engine.fail(note.micURL.lastPathComponent, with: error)
        teacher.learn(0, in: note.id, as: people[0].id)
        await teacher.finishLessons(of: note.id)
        let isFinal = [EngineError.noSpeech, .unclearVoice, .unreadableAudio].contains(error)
        #expect(try states(of: note) == [isFinal ? .unclear : .failed])
        #expect(try lessons(of: note).areDone == isFinal)
    }

    @Test func otherLinesMayDoBetter() async throws {
        let note = try note([(people[0], 5)])
        engine.fail(note.micURL.lastPathComponent, with: .unclearVoice)
        teacher.learn(0, in: note.id, as: people[0].id)
        await teacher.finishLessons(of: note.id)
        // The window closed since: what went wrong is still known.
        teacher.dropMeasured()
        #expect(try states(of: note) == [.unclear])
        var other = try #require(note.result)
        other.segments.removeLast()
        try library.update(note.id) { $0.result = other }
        #expect(try states(of: note) == [.ready])
    }

    @Test func aSpeakerIsBeingLearnedFromTheMomentTheyAreNamed() async throws {
        let note = try note([(nil, 5), (nil, 1)])
        _ = try queue.relabel(note.id, speaker: 0, as: people[0].id, languageName: "")
        teacher.named(0, in: note.id, insteadOf: nil)
        _ = try queue.relabel(note.id, speaker: 1, as: people[1].id, languageName: "")
        teacher.named(1, in: note.id, insteadOf: nil)
        #expect(try states(of: note) == [.learning, .unclear])
        await teacher.finishLessons(of: note.id)
        #expect(try states(of: note) == [.learned, .unclear])

        // Named otherwise, what was learned goes with the name.
        _ = try queue.relabel(note.id, speaker: 0, as: nil, languageName: "")
        teacher.named(0, in: note.id, insteadOf: people[0].id)
        await teacher.finishLessons(of: note.id)
        #expect(try states(of: note) == [.unnamed, .unclear])
        #expect(library.voiceClips.isEmpty)
    }

    private func waitUntilHeard(_ count: Int = 1) async {
        while engine.heard.count < count {
            await Task.yield()
        }
    }

    @Test func quickClicksAreLearnedOneAfterAnother() async throws {
        let note = try note([(people[0], 5), (people[1], 4), (people[2], 3)])
        engine.hold()
        for index in 0..<3 {
            teacher.learn(index, in: note.id, as: people[index].id)
            teacher.learn(index, in: note.id, as: people[index].id)
        }
        #expect(try states(of: note) == [.learning, .learning, .learning])
        await waitUntilHeard()
        for _ in 0..<50 {
            await Task.yield()
        }
        #expect(engine.heard.count == 1)
        engine.letGo()
        await teacher.finishLessons(of: note.id)
        #expect(try states(of: note) == [.learned, .learned, .learned])
        #expect(engine.heard.count == 3)
    }

    /// The next lesson waits for the last one, which is kept for that and no longer.
    @Test func aLessonIsKeptOnlyUntilItIsOver() async throws {
        let note = try note([(people[0], 5), (people[1], 4)])
        engine.hold()
        teacher.learn(0, in: note.id, as: people[0].id)
        teacher.learn(1, in: note.id, as: people[1].id)
        await waitUntilHeard()
        engine.letGo()
        engine.hold()
        // The first is over, and the second is still the one to wait for.
        await waitUntilHeard(2)
        #expect(Array(teacher.lessons.keys) == [note.id])
        engine.letGo()
        await teacher.finishLessons(of: note.id)
        #expect(teacher.lessons.isEmpty)
        #expect(try states(of: note) == [.learned, .learned])
    }

    @Test func aSecondVoiceOfTheSamePersonAddsNoSecondSample() async throws {
        let note = try note([(people[0], 5), (people[1], 4)])
        let page = TeachingSession(teacher: teacher)
        page.start(note)
        engine.hold()
        let adding = page.add(page.voices[1])
        await waitUntilHeard()
        teacher.learn(0, in: note.id, as: people[0].id)
        await waitUntilHeard(2)
        _ = try queue.relabel(note.id, speaker: 1, as: people[0].id, languageName: "")
        engine.letGo()
        await adding?.value
        await teacher.finishLessons(of: note.id)
        #expect(library.voiceClips.map(\.personID) == [people[0].id])
    }

    @Test func aSpeakerNamedOtherwiseWhileTheyAreLearnedTeachesOnlyTheNewPerson() async throws {
        for other in [people[1], nil] {
            let note = try note([(people[0], 5)])
            engine.hold()
            teacher.learn(0, in: note.id, as: people[0].id)
            await waitUntilHeard(engine.heard.count + 1)
            _ = try queue.relabel(note.id, speaker: 0, as: other?.id, languageName: "")
            engine.letGo()
            await teacher.finishLessons(of: note.id)
            // Someone else gets a turn of their own, asked for only then.
            await teacher.finishLessons(of: note.id)
            #expect(try states(of: note) == [other == nil ? .unnamed : .learned])
            #expect(library.voiceClips.filter { $0.recordingID == note.id }.map(\.personID) == [other?.id].compactMap(\.self))
        }
    }

    // MARK: Pages

    @Test func tickedPartsMoveBetweenTheTwoHeadingsInOrderOfTime() throws {
        let note = try note([(people[0], 9)])
        let page = TeachingSession(teacher: teacher)
        page.start(note)
        let voice = try #require(page.voices.first)
        #expect(page.parts(of: voice).kept.map(\.id) == [0, 1, 2, 3, 4, 5])
        #expect(page.parts(of: voice).others.map(\.id) == [6, 7, 8])
        page.toggle(2, of: voice.id)
        page.toggle(7, of: voice.id)
        #expect(page.parts(of: voice).kept.map(\.id) == [0, 1, 3, 4, 5, 7])
        #expect(page.parts(of: voice).others.map(\.id) == [2, 6, 8])
    }

    @Test func twoPagesDoNotTouchEachOther() async throws {
        let note = try note([(people[0], 5), (nil, 3)])
        let file = TeachingSession(teacher: teacher), page = TeachingSession(teacher: teacher)
        file.analyze(URL(fileURLWithPath: "/tmp/강연.m4a"))
        #expect(file.subtitle == "강연")
        await file.analyzing?.value
        #expect(file.phase == .ready)
        #expect(file.subtitle == "강연 · 10분 · 2명")
        file.setPerson(people[1].id, for: 0)
        file.toggle(1, of: 0)

        page.start(note)
        page.toggle(0, of: 0)
        await page.add(try #require(page.voices.first))?.value
        #expect(page.isLearned(try #require(page.voices.first)))
        #expect(file.voices.count == 2)
        #expect(file.voices[0].personID == people[1].id)
        #expect(file.kept[0] == [0, 2])
        #expect(!file.isLearned(file.voices[0]))

        await file.addAll()?.value
        #expect(file.isLearned(file.voices[0]))
        page.reset()
        #expect(page.phase == .idle)
        #expect(file.phase == .ready)
        #expect(file.isLearned(file.voices[0]))
    }

    @Test func thePageAndTheNoteKnowOfEachOthersLearning() async throws {
        let note = try note([(people[0], 5), (people[1], 4)])
        let page = TeachingSession(teacher: teacher)
        page.start(note)
        engine.hold()
        let adding = page.addAll()
        await waitUntilHeard()
        #expect(try states(of: note) == [.learning, .ready])
        // Closed, it goes on, and is asked for no second time.
        page.reset()
        teacher.learnEveryone(in: note.id)
        engine.letGo()
        await adding?.value
        await teacher.finishLessons(of: note.id)
        #expect(try states(of: note) == [.learned, .learned])
        #expect(library.clips(of: people[0].id).count == 1)
        #expect(library.clips(of: people[1].id).count == 1)
        #expect(engine.heard.count == 2)
    }

    @Test func aNamePutRightOnThePageTakesTheVoiceAlong() async throws {
        let note = try note([(people[0], 5), (nil, 4)])
        let page = TeachingSession(teacher: teacher)
        page.start(note)
        await page.add(page.voices[0])?.value
        _ = try queue.relabel(note.id, speaker: 0, as: people[1].id, languageName: "")
        page.setPerson(people[1].id, for: 0)
        #expect(library.clips(of: people[0].id).isEmpty)
        #expect(library.learnedVoice(of: people[1].id, from: note.id))
        #expect(page.voices[0].label == "서윤")

        // Two named as one person are one row, as over the text.
        _ = try queue.relabel(note.id, speaker: 1, as: people[1].id, languageName: "")
        page.setPerson(people[1].id, for: 1)
        #expect(page.voices.count == 1)
    }

    @Test func aNamePutRightWhileAFileIsLearnedHoldsOnceThePageIsClosed() async throws {
        let page = TeachingSession(teacher: teacher)
        page.analyze(URL(fileURLWithPath: "/tmp/강연.m4a"))
        await page.analyzing?.value
        page.setPerson(people[0].id, for: 0)
        engine.hold()
        let adding = page.add(page.voices[0])
        await waitUntilHeard()
        page.setPerson(people[1].id, for: 0)
        page.reset()
        engine.letGo()
        await adding?.value
        #expect(library.voiceClips.map(\.personID) == [people[1].id])
        #expect(page.phase == .idle)
    }

    @Test func aSpeakerNamedOtherwiseWhileThePageLearnsThemKeepsTheVoice() async throws {
        for other in [people[1], nil] {
            let note = try note([(people[0], 5)])
            let page = TeachingSession(teacher: teacher)
            page.start(note)
            engine.hold()
            let adding = page.add(page.voices[0])
            await waitUntilHeard(engine.heard.count + 1)
            _ = try queue.relabel(note.id, speaker: 0, as: other?.id, languageName: "")
            engine.letGo()
            await adding?.value
            #expect(library.voiceClips.filter { $0.recordingID == note.id }.map(\.personID) == [other?.id].compactMap(\.self))
            #expect(page.adding == nil)
        }
    }

    @Test func theNextVoiceLeftToLearnIsBelowOrFromTheTopAgain() async throws {
        let page = TeachingSession(teacher: teacher)
        page.start(try note([(people[0], 6), (nil, 5), (people[1], 4), (people[2], 3)]))
        #expect(page.nextToLearn() == 0)
        #expect(page.nextToLearn(after: 0) == 2)
        #expect(page.nextToLearn(after: 3) == 0)
        await page.addAll()?.value
        #expect(page.nextToLearn(after: 0) == nil)
    }

    @Test func aVoiceWithTooLittleTickedIsOnlyLearnedByItself() async throws {
        let note = try note([(people[0], 3), (people[1], 1), (people[2], 3)])
        let page = TeachingSession(teacher: teacher)
        page.start(note)
        page.toggle(4, of: 2)
        page.toggle(5, of: 2)
        #expect(page.voices.map(page.needsLearning) == [true, false, false])
        await page.addAll()?.value
        #expect(page.voices.map(page.isLearned) == [true, false, false])
        #expect(page.nextToLearn(after: 0) == nil)

        // Enough of it ticked again, it joins the others.
        page.toggle(5, of: 2)
        #expect(page.nextToLearn(after: 0) == 2)
        #expect(page.canAdd(page.voices[1]))
        await page.add(page.voices[1])?.value
        #expect(page.isLearned(page.voices[1]))
    }

    @Test func aFailureStaysOnThePage() async throws {
        let note = try note([(people[0], 5)])
        engine.fail(note.micURL.lastPathComponent, with: .crashed)
        let page = TeachingSession(teacher: teacher)
        page.start(note)
        await page.add(page.voices[0])?.value
        #expect(page.errors[0] != nil)
        #expect(page.adding == nil)
        #expect(page.canAdd(page.voices[0]))
    }
}

/// The same numbers in every run.
private struct SeededRandom: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ (state >> 31)
    }
}
