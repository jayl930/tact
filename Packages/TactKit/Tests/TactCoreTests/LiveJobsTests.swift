import Foundation
import Synchronization
import Testing
import TactEngineKit
@testable import TactCore

/// The helper goes down on every job.
private final class CrashingEngine: Engine {
    let jobs = Mutex<[MeetingJob]>([])

    func run(_ job: EngineJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult {
        if case .transcribeMeeting(let meeting) = job {
            jobs.withLock { $0.append(meeting) }
        }
        throw EngineError.crashed
    }
}

@MainActor
@Suite struct LiveJobsTests {
    private func context(isLiveOn: Bool) -> ProcessingQueue.Context {
        .init(modelID: "fake", modelDirectory: "/m", encoderDirectory: "/m/e", languageName: { $0 },
              words: ["올거나이즈"], usesHotwords: true, isLiveOn: isLiveOn)
    }

    @Test func liveTextUsesTheModelAndWordsOfTheTranscript() throws {
        let library = try Library(db: AppDatabase.inMemory())
        let minsu = Person(name: "김민수", colorIndex: 0)
        try library.save(minsu)
        let ready = ProcessingQueue(library: library, engine: CrashingEngine()) { self.context(isLiveOn: true) }
        let job = try #require(ready.liveJob(language: "ko", attendeeIDs: [minsu.id]))
        #expect(job.language == "ko")
        #expect(job.modelDirectory == "/m")
        #expect(job.encoderDirectory == "/m/e")
        #expect(job.hotwords == ["김민수", "올거나이즈"])
        let notReady = ProcessingQueue(library: library, engine: CrashingEngine()) { nil }
        #expect(notReady.liveJob(language: "ko", attendeeIDs: []) == nil)
    }

    @Test(arguments: [true, false])
    func aCrashThatLiveTextExplainsCostsNoAttempt(explained: Bool) async throws {
        let library = try Library(db: AppDatabase.inMemory())
        var recording = Recording(title: "x", meetingID: nil, startedAt: Date(), mode: .inPerson, language: "en",
                                  folderID: nil, attendeeIDs: [], audioDirectory: "/tmp", hasSystemTrack: false)
        recording.status = .queued
        try library.save(recording)
        let engine = CrashingEngine()
        let queue = ProcessingQueue(library: library, engine: engine) { self.context(isLiveOn: explained) }
        queue.liveExplainsCrash = { explained }
        queue.kick()
        await queue.worker?.value
        let after = try #require(library.recording(recording.id))
        #expect(after.status == .queued)
        #expect(after.attempts == (explained ? 0 : 1))
        // Not at once: live text begins again first.
        #expect(after.nextAttemptAt != nil)
        #expect(engine.jobs.withLock { $0.map(\.sharesEngine) } == [explained])
    }
}
