import Foundation
import Testing
import TactEngineKit
@testable import TactCore

private struct FakeEngine: Engine {
    var fail = false
    var unreadable = false
    var text = "hello"
    var track = TrackKind.mic
    /// Seconds to "transcribe" for, so a test can stop it midway.
    var delay: Double = 0
    /// Stopping kills it instead of ending it cleanly.
    var crashesWhenStopped = false
    var embedding: [Float] = []
    var jobs = Box<[MeetingJob]>([])
    func run(_ job: EngineJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult {
        if fail {
            throw EngineError.crashed
        }
        if unreadable {
            throw EngineError.unreadableAudio
        }
        progress(EngineProgress(stage: .transcribing, fraction: 0.5))
        if case .transcribeMeeting(let meeting) = job {
            jobs.value.append(meeting)
        }
        if delay > 0 {
            do {
                try await Task.sleep(for: .seconds(delay))
            } catch {
                throw crashesWhenStopped ? EngineError.crashed : error
            }
        }
        return .meeting(MeetingResult(
            segments: [Segment(start: 0, end: 1, text: text, speaker: 0, track: track)],
            speakers: [Speaker(index: 0, personID: nil, unknownNumber: 1, embedding: embedding, talkTime: 1)],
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
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try library.seedIfEmpty()
        try library.save(Folder(name: "Transcripts", path: folder.path, position: 0))
        return (library, folder)
    }

    /// A transcript made again is in the library before its file is written: the one being made now ends with that.
    func waitUntilIdle(_ queue: ProcessingQueue, library: Library) async {
        let worker = queue.worker
        let busy = { (recording: Recording) in
            recording.status == .processing || (recording.status == .queued && recording.nextAttemptAt == nil)
        }
        for _ in 0..<200 where library.recordings.contains(where: busy) {
            try? await Task.sleep(for: .milliseconds(10))
        }
        await worker?.value
    }

    @Test func transcribesAndExportsMarkdown() async throws {
        let (library, folder) = try makeLibrary()
        var recording = Recording(title: "Standup", meetingID: nil, startedAt: Date(), mode: .inPerson, language: "en",
                          folderID: library.folders.first?.id, attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: false)
        recording.status = .queued
        try library.save(recording)
        let queue = ProcessingQueue(library: library, engine: FakeEngine()) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        queue.kick()
        await waitUntilIdle(queue, library: library)
        let done = try #require(library.recording(recording.id))
        #expect(done.status == .done)
        let path = try #require(done.exportPath)
        #expect(path.hasPrefix(folder.path))
        #expect(try String(contentsOfFile: path, encoding: .utf8).contains("**Speaker 1**: hello"))
    }

    @Test func aPreparedEncoderReachesTheJob() async throws {
        let (library, _) = try makeLibrary()
        var recording = Recording(title: "x", meetingID: nil, startedAt: Date(), mode: .inPerson, language: "en",
                          folderID: nil, attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: false)
        recording.status = .queued
        try library.save(recording)
        let engine = FakeEngine()
        let queue = ProcessingQueue(library: library, engine: engine) {
            .init(modelID: "fake", modelDirectory: "/m", encoderDirectory: "/m/coreml-encoder", languageName: { $0 })
        }
        queue.kick()
        await waitUntilIdle(queue, library: library)
        #expect(engine.jobs.value.first?.encoderDirectory == "/m/coreml-encoder")
    }

    @Test func failedJobIsRetriedLater() async throws {
        let (library, _) = try makeLibrary()
        var recording = Recording(title: "x", meetingID: nil, startedAt: Date(), mode: .inPerson, language: "en",
                          folderID: nil, attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: false)
        recording.status = .queued
        try library.save(recording)
        let queue = ProcessingQueue(library: library, engine: FakeEngine(fail: true)) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        queue.kick()
        await waitUntilIdle(queue, library: library)
        let failed = try #require(library.recording(recording.id))
        #expect(failed.status == .queued)
        #expect(failed.attempts == 1)
        #expect(failed.nextAttemptAt != nil)
    }

    @Test func editingTextRewritesTheFileInTheAppLanguage() async throws {
        let (library, _) = try makeLibrary()
        let recording = try queuedRecording(in: library)
        let queue = ProcessingQueue(library: library, engine: FakeEngine()) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        queue.kick()
        await waitUntilIdle(queue, library: library)
        queue.appLanguage = .korean
        #expect(try queue.edit(recording.id, lines: [0], text: "goodbye", languageName: "English"))
        let path = try #require(library.recording(recording.id)?.exportPath)
        #expect(try String(contentsOfFile: path, encoding: .utf8).contains("**참여자 1**: goodbye"))
        try "mine".write(toFile: path, atomically: true, encoding: .utf8)
        #expect(try !queue.edit(recording.id, lines: [0], text: "again", languageName: "English"))
        #expect(library.recording(recording.id)?.result?.segments.map(\.text) == ["again"])
    }

    /// A file Tact can't read fails once, with a plain reason, instead of retrying.
    @Test func unreadableAudioFailsAtOnce() async throws {
        let (library, _) = try makeLibrary()
        let recording = try queuedRecording(in: library)
        let queue = ProcessingQueue(library: library, engine: FakeEngine(unreadable: true)) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        queue.kick()
        await waitUntilIdle(queue, library: library)
        let failed = try #require(library.recording(recording.id))
        #expect(failed.status == .failed)
        #expect(failed.attempts == 1)
        #expect(failed.lastError == "Tact can't read audio from this file.")
    }

    func queuedRecording(in library: Library, title: String = "Standup") throws -> Recording {
        var recording = Recording(title: title, meetingID: nil, startedAt: Date(), mode: .inPerson, language: "en",
                          folderID: library.folders.first?.id, attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: false)
        recording.status = .queued
        try library.save(recording)
        return recording
    }

    /// A transcript that worked is kept even when its file can't be written, and isn't transcribed again.
    @Test func unwritableFolderKeepsTheTranscript() async throws {
        let library = try Library(db: AppDatabase.inMemory())
        try library.save(Folder(name: "Gone", path: "/dev/null/Transcripts", position: 0))
        let recording = try queuedRecording(in: library)
        let queue = ProcessingQueue(library: library, engine: FakeEngine()) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        queue.kick()
        await waitUntilIdle(queue, library: library)
        let done = try #require(library.recording(recording.id))
        #expect(done.status == .done)
        #expect(done.result != nil)
        #expect(done.exportPath == nil)
        #expect(done.fileNotSaved)
    }

    /// A folder renamed in Finder isn't made again; once it is back, the file is written.
    @Test func aMissingFolderIsReportedAndTriedAgain() async throws {
        let (library, folder) = try makeLibrary()
        let away = folder.appendingPathExtension("away")
        try FileManager.default.moveItem(at: folder, to: away)
        let recording = try queuedRecording(in: library)
        let queue = ProcessingQueue(library: library, engine: FakeEngine()) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        queue.kick()
        await waitUntilIdle(queue, library: library)
        #expect(library.recording(recording.id)?.fileNotSaved == true)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        try FileManager.default.moveItem(at: away, to: folder)
        await queue.saveMissingFiles { $0 }.value
        #expect(library.recording(recording.id)?.fileNotSaved == false)
        #expect(library.recording(recording.id)?.exportPath?.hasPrefix(folder.path) == true)
    }

    /// A transcript whose file was moved away in Finder keeps its name; the next one gets another.
    @Test func twoTranscriptsNeverShareAFile() async throws {
        let (library, folder) = try makeLibrary()
        let queue = ProcessingQueue(library: library, engine: FakeEngine()) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        let first = try queuedRecording(in: library)
        queue.kick()
        await waitUntilIdle(queue, library: library)
        let path = try #require(library.recording(first.id)?.exportPath)
        try FileManager.default.moveItem(atPath: path, toPath: folder.appendingPathComponent("elsewhere.md").path)
        let second = try queuedRecording(in: library)
        queue.kick()
        await waitUntilIdle(queue, library: library)
        #expect(library.recording(second.id)?.exportPath != path)
    }

    /// The names a user gave survive transcribing again, and a failure leaves the old transcript done.
    @Test func transcribingAgainKeepsNamesAndSurvivesFailure() async throws {
        let (library, _) = try makeLibrary()
        let jisoo = Person(name: "지수", colorIndex: 1)
        try library.save(jisoo)
        let recording = try queuedRecording(in: library)
        let engine = FakeEngine(embedding: [1, 0])
        let queue = ProcessingQueue(library: library, engine: engine) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        queue.kick()
        await waitUntilIdle(queue, library: library)
        try queue.relabel(recording.id, speaker: 0, as: jisoo.id, languageName: "English")
        try queue.transcribeNow(recording.id)
        await waitUntilIdle(queue, library: library)
        #expect(engine.jobs.value.last?.voiceprints == [Voiceprint(personID: jisoo.id, embedding: [1, 0], embeddingModelID: "fake")])

        let broken = ProcessingQueue(library: library, engine: FakeEngine(unreadable: true)) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        try broken.transcribeNow(recording.id)
        await waitUntilIdle(broken, library: library)
        let kept = try #require(library.recording(recording.id))
        #expect(kept.status == .done)
        #expect(kept.result?.segments.count == 1)
        #expect(kept.lastError == "Couldn't transcribe again: Tact can't read audio from this file.")
        #expect(!kept.fileNotSaved)
    }

    /// Stop is a stop, even when the engine had to be killed for it.
    @Test func stopNeverStartsAgain() async throws {
        let (library, _) = try makeLibrary()
        let recording = try queuedRecording(in: library)
        let queue = ProcessingQueue(library: library, engine: FakeEngine(delay: 30, crashesWhenStopped: true)) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        queue.kick()
        for _ in 0..<100 where library.recording(recording.id)?.status != .processing {
            try await Task.sleep(for: .milliseconds(10))
        }
        queue.stop(recording.id)
        await waitUntilIdle(queue, library: library)
        let stopped = try #require(library.recording(recording.id))
        #expect(stopped.status == .waiting)
        #expect(stopped.attempts == 0)
        #expect(stopped.lastError == nil)
    }

    /// "On return" after a night switched off: there is no wake to wait for.
    @Test func onReturnRunsAfterLaunch() async throws {
        let (library, _) = try makeLibrary()
        var recording = try queuedRecording(in: library)
        recording.status = .waiting
        recording.waitReason = .onReturn
        try library.save(recording)
        let queue = ProcessingQueue(library: library, engine: FakeEngine()) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        queue.start()
        await waitUntilIdle(queue, library: library)
        #expect(library.recording(recording.id)?.status == .done)
    }

    @Test func userIsBackQueuesOnlyWhatWaitedForThat() throws {
        let (library, _) = try makeLibrary()
        for reason in [Recording.WaitReason.onReturn, .manual] {
            var recording = try queuedRecording(in: library, title: reason.rawValue)
            recording.status = .waiting
            recording.waitReason = reason
            try library.save(recording)
        }
        ProcessingQueue(library: library, engine: FakeEngine()) { nil }.userIsBack()
        #expect(library.recordings.filter { $0.status == .queued }.map(\.title) == ["onReturn"])
    }

    /// Changing a person's name changes it in the files that have it.
    @Test func renamingAPersonRewritesTheirFiles() async throws {
        let (library, _) = try makeLibrary()
        var jisoo = Person(name: "Jiso", colorIndex: 1)
        try library.save(jisoo)
        let recording = try queuedRecording(in: library)
        let queue = ProcessingQueue(library: library, engine: FakeEngine()) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        queue.kick()
        await waitUntilIdle(queue, library: library)
        try queue.relabel(recording.id, speaker: 0, as: jisoo.id, languageName: "English")
        jisoo.name = "Jisoo"
        try library.update(jisoo)
        queue.rewriteFiles(naming: jisoo.id) { $0 }
        try await Task.sleep(for: .milliseconds(50))
        let path = try #require(library.recording(recording.id)?.exportPath)
        #expect(try String(contentsOfFile: path, encoding: .utf8).contains("**Jisoo**: hello"))
    }

    @Test func transcribeAgainRunsAFinishedTranscript() async throws {
        let (library, _) = try makeLibrary()
        let recording = try queuedRecording(in: library)
        var engine = FakeEngine()
        let queue = ProcessingQueue(library: library, engine: engine) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        queue.kick()
        await waitUntilIdle(queue, library: library)
        #expect(library.recording(recording.id)?.status == .done)
        engine.text = "second"
        let again = ProcessingQueue(library: library, engine: engine) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        try again.transcribeNow(recording.id)
        await waitUntilIdle(again, library: library)
        let done = try #require(library.recording(recording.id))
        #expect(done.status == .done)
        #expect(done.result?.segments.first?.text == "second")
        let path = try #require(done.exportPath)
        #expect(try String(contentsOfFile: path, encoding: .utf8).contains("second"))
    }

    /// Transcribe again never overwrites a file the user edited: the new transcript gets a file of its own.
    @Test func transcribeAgainKeepsAnEditedFile() async throws {
        let (library, _) = try makeLibrary()
        let recording = try queuedRecording(in: library)
        let queue = ProcessingQueue(library: library, engine: FakeEngine()) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        queue.kick()
        await waitUntilIdle(queue, library: library)
        let first = try #require(library.recording(recording.id)?.exportPath)
        try "my notes".write(toFile: first, atomically: true, encoding: .utf8)
        let again = ProcessingQueue(library: library, engine: FakeEngine(text: "second")) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        try again.transcribeNow(recording.id)
        await waitUntilIdle(again, library: library)
        let second = try #require(library.recording(recording.id)?.exportPath)
        #expect(second != first)
        #expect(try String(contentsOfFile: first, encoding: .utf8) == "my notes")
        #expect(try String(contentsOfFile: second, encoding: .utf8).contains("second"))
    }

    @Test func stopEndsARunningTranscription() async throws {
        let (library, _) = try makeLibrary()
        let recording = try queuedRecording(in: library)
        let queue = ProcessingQueue(library: library, engine: FakeEngine(delay: 30)) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        queue.kick()
        for _ in 0..<100 where library.recording(recording.id)?.status != .processing {
            try await Task.sleep(for: .milliseconds(10))
        }
        queue.stop(recording.id)
        await waitUntilIdle(queue, library: library)
        let stopped = try #require(library.recording(recording.id))
        #expect(stopped.status == .waiting)
        #expect(stopped.waitReason == .manual)
        #expect(stopped.result == nil)
        #expect(stopped.attempts == 0)
    }

    /// With no model on disk, recordings wait in the queue instead of failing, and run once one is back.
    @Test func noModelKeepsRecordingsQueued() async throws {
        let (library, _) = try makeLibrary()
        let recording = try queuedRecording(in: library)
        let ready = Box(false)
        let queue = ProcessingQueue(library: library, engine: FakeEngine()) {
            ready.value ? .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 }) : nil
        }
        queue.kick()
        try await Task.sleep(for: .milliseconds(50))
        #expect(library.recording(recording.id)?.status == .queued)
        #expect(library.recording(recording.id)?.attempts == 0)
        ready.value = true
        queue.kick()
        await waitUntilIdle(queue, library: library)
        #expect(library.recording(recording.id)?.status == .done)
    }

    @Test func stopKeepsAQueuedRecordingForLater() throws {
        let (library, _) = try makeLibrary()
        let recording = try queuedRecording(in: library)
        let queue = ProcessingQueue(library: library, engine: FakeEngine()) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        queue.stop(recording.id)
        #expect(library.recording(recording.id)?.status == .waiting)
    }

    @Test func deleteRemovesTheRecordingAndItsFiles() async throws {
        let (library, _) = try makeLibrary()
        let audio = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var recording = try queuedRecording(in: library)
        recording.audioDirectory = audio.path
        try library.save(recording)
        let removed = Box<[String]>([])
        let queue = ProcessingQueue(
            library: library,
            engine: FakeEngine(),
            removeFile: { url in removed.value.append(url.path); return nil },
            context: { .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 }) }
        )
        queue.kick()
        await waitUntilIdle(queue, library: library)
        let file = try #require(library.recording(recording.id)?.exportPath)
        try queue.delete(recording.id)
        #expect(library.recording(recording.id) == nil)
        #expect(removed.value.contains(audio.path))
        #expect(removed.value.contains(file))
    }

    @Test func deleteSaysWhenTheFileCouldNotGoToTheTrash() async throws {
        let (library, _) = try makeLibrary()
        let recording = try queuedRecording(in: library)
        let queue = ProcessingQueue(
            library: library,
            engine: FakeEngine(),
            removeFile: { _ in throw CocoaError(.featureUnsupported) },
            context: { .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 }) }
        )
        queue.kick()
        await waitUntilIdle(queue, library: library)
        let file = try #require(library.recording(recording.id)?.exportPath)
        #expect(try queue.delete(recording.id)?.left?.path == file)
        #expect(library.recording(recording.id) == nil)
    }

    @Test func renameMovesAndRewritesTheFile() async throws {
        let (library, folder) = try makeLibrary()
        let recording = try queuedRecording(in: library)
        let queue = ProcessingQueue(library: library, engine: FakeEngine()) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        queue.kick()
        await waitUntilIdle(queue, library: library)
        let old = try #require(library.recording(recording.id)?.exportPath)
        #expect(try queue.rename(recording.id, to: "Design review", languageName: "en"))
        let new = try #require(library.recording(recording.id)?.exportPath)
        #expect(new.hasPrefix(folder.path) && new.hasSuffix(" Design review.md"))
        #expect(!FileManager.default.fileExists(atPath: old))
        #expect(try String(contentsOfFile: new, encoding: .utf8).hasPrefix("# Design review"))
        #expect(library.recording(recording.id)?.title == "Design review")
    }

    @Test func renameLeavesAnEditedFileAsItIs() async throws {
        let (library, _) = try makeLibrary()
        let recording = try queuedRecording(in: library)
        let queue = ProcessingQueue(library: library, engine: FakeEngine()) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        queue.kick()
        await waitUntilIdle(queue, library: library)
        let old = try #require(library.recording(recording.id)?.exportPath)
        try "my notes".write(toFile: old, atomically: true, encoding: .utf8)
        #expect(try !queue.rename(recording.id, to: "Design review", languageName: "en"))
        #expect(library.recording(recording.id)?.exportPath == old)
        #expect(try String(contentsOfFile: old, encoding: .utf8) == "my notes")
    }

    @Test func hotwordsAreTheAttendeesNamesWithoutTheDefaultMe() throws {
        let (library, _) = try makeLibrary()
        let me = try #require(library.people.first { $0.isMe })
        let minsu = Person(name: "김민수", colorIndex: 0)
        try library.save(minsu)
        let queue = ProcessingQueue(library: library, engine: FakeEngine()) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        let recording = Recording(title: "x", meetingID: nil, startedAt: Date(), mode: .inPerson, language: "ko",
                          folderID: nil, attendeeIDs: [me.id, minsu.id, UUID()], audioDirectory: "/nowhere", hasSystemTrack: false)
        #expect(queue.hotwords(attendees: recording.attendeeIDs) == ["김민수"])
        // The glossary's words come after, once each.
        #expect(queue.hotwords(attendees: recording.attendeeIDs, words: ["올거나이즈", "김민수"]) == ["김민수", "올거나이즈"])
    }
}

@MainActor
@Suite struct LibraryTests {
    /// Recordings change one at a time; the list must still match what is on disk.
    @Test func recordingsStayNewestFirst() throws {
        let db = try AppDatabase.inMemory()
        let library = Library(db: db)
        let recordings = [20.0, 30, 10].map {
            Recording(title: "\($0)", meetingID: nil, startedAt: Date(timeIntervalSince1970: $0), mode: .online, language: "ko",
                      folderID: nil, attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: false)
        }
        for recording in recordings {
            try library.save(recording)
        }
        try library.update(recordings[0].id) { $0.title = "renamed" }
        #expect(library.recordings.map(\.title) == ["30.0", "renamed", "10.0"])
        try library.delete(recordings[1])
        #expect(library.recordings.map(\.title) == ["renamed", "10.0"])
        #expect(Library(db: db).recordings == library.recordings)
    }

    @Test func editorSaveAfterDeleteDoesNotBringItBack() throws {
        let library = try Library(db: AppDatabase.inMemory())
        var person = Person(name: "Dana", colorIndex: 1)
        try library.save(person)
        try library.delete(person)
        person.name = "Dana K"
        try library.update(person)
        #expect(library.people.isEmpty)
    }

    @Test func pluginsKeepTheirOrderAndGetFreeNames() throws {
        let db = try AppDatabase.inMemory()
        let library = Library(db: db)
        #expect(library.plugins.isEmpty)
        for position in [1, 0] {
            let name = Plugin.freeName("API connection", among: library.plugins.map(\.name))
            try library.save(Plugin(name: name, kind: .api, position: position))
        }
        #expect(library.plugins.map(\.name) == ["API connection 2", "API connection"])
        #expect(Plugin.freeName("API connection", among: library.plugins.map(\.name)) == "API connection 3")
        try library.delete(library.plugins[0])
        #expect(Library(db: db).plugins.map(\.name) == ["API connection"])
    }
}

extension ProcessingQueueTests {
    /// Told once it is given up: after the last try, or at once when another would fail the same way.
    @Test(arguments: [(1, false, 0), (QueuePolicy.maxAttempts - 1, false, 0), (QueuePolicy.maxAttempts, false, 1), (1, true, 1)])
    func failureIsToldOnceGivenUp(_ attempt: Int, _ unreadable: Bool, _ times: Int) async throws {
        let (library, _) = try makeLibrary()
        var recording = try queuedRecording(in: library)
        recording.attempts = attempt - 1
        try library.save(recording)
        let queue = ProcessingQueue(library: library, engine: FakeEngine(fail: !unreadable, unreadable: unreadable)) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        var told: [String] = []
        queue.onFailure = { _, reason in told.append(reason) }
        queue.kick()
        await waitUntilIdle(queue, library: library)
        let reason = try #require(library.recording(recording.id)?.lastError)
        #expect(told == Array(repeating: reason, count: times))
    }

    /// The engine is told "auto"; everything after it gets the language that was spoken.
    @Test func anAutomaticLanguageIsReadFromTheTranscript() async throws {
        let (library, _) = try makeLibrary()
        var recording = Recording(title: "x", meetingID: nil, startedAt: Date(), mode: .inPerson, language: SpokenLanguage.auto,
                          folderID: library.folders.first?.id, attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: false)
        recording.status = .queued
        try library.save(recording)
        let engine = FakeEngine(text: "오늘 회의에서는 다음 분기 예산을 먼저 이야기하고 일정을 정하겠습니다.")
        let queue = ProcessingQueue(library: library, engine: engine) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { "<\($0)>" })
        }
        var named: String?
        queue.onExport = { _, name in named = name }
        queue.kick()
        await waitUntilIdle(queue, library: library)
        #expect(engine.jobs.value.first?.language == "auto")
        #expect(engine.jobs.value.first?.fallbackLanguage == "en")
        let done = try #require(library.recording(recording.id))
        #expect(done.language == "ko")
        #expect(named == "<ko>")
        let path = try #require(done.exportPath)
        #expect(try String(contentsOfFile: path, encoding: .utf8).contains("<ko>"))
    }

    /// Automatic wasn't sure, and kept what the Mac played.
    @Test(arguments: [(TrackKind.system, MeetingMode.online, "Online"), (.mic, .inPerson, "In person")])
    func wordsFromTheOtherSideMakeItOnline(_ track: TrackKind, _ mode: MeetingMode, _ title: String) async throws {
        let (library, _) = try makeLibrary()
        var recording = Recording(title: "x", meetingID: nil, startedAt: Date(), mode: .inPerson, language: "en",
                          folderID: library.folders.first?.id, attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: true)
        recording.modePicked = false
        recording.status = .queued
        try library.save(recording)
        let engine = FakeEngine(track: track)
        let queue = ProcessingQueue(library: library, engine: engine) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        queue.kick()
        await waitUntilIdle(queue, library: library)
        #expect(engine.jobs.value.first?.tracks.map(\.kind) == [.mic, .system])
        let done = try #require(library.recording(recording.id))
        #expect(done.mode == mode)
        #expect(done.hasSystemTrack)
        let path = try #require(done.exportPath)
        #expect(try String(contentsOfFile: path, encoding: .utf8).contains(title))
    }
}
