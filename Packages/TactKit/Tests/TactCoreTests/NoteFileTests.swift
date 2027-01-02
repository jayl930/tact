import Foundation
import GRDB
import os
@testable import TactCore
import TactEngineKit
import Testing

/// Hears the same every time.
private struct FakeEngine: Engine {
    let transcript: MeetingResult
    func run(_ job: EngineJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult {
        .meeting(transcript)
    }
}

/// Each line is another speaker's.
private func transcript(_ lines: [String]) -> MeetingResult {
    MeetingResult(
        segments: lines.enumerated().map { Segment(start: Double($0), end: Double($0) + 1, text: $1, speaker: $0, track: .mic) },
        speakers: lines.indices.map { Speaker(index: $0, personID: nil, unknownNumber: $0 + 1, embedding: [], talkTime: 1) },
        modelID: "m", embeddingModelID: "e"
    )
}

/// What happens to the files of notes: in a folder that is somewhere else now, only in iCloud, or edited outside Tact.
@MainActor
@Suite struct NoteFileTests {
    private let library: Library
    private let queue: ProcessingQueue
    private let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    /// Whether every file that exists is only in iCloud.
    private let inCloud = OSAllocatedUnfairLock(initialState: false)

    init() throws {
        library = try Library(db: AppDatabase.inMemory())
        queue = ProcessingQueue(library: library, engine: FakeEngine(transcript: transcript(["새로 들은 말"])),
                                exporter: TranscriptExporter(isOnlyInCloud: { [inCloud] _ in inCloud.withLock { $0 } })) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
    }

    private func folder(_ name: String) throws -> Folder {
        let place = base.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let folder = Folder(name: name, path: place.path, position: library.folders.count)
        try library.save(folder)
        return folder
    }

    private func note(_ title: String, in folder: Folder) throws -> Recording.ID {
        var recording = Recording(title: title, meetingID: nil, startedAt: Date(timeIntervalSince1970: 0), mode: .inPerson,
                                  language: "ko", folderID: folder.id, attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: false)
        recording.status = .done
        recording.result = transcript(["포스트맨 회의", "네"])
        try library.save(recording)
        queue.export(recording.id, languageName: "")
        return recording.id
    }

    private func path(of id: Recording.ID) throws -> String { try #require(library.recording(id)?.exportPath) }

    private func text(at path: String) throws -> String { try String(contentsOfFile: path, encoding: .utf8) }

    // MARK: A folder that is somewhere else

    /// A Korean name can be put together in two ways, and is the same.
    @Test(arguments: [false, true])
    func aMovedFoldersFilesAreStillTacts(decomposed: Bool) throws {
        let old = try folder("회의록")
        let moved = try note("주간", in: old)
        let gone = try note("예산", in: old)
        let beside = try note("일정", in: folder("회의록2"))
        let summary = old.path + "/요약/주간.md"
        try FileManager.default.createDirectory(atPath: old.path + "/요약", withIntermediateDirectories: true)
        try "요약".write(toFile: summary, atomically: true, encoding: .utf8)
        try library.update(moved) {
            $0.summaryPath = summary
            $0.summaryHash = "hash"
        }
        let (name, missing, other) = try ((path(of: moved) as NSString).lastPathComponent, path(of: gone), library.recording(beside))
        let hash = library.recording(moved)?.exportHash
        try FileManager.default.removeItem(atPath: missing)
        let new = base.appendingPathComponent("새 회의록").path
        try FileManager.default.moveItem(atPath: old.path, toPath: new)

        try library.filesMoved(from: decomposed ? old.path.decomposedStringWithCanonicalMapping : old.path, to: new)
        let recording = try #require(library.recording(moved))
        #expect(recording.exportPath == new + "/" + name && recording.exportBookmark != nil)
        #expect(recording.exportHash == hash && hash != nil)
        #expect(recording.summaryPath == new + "/요약/주간.md" && recording.summaryBookmark != nil)
        #expect(recording.summaryHash == "hash")
        #expect(try path(of: gone) == missing)
        #expect(library.recording(beside) == other)

        // Still Tact's to write.
        #expect(try queue.edit(moved, lines: [1], text: "바뀐 말", languageName: ""))
        #expect(try text(at: new + "/" + name).contains("바뀐 말"))
    }

    // MARK: A file that has to be looked for

    /// That takes minutes in a large folder. The transcript is saved by then, and the next one is made.
    @Test func aNewTranscriptDoesNotWaitForItsFile() async throws {
        let place = try folder("회의록")
        let (id, next) = try (note("주간", in: place), note("예산", in: place))
        // Moved as git does it: another file with the same text.
        let (path, moved) = try (path(of: id), place.url.appendingPathComponent("옮긴 주간.md"))
        let before = try text(at: path)
        try before.write(to: moved, atomically: true, encoding: .utf8)
        try FileManager.default.removeItem(atPath: path)
        let (looking, found) = AsyncStream.makeStream(of: Void.self)
        library.fileScan = FileScan(folders: Set(library.folders.map(\.url.standardizedFileURL.path)), date: Date(), files: Task {
            for await _ in looking {}
            return [FileKind.transcript.mark(id): [moved]]
        })
        try queue.transcribeNow(id)
        let worker = queue.worker
        try queue.transcribeNow(next)
        let isNew = { [library] (id: Recording.ID) in library.recording(id)?.result?.segments.map(\.text) == ["새로 들은 말"] }
        for _ in 0..<300 where !isNew(id) || !isNew(next) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(isNew(id) && isNew(next))
        #expect(library.recording(id)?.exportPath == path)

        // Found, it is left to whoever moved it, and the new transcript gets a file of its own.
        found.finish()
        await worker?.value
        let new = try self.path(of: id)
        #expect(new != moved.path)
        #expect(try text(at: new).contains("새로 들은 말"))
        #expect(try String(contentsOf: moved, encoding: .utf8) == before)
    }

    // MARK: Only in iCloud

    @Test func aFileOnlyInCloudIsWrittenOnceItIsHere() async throws {
        let place = try folder("회의록")
        let id = try note("주간", in: place)
        let (path, hash) = try (path(of: id), library.recording(id)?.exportHash)
        let before = try text(at: path)
        inCloud.withLock { $0 = true }
        try queue.transcribeNow(id)
        await queue.worker?.value
        let waiting = try #require(library.recording(id))
        #expect(waiting.status == .done && waiting.result?.segments.map(\.text) == ["새로 들은 말"])
        // Still the one file, as it was, and still known as Tact's.
        #expect(waiting.exportPath == path && waiting.exportHash == hash && waiting.fileNotSaved)
        #expect(try text(at: path) == before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: place.path).count == 1)

        inCloud.withLock { $0 = false }
        await queue.saveMissingFiles { $0 }.value
        #expect(library.recording(id)?.lastError == nil)
        #expect(try text(at: path).contains("새로 들은 말"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: place.path).count == 1)
    }

    // MARK: Edited outside Tact

    @Test func everyChangeLeavesAnEditedFileAsItIs() throws {
        let kim = Person(name: "민준", colorIndex: 0)
        let lee = Person(name: "서윤", colorIndex: 1)
        try library.save(kim)
        try library.save(lee)
        let id = try note("주간", in: folder("회의록"))
        let path = try path(of: id)
        try "mine".write(toFile: path, atomically: true, encoding: .utf8)
        func check(_ change: () throws -> Bool) throws {
            let before = library.recording(id)?.result
            let isWritten = try change()
            #expect(!isWritten)
            #expect(library.recording(id)?.result != before)
            #expect(try self.path(of: id) == path)
            #expect(try text(at: path) == "mine")
        }
        try check { try queue.relabel(id, speaker: 0, as: kim.id, languageName: "") }
        try check { try queue.relabel(id, speaker: 1, as: kim.id, languageName: "") }
        try check { try queue.split(id, speaker: 0, languageName: "") }
        try check {
            try queue.replace(id, places: [WordPlace(line: 0, word: 0)], with: WordCorrection(heard: "포스트맨", word: "Postman"),
                              languageName: "")
        }
        try check { try queue.reassign(id, lines: [0], to: .person(lee.id), languageName: "") }
    }

    // MARK: Changes that don't fit

    /// Replace all was offered for a transcript that was made again since.
    @Test func placesFromAnOlderTranscriptChangeNothing() {
        let fix = WordCorrection(heard: "포스트맨", word: "Postman")
        let places = [WordPlace(line: 0, word: 0), WordPlace(line: 0, word: 7), WordPlace(line: 3, word: 0)]
        let now = transcript(["네 포스트맨", "포스트맨"])
        #expect(Transcript.replacing(places, with: fix, in: now) == now)
    }

    @Test func aFolderThatIsGoneIsNotSavedInANote() throws {
        let id = try note("주간", in: folder("회의록"))
        let before = library.recording(id)
        #expect(throws: DatabaseError.self) {
            try library.update(id) {
                $0.folderID = UUID()
                $0.title = "예산"
            }
        }
        #expect(library.recording(id) == before)
        library.reload()
        #expect(library.recording(id)?.title == "주간" && library.recording(id)?.folderID == before?.folderID)
    }
}
