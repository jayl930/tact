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
        let job = try #require(ready.liveJob(language: "ko", attendeeIDs: [minsu.id], mode: .hybrid))
        #expect(job.language == "ko")
        #expect(job.modelDirectory == "/m")
        #expect(job.encoderDirectory == "/m/e")
        #expect(job.hotwords == ["김민수", "올거나이즈"])
        let notReady = ProcessingQueue(library: library, engine: CrashingEngine()) { nil }
        #expect(notReady.liveJob(language: "ko", attendeeIDs: [], mode: .hybrid) == nil)
    }

    @Test func liveTextLooksForTheVoicesOfTheTranscript() throws {
        let library = try Library(db: AppDatabase.inMemory())
        let me = Person(name: "나", colorIndex: 0, isMe: true)
        try library.save(me)
        let minsu = Person(name: "김민수", colorIndex: 0)
        try library.save(minsu)
        try library.save(VoiceClip(personID: minsu.id, source: "test", duration: 5, embedding: [0, 1], embeddingModelID: "m"))
        let queue = ProcessingQueue(library: library, engine: CrashingEngine()) { self.context(isLiveOn: true) }
        let listed = try #require(queue.liveJob(language: "ko", attendeeIDs: [minsu.id, UUID()], mode: .hybrid))
        #expect(listed.voiceprints.map(\.personID) == [minsu.id])
        #expect(listed.voiceprints == library.voiceprints)
        #expect(listed.expectedPeople == [minsu.id, me.id])
        #expect(!listed.micIsMe)
        // Nobody listed: everyone. Only online is the microphone the user's alone.
        for mode in MeetingMode.allCases {
            let open = try #require(queue.liveJob(language: "ko", attendeeIDs: [], mode: mode))
            #expect(open.expectedPeople.isEmpty)
            #expect(open.micIsMe == (mode == .online))
        }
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
