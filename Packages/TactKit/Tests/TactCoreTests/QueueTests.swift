import Foundation
import Testing
import TactEngineKit
@testable import TactCore

private struct FakeEngine: Engine {
    var fail = false
    var unreadable = false
    var text = "hello"
    /// Seconds to "transcribe" for, so a test can stop it midway.
    var delay: Double = 0
    func run(_ job: EngineJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult {
        if fail {
            throw EngineError.crashed
        }
        if unreadable {
            throw EngineError.unreadableAudio
        }
        progress(EngineProgress(stage: .transcribing, fraction: 0.5))
        if delay > 0 {
            try await Task.sleep(for: .seconds(delay))
        }
        return .meeting(MeetingResult(
            segments: [Segment(start: 0, end: 1, text: text, speaker: 0, track: .mic)],
            speakers: [Speaker(index: 0, personID: nil, unknownNumber: 1, embedding: [], talkTime: 1)],
            modelID: "fake",
            embeddingModelID: "fake"
        ))
    }
}

private final class Box<Value: Sendable>: @unchecked Sendable {
    var value: Value
    init(_ value: Value) {
        self.value = value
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

    @Test func editingTextRewritesTheFileInTheAppLanguage() async throws {
        let (library, _) = try makeLibrary()
        let r = try queuedRecording(in: library)
        let queue = ProcessingQueue(library: library, engine: FakeEngine()) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        queue.kick()
        await waitUntilIdle(queue, library: library)
        queue.appLanguage = .korean
        #expect(try queue.edit(r.id, lines: [0], text: "goodbye", languageName: "English"))
        let path = try #require(library.recording(r.id)?.exportPath)
        #expect(try String(contentsOfFile: path, encoding: .utf8).contains("**참석자 1**: goodbye"))
        try "mine".write(toFile: path, atomically: true, encoding: .utf8)
        #expect(try !queue.edit(r.id, lines: [0], text: "again", languageName: "English"))
        #expect(library.recording(r.id)?.result?.segments.map(\.text) == ["again"])
    }

    /// A file Tact can't read fails once, with a plain reason, instead of retrying.
    @Test func unreadableAudioFailsAtOnce() async throws {
        let (library, _) = try makeLibrary()
        let r = try queuedRecording(in: library)
        let queue = ProcessingQueue(library: library, engine: FakeEngine(unreadable: true)) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        queue.kick()
        await waitUntilIdle(queue, library: library)
        let failed = try #require(library.recording(r.id))
        #expect(failed.status == .failed)
        #expect(failed.attempts == 1)
        #expect(failed.lastError == "Tact can't read audio from this file.")
    }

    func queuedRecording(in library: Library, title: String = "Standup") throws -> Recording {
        var r = Recording(title: title, meetingID: nil, startedAt: Date(), mode: .inPerson, language: "en",
                          folderID: library.folders.first?.id, attendeeIDs: [], audioDirectory: "/tmp", hasSystemTrack: false)
        r.status = .queued
        try library.save(r)
        return r
    }

    /// A transcript that worked is kept even when its file can't be written, and isn't transcribed again.
    @Test func unwritableFolderKeepsTheTranscript() async throws {
        let library = try Library(db: AppDatabase.inMemory())
        try library.save(Folder(name: "Gone", path: "/dev/null/Transcripts", position: 0))
        let r = try queuedRecording(in: library)
        let queue = ProcessingQueue(library: library, engine: FakeEngine()) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        queue.kick()
        await waitUntilIdle(queue, library: library)
        let done = try #require(library.recording(r.id))
        #expect(done.status == .done)
        #expect(done.result != nil)
        #expect(done.attempts == 1)
        #expect(done.exportPath == nil)
        #expect(done.lastError != nil)
    }

    @Test func transcribeAgainRunsAFinishedTranscript() async throws {
        let (library, _) = try makeLibrary()
        let r = try queuedRecording(in: library)
        var engine = FakeEngine()
        let queue = ProcessingQueue(library: library, engine: engine) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        queue.kick()
        await waitUntilIdle(queue, library: library)
        #expect(library.recording(r.id)?.status == .done)
        engine.text = "second"
        let again = ProcessingQueue(library: library, engine: engine) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        again.transcribeNow(r.id)
        await waitUntilIdle(again, library: library)
        let done = try #require(library.recording(r.id))
        #expect(done.status == .done)
        #expect(done.result?.segments.first?.text == "second")
        let path = try #require(done.exportPath)
        #expect(try String(contentsOfFile: path, encoding: .utf8).contains("second"))
    }

    /// Transcribe again never overwrites a file Jay edited: the new transcript gets a file of its own.
    @Test func transcribeAgainKeepsAnEditedFile() async throws {
        let (library, _) = try makeLibrary()
        let r = try queuedRecording(in: library)
        let queue = ProcessingQueue(library: library, engine: FakeEngine()) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        queue.kick()
        await waitUntilIdle(queue, library: library)
        let first = try #require(library.recording(r.id)?.exportPath)
        try "my notes".write(toFile: first, atomically: true, encoding: .utf8)
        let again = ProcessingQueue(library: library, engine: FakeEngine(text: "second")) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        again.transcribeNow(r.id)
        await waitUntilIdle(again, library: library)
        let second = try #require(library.recording(r.id)?.exportPath)
        #expect(second != first)
        #expect(try String(contentsOfFile: first, encoding: .utf8) == "my notes")
        #expect(try String(contentsOfFile: second, encoding: .utf8).contains("second"))
    }

    @Test func stopEndsARunningTranscription() async throws {
        let (library, _) = try makeLibrary()
        let r = try queuedRecording(in: library)
        let queue = ProcessingQueue(library: library, engine: FakeEngine(delay: 30)) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        queue.kick()
        for _ in 0..<100 where library.recording(r.id)?.status != .processing {
            try await Task.sleep(for: .milliseconds(10))
        }
        queue.stop(r.id)
        await waitUntilIdle(queue, library: library)
        let stopped = try #require(library.recording(r.id))
        #expect(stopped.status == .waiting)
        #expect(stopped.waitReason == .manual)
        #expect(stopped.result == nil)
        #expect(stopped.attempts == 0)
    }

    /// With no model on disk, recordings wait in the queue instead of failing, and run once one is back.
    @Test func noModelKeepsRecordingsQueued() async throws {
        let (library, _) = try makeLibrary()
        let r = try queuedRecording(in: library)
        let ready = Box(false)
        let queue = ProcessingQueue(library: library, engine: FakeEngine()) {
            ready.value ? .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 }) : nil
        }
        queue.kick()
        try await Task.sleep(for: .milliseconds(50))
        #expect(library.recording(r.id)?.status == .queued)
        #expect(library.recording(r.id)?.attempts == 0)
        ready.value = true
        queue.kick()
        await waitUntilIdle(queue, library: library)
        #expect(library.recording(r.id)?.status == .done)
    }

    @Test func stopKeepsAQueuedRecordingForLater() throws {
        let (library, _) = try makeLibrary()
        let r = try queuedRecording(in: library)
        let queue = ProcessingQueue(library: library, engine: FakeEngine()) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        queue.stop(r.id)
        #expect(library.recording(r.id)?.status == .waiting)
    }

    @Test func deleteRemovesTheRecordingAndItsFiles() async throws {
        let (library, _) = try makeLibrary()
        let audio = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var r = try queuedRecording(in: library)
        r.audioDirectory = audio.path
        try library.save(r)
        let removed = Box<[String]>([])
        let queue = ProcessingQueue(library: library, engine: FakeEngine(), removeFile: { url in removed.value.append(url.path) }) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        queue.kick()
        await waitUntilIdle(queue, library: library)
        let file = try #require(library.recording(r.id)?.exportPath)
        try queue.delete(r.id)
        #expect(library.recording(r.id) == nil)
        #expect(removed.value.contains(audio.path))
        #expect(removed.value.contains(file))
    }

    @Test func renameMovesAndRewritesTheFile() async throws {
        let (library, folder) = try makeLibrary()
        let r = try queuedRecording(in: library)
        let queue = ProcessingQueue(library: library, engine: FakeEngine()) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        queue.kick()
        await waitUntilIdle(queue, library: library)
        let old = try #require(library.recording(r.id)?.exportPath)
        #expect(try queue.rename(r.id, to: "Design review", languageName: "en"))
        let new = try #require(library.recording(r.id)?.exportPath)
        #expect(new.hasPrefix(folder.path) && new.hasSuffix(" Design review.md"))
        #expect(!FileManager.default.fileExists(atPath: old))
        #expect(try String(contentsOfFile: new, encoding: .utf8).hasPrefix("# Design review"))
        #expect(library.recording(r.id)?.title == "Design review")
    }

    @Test func renameKeepsAnEditedFilesText() async throws {
        let (library, _) = try makeLibrary()
        let r = try queuedRecording(in: library)
        let queue = ProcessingQueue(library: library, engine: FakeEngine()) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        queue.kick()
        await waitUntilIdle(queue, library: library)
        let old = try #require(library.recording(r.id)?.exportPath)
        try "my notes".write(toFile: old, atomically: true, encoding: .utf8)
        #expect(try !queue.rename(r.id, to: "Design review", languageName: "en"))
        let new = try #require(library.recording(r.id)?.exportPath)
        #expect(try String(contentsOfFile: new, encoding: .utf8) == "my notes")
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
