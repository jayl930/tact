import Foundation
import Testing
import TactEngineKit
@testable import TactCore

private struct IdleEngine: Engine {
    func run(_ job: EngineJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult {
        throw EngineError.cancelled
    }
}

@MainActor
@Suite struct TypingJobTests {
    private func queue(usesHotwords: Bool = true) throws -> ProcessingQueue {
        let library = try Library(db: AppDatabase.inMemory())
        let minsu = Person(name: "김민수", colorIndex: 0)
        try library.save(minsu)
        try library.save(VoiceClip(personID: minsu.id, source: "test", duration: 5, embedding: [0, 1], embeddingModelID: "m"))
        return ProcessingQueue(library: library, engine: IdleEngine()) {
            .init(modelID: "fake", modelDirectory: "/m", encoderDirectory: "/m/e", languageName: { $0 },
                  words: ["올거나이즈"], usesHotwords: usesHotwords)
        }
    }

    @Test func usesTheModelAndTheGlossaryAndLooksForNobody() throws {
        let job = try #require(try queue().typingJob(language: "auto"))
        #expect(job.purpose == .typing)
        #expect(job.language == "auto")
        #expect(job.modelDirectory == "/m")
        #expect(job.encoderDirectory == "/m/e")
        #expect(job.hotwords == ["올거나이즈"])
        #expect(job.voiceprints.isEmpty)
        #expect(job.expectedPeople.isEmpty)
    }

    @Test func aModelWithoutHotwordsGetsNone() throws {
        let job = try #require(try queue(usesHotwords: false).typingJob(language: "ko"))
        #expect(job.hotwords.isEmpty)
    }

    @Test func thereIsNoneWhileNoModelIsReady() throws {
        let library = try Library(db: AppDatabase.inMemory())
        let queue = ProcessingQueue(library: library, engine: IdleEngine()) { nil }
        #expect(queue.typingJob(language: "ko") == nil)
    }
}
