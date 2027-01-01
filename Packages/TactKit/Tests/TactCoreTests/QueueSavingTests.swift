import Foundation
import GRDB
import os
@testable import TactCore
import TactEngineKit
import Testing

/// Answers with the same transcript each time. The first times may fail, or take long enough to be stopped.
private final class FakeEngine: Engine {
    let transcript: MeetingResult
    let failures: Int
    let firstTakes: Double
    private let count = OSAllocatedUnfairLock(initialState: 0)

    var runs: Int { count.withLock { $0 } }

    init(_ transcript: MeetingResult, failures: Int = 0, firstTakes: Double = 0) {
        self.transcript = transcript
        self.failures = failures
        self.firstTakes = firstTakes
    }

    func run(_ job: EngineJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult {
        let run = count.withLock { count in
            count += 1
            return count
        }
        if run == 1, firstTakes > 0 {
            try await Task.sleep(for: .seconds(firstTakes))
        }
        if run <= failures {
            throw EngineError.crashed
        }
        return .meeting(transcript)
    }
}

/// A transcript with one line on each of these tracks, each by a speaker of its own.
private func transcript(_ text: String, on tracks: [TrackKind] = [.mic], by people: [Person.ID?] = []) -> MeetingResult {
    var result = MeetingResult(
        segments: tracks.enumerated().map { Segment(start: Double($0), end: Double($0) + 1, text: text, speaker: $0, track: $1) },
        speakers: tracks.indices.map { Speaker(index: $0, personID: nil, unknownNumber: $0 + 1, embedding: [], talkTime: 1) },
        modelID: "fake", embeddingModelID: "fake"
    )
    for (index, person) in people.enumerated() {
        result.speakers[index].personID = person
        result.speakers[index].named = true
    }
    return result
}

/// What becomes of a transcription when its end can't be saved, when it is deleted, and when it lacks
/// what the transcript before it had.
@MainActor
@Suite struct QueueSavingTests {
    private let db: DatabaseQueue
    private let library: Library

    init() throws {
        db = try AppDatabase.inMemory()
        library = Library(db: db)
    }

    private func makeQueue(_ engine: FakeEngine) -> ProcessingQueue {
        let queue = ProcessingQueue(library: library, engine: engine, removeFile: { _ in nil }, context: {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        })
        queue.saveWait = 0.05
        return queue
    }

    private func add(_ status: Recording.Status = .queued, replacing old: MeetingResult? = nil) throws -> Recording.ID {
        var recording = Recording(title: "Standup", meetingID: nil, startedAt: Date(), mode: .online, language: "en", folderID: nil,
                                  attendeeIDs: [], audioDirectory: "/tmp", hasSystemTrack: true)
        recording.status = status
        recording.result = old
        try library.save(recording)
        return recording.id
    }

    /// From here on no recording can be written, but for marking it as being transcribed.
    private func fillDisk() throws {
        try db.write { db in
            try db.execute(sql: """
                CREATE TRIGGER diskIsFull BEFORE UPDATE ON recording WHEN NEW.status <> 'processing'
                BEGIN SELECT RAISE(ABORT, 'database or disk is full'); END
                """)
        }
    }

    private func freeDisk() throws {
        try db.write { try $0.execute(sql: "DROP TRIGGER diskIsFull") }
    }

    private func until(_ isSo: () -> Bool) async {
        for _ in 0..<300 where !isSo() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private func status(_ id: Recording.ID) -> Recording.Status? { library.recording(id)?.status }

    // MARK: A library that can't be written

    @Test func aFinishedTranscriptIsKeptUntilItCanBeSaved() async throws {
        let id = try add()
        let engine = FakeEngine(transcript("hello"))
        let queue = makeQueue(engine)
        var unsaved: [Recording.ID] = []
        var changes: [Bool] = []
        queue.onUnsaved = { unsaved.append($0) }
        queue.onChange = { _, first in changes.append(first) }
        try fillDisk()
        queue.kick()
        await until { !unsaved.isEmpty }
        // Long enough for a few more tries.
        try await Task.sleep(for: .milliseconds(200))
        #expect(status(id) == .processing)
        #expect(changes.isEmpty)

        try freeDisk()
        await queue.worker?.value
        #expect(status(id) == .done)
        #expect(library.recording(id)?.result?.segments.map(\.text) == ["hello"])
        #expect(engine.runs == 1)
        #expect(unsaved == [id] && changes == [true])
    }

    @Test func stoppedBeforeItCouldBeSavedItStaysStopped() async throws {
        let id = try add()
        let engine = FakeEngine(transcript("hello"))
        let queue = makeQueue(engine)
        var unsaved = 0
        queue.onUnsaved = { _ in unsaved += 1 }
        try fillDisk()
        queue.kick()
        await until { unsaved > 0 }
        queue.stop(id)
        await queue.worker?.value
        #expect(status(id) == .processing)

        try freeDisk()
        await until { status(id) != .processing }
        #expect(status(id) == .waiting && library.recording(id)?.waitReason == .manual)
        #expect(library.recording(id)?.attempts == 0)
        #expect(engine.runs == 1)
    }

    @Test func deletedBeforeItCouldBeSavedItIsGone() async throws {
        let id = try add()
        let queue = makeQueue(FakeEngine(transcript("hello")))
        var unsaved = 0
        queue.onUnsaved = { _ in unsaved += 1 }
        try fillDisk()
        queue.kick()
        await until { unsaved > 0 }
        try queue.delete(id)
        await queue.worker?.value
        #expect(library.recordings.isEmpty)
        #expect(queue.current == nil && queue.worker == nil)
    }

    @Test func aFailureThatCannotBeSavedGoesBackToTheQueueByItself() async throws {
        let id = try add()
        let engine = FakeEngine(transcript("hello"), failures: 1)
        let queue = makeQueue(engine)
        try fillDisk()
        queue.kick()
        await queue.worker?.value
        #expect(status(id) == .processing && queue.worker == nil)

        try freeDisk()
        await until { status(id) == .done }
        #expect(status(id) == .done)
        #expect(engine.runs == 2)
    }

    // MARK: Without a worker

    @Test(arguments: [true, false])
    func stoppingWhatNobodyWorksOnStopsIt(hasTranscript: Bool) throws {
        let id = try add(.processing, replacing: hasTranscript ? transcript("before") : nil)
        let queue = makeQueue(FakeEngine(transcript("hello")))
        queue.stop(id)
        #expect(status(id) == (hasTranscript ? .done : .waiting))
        #expect(queue.worker == nil)
    }

    @Test func whatNobodyWorksOnIsTranscribed() async throws {
        let id = try add(.processing)
        let queue = makeQueue(FakeEngine(transcript("hello")))
        queue.kick()
        await queue.worker?.value
        #expect(status(id) == .done)
    }

    // MARK: Deleting

    @Test func aRunningRecordingIsNotDeleted() throws {
        let id = try add(.recording)
        let queue = ProcessingQueue(library: library, engine: FakeEngine(transcript("hello")), removeFile: { file in
            Issue.record("removed \(file.path)")
            return nil
        }, context: { nil })
        #expect(try queue.delete(id) == nil)
        #expect(status(id) == .recording)
    }

    /// Undone at once, the job of before is still ending.
    @Test(arguments: [true, false])
    func deletedWhileTranscribingAndRestoredItIsTranscribedAgain(atOnce: Bool) async throws {
        let id = try add()
        let engine = FakeEngine(transcript("hello"), firstTakes: 30)
        let queue = makeQueue(engine)
        queue.kick()
        await until { engine.runs == 1 }
        let removed = try #require(try queue.delete(id))
        #expect(library.recordings.isEmpty)
        if !atOnce {
            await queue.worker?.value
            #expect(queue.worker == nil)
        }
        try queue.restore(removed) { $0 }
        await until { status(id) == .done }
        #expect(status(id) == .done)
        #expect(engine.runs == 2)
    }

    @Test func whatCannotBeDeletedGoesOn() async throws {
        let id = try add()
        let engine = FakeEngine(transcript("hello"), firstTakes: 0.1)
        let queue = makeQueue(engine)
        try await db.write { db in
            try db.execute(sql: """
                CREATE TRIGGER staysHere BEFORE DELETE ON recording BEGIN SELECT RAISE(ABORT, 'disk I/O error'); END
                """)
        }
        queue.kick()
        await until { engine.runs == 1 }
        #expect(throws: DatabaseError.self) { _ = try queue.delete(id) }
        await queue.worker?.value
        #expect(status(id) == .done)
        #expect(engine.runs == 1)
    }

    // MARK: Transcribed again

    /// The transcript that is there stays, and the recording says why.
    private func again(over old: MeetingResult, _ new: MeetingResult) async throws -> (kept: Bool, error: String?) {
        let id = try add(replacing: old)
        let engine = FakeEngine(new)
        let queue = makeQueue(engine)
        queue.kick()
        await queue.worker?.value
        let recording = try #require(library.recording(id))
        #expect(recording.status == .done)
        #expect(engine.runs == 1)
        return (recording.result == old, recording.lastError)
    }

    @Test func aTranscriptWithoutOneSideDoesNotReplaceOneThatHasIt() async throws {
        var half = transcript("new", on: [.mic])
        half.missingTrack = .system
        let both = try await again(over: transcript("old", on: [.mic, .system]), half)
        #expect(both.kept)
        #expect(both.error == Recording.againErrorPrefix + EngineError.unreadableAudio.localizedDescription)
        // Nothing is lost when that side had no lines.
        let mic = try await again(over: transcript("old", on: [.mic]), half)
        #expect(!mic.kept && mic.error == nil)
    }

    @Test func aTranscriptWithoutVoicesDoesNotReplaceNamedOnes() async throws {
        let dana = Person(name: "Dana", colorIndex: 1)
        try library.save(dana)
        var mixed = transcript("new")
        mixed.speakersFailed = true
        let named = try await again(over: transcript("old", by: [dana.id]), mixed)
        #expect(named.kept)
        #expect(named.error == Recording.againErrorPrefix + "Couldn't tell the voices apart.")
        // Nobody named anyone, or only someone who was deleted since.
        for old in [transcript("old"), transcript("old", by: [UUID()])] {
            let other = try await again(over: old, mixed)
            #expect(!other.kept && other.error == nil)
        }
    }
}
