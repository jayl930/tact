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
    /// Stopped while it takes long, it was just done.
    let endsAnyway: Bool
    private let count = OSAllocatedUnfairLock(initialState: 0)

    var runs: Int { count.withLock { $0 } }

    init(_ transcript: MeetingResult, failures: Int = 0, firstTakes: Double = 0, endsAnyway: Bool = false) {
        self.transcript = transcript
        self.failures = failures
        self.firstTakes = firstTakes
        self.endsAnyway = endsAnyway
    }

    func run(_ job: EngineJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult {
        let run = count.withLock { count in
            count += 1
            return count
        }
        if run == 1, firstTakes > 0 {
            do {
                try await Task.sleep(for: .seconds(firstTakes))
            } catch where endsAnyway {
                return .meeting(transcript)
            }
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

    private func add(_ status: Recording.Status = .queued, title: String = "Standup", replacing old: MeetingResult? = nil) throws
        -> Recording.ID {
        var recording = Recording(title: title, meetingID: nil, startedAt: Date(), mode: .online, language: "en", folderID: nil,
                                  attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: true)
        recording.status = status
        recording.result = old
        try library.save(recording)
        return recording.id
    }

    /// From here on SQLite ends each such change as it does when the disk is full, or for another reason.
    private func fail(_ change: String, with code: ResultCode, _ message: String) throws {
        try db.write { db in
            db.add(function: DatabaseFunction("fails", argumentCount: 0) { _ in
                throw DatabaseError(resultCode: code, message: message)
            })
            // Else a trigger may not use it where SQLite was built to trust none.
            try db.execute(sql: "PRAGMA trusted_schema = ON")
            try db.execute(sql: "CREATE TRIGGER failing BEFORE \(change) BEGIN SELECT fails(); END")
        }
    }

    /// No recording can be written, but for marking it as being transcribed.
    private func fillDisk() throws {
        try fail("UPDATE ON recording WHEN NEW.status <> 'processing'", with: .SQLITE_FULL, "database or disk is full")
    }

    private func freeDisk() throws {
        try db.write { try $0.execute(sql: "DROP TRIGGER failing") }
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

    /// It counts as one, and the next try comes when it would have: nothing is transcribed again for it.
    @Test func aFailureThatCannotBeSavedCountsOnceItCanBe() async throws {
        let id = try add()
        let engine = FakeEngine(transcript("hello"), failures: 1)
        let queue = makeQueue(engine)
        try fillDisk()
        queue.kick()
        await queue.worker?.value
        #expect(status(id) == .processing && queue.worker == nil)

        try freeDisk()
        await until { status(id) != .processing }
        let failed = try #require(library.recording(id))
        #expect(failed.status == .queued && failed.attempts == 1 && failed.nextAttemptAt != nil)
        #expect(failed.lastError == EngineError.crashed.localizedDescription)
        #expect(engine.runs == 1)
    }

    @Test func theLastFailureIsToldOnceItIsSaved() async throws {
        let id = try add()
        try library.update(id) { $0.attempts = QueuePolicy.maxAttempts - 1 }
        let queue = makeQueue(FakeEngine(transcript("hello"), failures: 1))
        var told: [String] = []
        queue.onFailure = { _, reason in told.append(reason) }
        try fillDisk()
        queue.kick()
        await queue.worker?.value
        #expect(told.isEmpty)

        try freeDisk()
        await until { !told.isEmpty }
        #expect(status(id) == .failed && told == [EngineError.crashed.localizedDescription])
    }

    /// Not begun yet, and the queue has other work: it stays stopped all the same.
    @Test func stoppedInTheQueueOnAFullDiskItIsNotTranscribed() async throws {
        let id = try add()
        let engine = FakeEngine(transcript("hello"))
        let queue = makeQueue(engine)
        try fillDisk()
        queue.stop(id)
        queue.kick()
        #expect(status(id) == .queued && queue.worker == nil)

        try freeDisk()
        await until { status(id) != .queued }
        #expect(status(id) == .waiting && library.recording(id)?.waitReason == .manual)
        #expect(engine.runs == 0)
    }

    /// The button says so; nothing is done later that the person wasn't told of.
    @Test func whatCannotBeQueuedIsNotTranscribed() async throws {
        let id = try add(.failed)
        let engine = FakeEngine(transcript("hello"))
        let queue = makeQueue(engine)
        try fillDisk()
        #expect(throws: DatabaseError.self) { try queue.transcribeNow(id) }
        #expect(status(id) == .failed && queue.worker == nil)

        try freeDisk()
        try queue.transcribeNow(id)
        await queue.worker?.value
        #expect(status(id) == .done)
    }

    @Test func whatWaitedForTheReturnStartsOnceThereIsRoom() async throws {
        let id = try add(.waiting)
        try library.update(id) { $0.waitReason = .onReturn }
        let queue = makeQueue(FakeEngine(transcript("hello")))
        try fillDisk()
        queue.userIsBack()
        queue.userIsBack()
        #expect(status(id) == .waiting && queue.unsaved.count == 1)

        try freeDisk()
        await until { status(id) == .done }
        #expect(status(id) == .done)
    }

    @Test func aQuestionHoldsItOnAFullDiskToo() async throws {
        let id = try add()
        let engine = FakeEngine(transcript("hello"))
        let queue = makeQueue(engine)
        try fillDisk()
        queue.hold(id)
        queue.kick()
        #expect(queue.held == id && queue.worker == nil)
    }

    // MARK: A recording that ends on a full disk

    private let end = RecordingEnd(at: Date(timeIntervalSince1970: 5_000), duration: 1_800, pauses: [RecordingPause(at: 60, length: 30)],
                                   timing: .onReturn)

    @Test func howARecordingEndedIsKeptUntilItCanBeSaved() async throws {
        let id = try add(.recording)
        let queue = makeQueue(FakeEngine(transcript("hello")))
        var saved = 0
        var told: [ProcessingQueue.Writing] = []
        queue.onUnsavedEnd = { told.append($0) }
        try fillDisk()
        let isSaved = queue.end(id, as: end) { saved += 1 }
        #expect(!isSaved && told == [.waits])
        // Long enough for a few more tries.
        try await Task.sleep(for: .milliseconds(200))
        #expect(status(id) == .recording && saved == 0)

        try freeDisk()
        await until { saved > 0 }
        let recording = try #require(library.recording(id))
        #expect(recording.status == .waiting && recording.waitReason == .onReturn && recording.lastError == nil)
        #expect(recording.duration == 1_800 && recording.endedAt == end.at && recording.pauses == end.pauses)
        #expect(saved == 1 && told.count == 1)
    }

    @Test func withRoomItIsSavedAtOnce() throws {
        let id = try add(.recording)
        let queue = makeQueue(FakeEngine(transcript("hello")))
        var saved = 0
        queue.onUnsavedEnd = { _ in Issue.record("It was saved.") }
        let isSaved = queue.end(id, as: end) { saved += 1 }
        #expect(isSaved && saved == 1)
        #expect(status(id) == .waiting && queue.unsaved.isEmpty)
    }

    /// Another one is being transcribed, which can take an hour.
    @Test func itDoesNotWaitForTheQueue() async throws {
        let other = try add()
        let queue = makeQueue(FakeEngine(transcript("hello"), firstTakes: 30))
        queue.kick()
        await until { status(other) == .processing }
        let id = try add(.recording)
        try fillDisk()
        let isSaved = queue.end(id, as: end) {}
        #expect(!isSaved)
        try freeDisk()
        await until { status(id) == .waiting }
        #expect(status(id) == .waiting && status(other) == .processing)
        queue.stop(other)
        await queue.worker?.value
    }

    /// Held from the moment it is saved, it doesn't start before the question is over.
    @Test func itCanBeAskedAboutWhenItIsSavedLater() async throws {
        let id = try add(.recording)
        let engine = FakeEngine(transcript("hello"))
        let queue = makeQueue(engine)
        var now = end
        now.timing = .immediately
        try fillDisk()
        let isSaved = queue.end(id, as: now) { [weak queue] in queue?.hold(id) }
        #expect(!isSaved)
        try freeDisk()
        await until { queue.held == id }
        #expect(status(id) == .queued && queue.worker == nil && engine.runs == 0)
        queue.letGo(id)
        await queue.worker?.value
        #expect(status(id) == .done)
    }

    // MARK: A library that refuses

    @Test func aTranscriptTheLibraryRefusesIsGivenUpAtOnce() async throws {
        let first = try add()
        let engine = FakeEngine(transcript("hello"))
        let queue = makeQueue(engine)
        var told: [String] = []
        queue.onFailure = { _, reason in told.append(reason) }
        queue.onUnsaved = { _ in Issue.record("No room on the disk helps.") }
        try fail("INSERT ON recordingBody", with: .SQLITE_CORRUPT, "database disk image is malformed")
        queue.kick()
        await queue.worker?.value
        #expect(status(first) == .failed && library.recording(first)?.lastError == "database disk image is malformed")
        #expect(told == ["database disk image is malformed"])
        #expect(engine.runs == 1)
    }

    /// One that can't even be started is told once, and the others go on.
    @Test func aRecordingTheLibraryRefusesKeepsNoOtherBack() async throws {
        let broken = try add(title: "Broken")
        let other = try add()
        let engine = FakeEngine(transcript("hello"))
        let queue = makeQueue(engine)
        var told: [Recording.ID] = []
        queue.onFailure = { id, _ in told.append(id) }
        try fail("UPDATE ON recording WHEN NEW.title = 'Broken'", with: .SQLITE_CORRUPT, "database disk image is malformed")
        queue.kick()
        await until { status(other) == .done && !told.isEmpty && queue.worker == nil }
        #expect(status(other) == .done && status(broken) == .queued)
        #expect(told == [broken] && engine.runs == 1 && queue.worker == nil)

        // Asked for again, it is tried again.
        try freeDisk()
        try queue.transcribeNow(broken)
        await queue.worker?.value
        #expect(status(broken) == .done)
    }

    // MARK: After a launch

    /// Cut short, both; only one can be written.
    @Test func oneThatCannotBeWrittenKeepsNoOtherBackAtLaunch() throws {
        let broken = try add(.recording, title: "Broken")
        let (recording, processing, away) = try (add(.recording), add(.processing), add(.waiting))
        try library.update(away) { $0.waitReason = .onReturn }
        let queue = ProcessingQueue(library: library, engine: FakeEngine(transcript("hello"))) { nil }
        try fail("UPDATE ON recording WHEN NEW.title = 'Broken'", with: .SQLITE_CORRUPT, "database disk image is malformed")
        queue.start()
        #expect(status(broken) == .recording)
        #expect(status(recording) == .waiting && status(processing) == .queued && status(away) == .queued)
    }

    @Test func launchedOnAFullDiskItRecoversThemOnceThereIsRoom() async throws {
        let (recording, processing) = try (add(.recording), add(.processing))
        let queue = makeQueue(FakeEngine(transcript("hello")))
        try fillDisk()
        queue.start()
        #expect(status(recording) == .recording && status(processing) == .processing)

        try freeDisk()
        await until { status(processing) == .done }
        #expect(status(recording) == .waiting && status(processing) == .done)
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

    @Test func whatNobodyWorksOnIsTranscribedAfterALaunch() async throws {
        let id = try add(.processing)
        let queue = makeQueue(FakeEngine(transcript("hello")))
        queue.start()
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

    /// Stop came as the engine was done: the transcript that is there, corrected perhaps, stays.
    @Test(arguments: [true, false])
    func stoppedAsItWasDoneItIsStopped(hasTranscript: Bool) async throws {
        let old = transcript("before")
        let id = try add(replacing: hasTranscript ? old : nil)
        let engine = FakeEngine(transcript("after"), firstTakes: 30, endsAnyway: true)
        let queue = makeQueue(engine)
        queue.kick()
        await until { engine.runs == 1 }
        queue.stop(id)
        await queue.worker?.value
        #expect(library.recording(id)?.result == (hasTranscript ? old : nil))
        #expect(status(id) == (hasTranscript ? .done : .waiting))
    }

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
