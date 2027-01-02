import Foundation
import GRDB
import Synchronization
@testable import TactCore
import TactEngineKit
import Testing

/// Works on each job until the test says how it ends.
private final class HeldEngine: Engine {
    private let started = AsyncStream.makeStream(of: Void.self)
    private let job = Mutex<AsyncStream<(any Error)?>.Continuation?>(nil)
    private let count = Mutex(0)

    var runs: Int { count.withLock { $0 } }

    func run(_ job: EngineJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult {
        let (ends, end) = AsyncStream.makeStream(of: (any Error)?.self)
        self.job.withLock { $0 = end }
        count.withLock { $0 += 1 }
        started.continuation.yield()
        for await error in ends {
            if let error {
                throw error
            }
            return .meeting(MeetingResult(segments: [Segment(start: 0, end: 1, text: "hello", speaker: 0, track: .mic)],
                                          speakers: [Speaker(index: 0, personID: nil, unknownNumber: 1, embedding: [], talkTime: 1)],
                                          modelID: "fake", embeddingModelID: "fake"))
        }
        throw EngineError.cancelled
    }

    /// Returns once the next job is under way.
    func hasStarted() async {
        for await _ in started.stream {
            return
        }
    }

    func end(with error: (any Error)? = nil) {
        job.withLock { _ = $0?.yield(error) }
    }
}

/// What a flag was told, each time it looked, without the looks that found the same as before.
@MainActor
private final class Looks {
    private(set) var found: [Bool] = []

    func follow(_ isFree: @escaping @MainActor () -> Bool) -> LiveFlag {
        LiveFlag(following: {
            let isFree = isFree()
            if self.found.last != isFree {
                self.found.append(isFree)
            }
            return isFree
        })
    }
}

/// Whether the queue has work, for a summary that has to keep off the Mac meanwhile.
@MainActor
@Suite(.timeLimit(.minutes(1))) struct QueueWorkingTests {
    enum Ending: CaseIterable {
        case transcribed, triedAgainLater, givenUp, stopped, deleted
    }

    private let db: DatabaseQueue
    private let library: Library
    private let engine = HeldEngine()
    private let looks = Looks()

    init() throws {
        db = try AppDatabase.inMemory()
        library = Library(db: db)
    }

    private func makeQueue(now: @escaping @Sendable () -> Date = { Date(timeIntervalSince1970: 1_000) }) -> ProcessingQueue {
        ProcessingQueue(library: library, engine: engine, now: now, removeFile: { _ in nil }, context: {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        })
    }

    private func add(_ title: String, at time: Double) throws -> Recording.ID {
        var recording = Recording(title: title, meetingID: nil, startedAt: Date(timeIntervalSince1970: time), mode: .inPerson,
                                  language: "en", folderID: nil, attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: false)
        recording.status = .queued
        try library.save(recording)
        return recording.id
    }

    /// From here on the library doesn't take that this recording is being transcribed.
    private func refuseToBegin(_ title: String, with code: ResultCode) throws {
        try db.write { db in
            db.add(function: DatabaseFunction("fails", argumentCount: 0) { _ in
                throw DatabaseError(resultCode: code, message: "no")
            })
            // Else a trigger may not use it where SQLite was built to trust none.
            try db.execute(sql: "PRAGMA trusted_schema = ON")
            try db.execute(sql: """
                CREATE TRIGGER failing BEFORE UPDATE ON recording WHEN NEW.title = '\(title)' BEGIN SELECT fails(); END
                """)
        }
    }

    @Test(arguments: Ending.allCases)
    func theQueueIsNeverFreeBetweenTwoJobs(_ ending: Ending) async throws {
        let first = try add("First", at: 1), second = try add("Second", at: 2)
        let queue = makeQueue()
        let isFree = looks.follow { queue.working == nil }
        // What is shown goes from one job to the next as well.
        let shown = Looks()
        let showsNothing = shown.follow { queue.current == nil }
        queue.kick()
        await engine.hasStarted()
        switch ending {
        case .transcribed: engine.end()
        case .triedAgainLater: engine.end(with: EngineError.crashed)
        case .givenUp: engine.end(with: EngineError.unreadableAudio)
        case .stopped: queue.stop(first)
        case .deleted: try queue.delete(first)
        }
        await engine.hasStarted()
        #expect(queue.working == second)
        engine.end()
        await isFree.wait(for: true)
        await showsNothing.wait(for: true)
        #expect(looks.found == [true, false, true])
        #expect(shown.found == [true, false, true])
        #expect(library.recording(second)?.status == .done)
        let status: Recording.Status? = switch ending {
        case .transcribed: .done
        case .triedAgainLater: .queued
        case .givenUp: .failed
        case .stopped: .waiting
        case .deleted: nil
        }
        #expect(library.recording(first)?.status == status)
    }

    /// Told late, by when the next one is under way: that one isn't as far.
    @Test func progressIsOnlyShownOnItsOwnRecording() async throws {
        let first = try add("First", at: 1), second = try add("Second", at: 2)
        let queue = makeQueue()
        let isFree = looks.follow { queue.working == nil }
        queue.kick()
        await engine.hasStarted()
        engine.end()
        await engine.hasStarted()
        let start = ProcessingQueue.Current(recordingID: second, progress: EngineProgress(stage: .loading, fraction: 0))
        #expect(queue.current == start)
        queue.show(EngineProgress(stage: .findingSpeakers, fraction: 0.9), of: first)
        #expect(queue.current == start)
        let own = EngineProgress(stage: .transcribing, fraction: 0.2)
        queue.show(own, of: second)
        #expect(queue.current == ProcessingQueue.Current(recordingID: second, progress: own))
        engine.end()
        await isFree.wait(for: true)
        queue.show(own, of: second)
        #expect(queue.current == nil)
    }

    /// Nothing is transcribed until then, so a summary may have the Mac.
    @Test func aFailureLeavesTheQueueFreeUntilItsNextTryIsDue() async throws {
        let id = try add("First", at: 1)
        let time = Mutex(Date(timeIntervalSince1970: 1_000))
        let queue = makeQueue(now: { time.withLock { $0 } })
        let isFree = looks.follow { queue.working == nil }
        queue.kick()
        await engine.hasStarted()
        await isFree.wait(for: false)
        engine.end(with: EngineError.crashed)
        await isFree.wait(for: true)
        let due = try #require(library.recording(id)?.nextAttemptAt)
        queue.kick()
        #expect(queue.working == nil)
        time.withLock { $0 = due }
        queue.kick()
        #expect(queue.working == id)
        await engine.hasStarted()
        engine.end()
        await isFree.wait(for: false)
        await isFree.wait(for: true)
        #expect(looks.found == [true, false, true, false, true])
        #expect(library.recording(id)?.status == .done)
    }

    /// It is tried again and again while the disk is full. A summary would be broken off each time, for nothing.
    @Test func aJobThatCannotBeginLeavesTheQueueFree() async throws {
        let id = try add("First", at: 1)
        try refuseToBegin("First", with: .SQLITE_FULL)
        let queue = makeQueue()
        let isFree = looks.follow { queue.working == nil }
        for _ in 0..<3 {
            queue.kick()
            await queue.worker?.value
        }
        #expect(engine.runs == 0 && library.recording(id)?.status == .queued)
        try await db.write { try $0.execute(sql: "DROP TRIGGER failing") }
        queue.kick()
        await engine.hasStarted()
        await isFree.wait(for: false)
        #expect(looks.found == [true, false])
        engine.end()
        await isFree.wait(for: true)
        #expect(library.recording(id)?.status == .done)
    }

    @Test func oneTheLibraryRefusesLeavesNoGapBeforeTheNext() async throws {
        let broken = try add("Broken", at: 2), first = try add("First", at: 1), last = try add("Last", at: 3)
        try refuseToBegin("Broken", with: .SQLITE_CORRUPT)
        let queue = makeQueue()
        var told: [Recording.ID] = []
        queue.onFailure = { id, _ in told.append(id) }
        let isFree = looks.follow { queue.working == nil }
        queue.kick()
        await engine.hasStarted()
        #expect(queue.working == first)
        engine.end()
        await engine.hasStarted()
        #expect(queue.working == last)
        engine.end()
        await isFree.wait(for: true)
        #expect(looks.found == [true, false, true])
        #expect(told == [broken])
    }
}
