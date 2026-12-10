import Foundation
import Testing
import TactEngineKit
@testable import TactCore

private struct FakeEngine: Engine {
    var fail = false
    func run(_ job: EngineJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult {
        if fail {
            throw EngineError.crashed
        }
        progress(EngineProgress(stage: .transcribing, fraction: 0.5))
        return .meeting(MeetingResult(
            segments: [Segment(start: 0, end: 1, text: "hello", speaker: 0, track: .mic)],
            speakers: [Speaker(index: 0, personID: nil, unknownNumber: 1, embedding: [], talkTime: 1)],
            modelID: "fake",
            embeddingModelID: "fake"
        ))
    }
}

@MainActor
@Suite struct ProcessingQueueTests {
    func makeLibrary() throws -> (Library, URL) {
        let library = try Library(db: AppDatabase.inMemory())
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try library.seedIfEmpty()
        try library.save(Folder(name: "Transcripts", path: folder.path, position: 0))
        return (library, folder)
    }

    func waitUntilIdle(_ queue: ProcessingQueue, library: Library) async {
        for _ in 0..<200 where library.recordings.contains(where: { $0.status == .processing || ($0.status == .queued && $0.nextAttemptAt == nil) }) {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test func transcribesAndExportsMarkdown() async throws {
        let (library, folder) = try makeLibrary()
        var r = Recording(title: "Standup", meetingID: nil, startedAt: Date(), mode: .inPerson, language: "en",
                          folderID: library.folders.first?.id, attendeeIDs: [], audioDirectory: "/tmp", hasSystemTrack: false)
        r.status = .queued
        try library.save(r)
        let queue = ProcessingQueue(library: library, engine: FakeEngine()) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        queue.kick()
        await waitUntilIdle(queue, library: library)
        let done = try #require(library.recording(r.id))
        #expect(done.status == .done)
        let path = try #require(done.exportPath)
        #expect(path.hasPrefix(folder.path))
        #expect(try String(contentsOfFile: path, encoding: .utf8).contains("**Speaker 1**: hello"))
    }

    @Test func failedJobIsRetriedLater() async throws {
        let (library, _) = try makeLibrary()
        var r = Recording(title: "x", meetingID: nil, startedAt: Date(), mode: .inPerson, language: "en",
                          folderID: nil, attendeeIDs: [], audioDirectory: "/tmp", hasSystemTrack: false)
        r.status = .queued
        try library.save(r)
        let queue = ProcessingQueue(library: library, engine: FakeEngine(fail: true)) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        queue.kick()
        await waitUntilIdle(queue, library: library)
        let failed = try #require(library.recording(r.id))
        #expect(failed.status == .queued)
        #expect(failed.attempts == 1)
        #expect(failed.nextAttemptAt != nil)
    }

    @Test func hotwordsAreTheAttendeesNamesWithoutTheDefaultMe() throws {
        let (library, _) = try makeLibrary()
        let me = try #require(library.people.first { $0.isMe })
        let minsu = Person(name: "김민수", colorIndex: 0)
        try library.save(minsu)
        let queue = ProcessingQueue(library: library, engine: FakeEngine()) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        let r = Recording(title: "x", meetingID: nil, startedAt: Date(), mode: .inPerson, language: "ko",
                          folderID: nil, attendeeIDs: [me.id, minsu.id, UUID()], audioDirectory: "/tmp", hasSystemTrack: false)
        #expect(queue.hotwords(for: r) == ["김민수"])
    }
}

@MainActor
@Suite struct LibraryTests {
    @Test func editorSaveAfterDeleteDoesNotBringItBack() throws {
        let library = try Library(db: AppDatabase.inMemory())
        var person = Person(name: "Dana", colorIndex: 1)
        try library.save(person)
        try library.delete(person)
        person.name = "Dana K"
        try library.update(person)
        #expect(library.people.isEmpty)
    }
}
