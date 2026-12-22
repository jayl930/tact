import Foundation
import GRDB
import Testing
import TactEngineKit
@testable import TactCore

/// A transcript and its summary are always in Tact, and each in a folder too when the user picked one.
@MainActor
@Suite struct SavePlaceTests {
    private struct NoEngine: Engine {
        func run(_ job: EngineJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult {
            throw EngineError.crashed
        }
    }

    @MainActor private struct World {
        let library: Library
        let queue: ProcessingQueue
        let summarizer: Summarizer
        let notes: Folder
        let clients: Folder
        let id: Recording.ID

        var recording: Recording? { library.recording(id) }
        func files(in folder: Folder) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }
        func saveTranscript(in folder: Folder?) { queue.save(id, in: folder?.id, languageName: "English") }
        func saveSummary(in folder: Folder?) { summarizer.save(id, in: folder?.id, languageName: "English") }
    }

    /// Two empty folders, and a finished transcript with a summary, both only in Tact.
    private func make(meeting: Meeting? = nil) throws -> World {
        let library = try Library(db: AppDatabase.inMemory())
        let temp = try #require(FileManager.default.temporaryDirectory.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath)
        let base = URL(fileURLWithPath: temp).appendingPathComponent(UUID().uuidString)
        let folders = ["Notes", "Clients"].enumerated().map { index, name in
            Folder(name: name, path: base.appendingPathComponent(name).path, position: index)
        }
        for folder in folders {
            try FileManager.default.createDirectory(at: folder.url, withIntermediateDirectories: true)
            try library.save(folder)
        }
        if let meeting {
            try library.save(meeting)
        }
        var recording = Recording(title: "Standup", meetingID: meeting?.id, startedAt: Date(timeIntervalSince1970: 0), mode: .inPerson,
                                  language: "en", folderID: nil, attendeeIDs: [], audioDirectory: "/tmp", hasSystemTrack: false)
        recording.status = .done
        recording.result = MeetingResult(
            segments: [Segment(start: 0, end: 1, text: "hello", speaker: 0, track: .mic)],
            speakers: [Speaker(index: 0, personID: nil, unknownNumber: 1, embedding: [], talkTime: 1)],
            modelID: "fake", embeddingModelID: "fake"
        )
        recording.summary = MeetingSummary(text: "- Ship.", pluginID: nil, pluginName: "Alli", createdAt: Date(timeIntervalSince1970: 100))
        try library.save(recording)
        let remove: @Sendable (URL) throws -> URL? = { try FileManager.default.removeItem(at: $0); return nil }
        let queue = ProcessingQueue(library: library, engine: NoEngine(), removeFile: remove, context: { nil })
        let summarizer = Summarizer(library: library, secrets: MemoryPluginSecrets(), removeFile: remove)
        summarizer.transcriptFileName = { [weak queue] in queue?.fileName(for: $0, languageName: $1) ?? "" }
        queue.onExport = { [weak summarizer] in summarizer?.follow($0, languageName: $1) }
        return World(library: library, queue: queue, summarizer: summarizer, notes: folders[0], clients: folders[1], id: recording.id)
    }

    @Test func onlyInTactIsNoError() throws {
        let world = try make()
        #expect(world.queue.export(world.id, languageName: "English"))
        try world.queue.rename(world.id, to: "Review", languageName: "English")
        world.queue.saveMissingFiles { _ in "English" }
        world.summarizer.saveMissingFiles()
        let recording = try #require(world.recording)
        #expect(recording.lastError == nil && recording.exportPath == nil && recording.summaryPath == nil)
        #expect(world.summarizer.fileErrors.isEmpty)
        #expect(try world.files(in: world.notes).isEmpty && world.files(in: world.clients).isEmpty)
    }

    @Test func aSummaryAloneFollowsTheTitleAndTheNames() throws {
        let world = try make()
        world.saveSummary(in: world.notes)
        #expect(try world.files(in: world.notes).first?.hasSuffix("Standup summary.md") == true)
        try world.queue.rename(world.id, to: "Review", languageName: "English")
        let dana = Person(name: "Dana", colorIndex: 0)
        try world.library.save(dana)
        try world.queue.relabel(world.id, speaker: 0, as: dana.id, languageName: "English")
        let path = try #require(world.recording?.summaryPath)
        #expect(path.hasSuffix("Review summary.md"))
        #expect(try world.files(in: world.notes).count == 1)
        #expect(try String(contentsOfFile: path, encoding: .utf8).contains("Dana"))
        #expect(world.recording?.exportPath == nil)
    }

    @Test func eachGoesToItsFolderAndBack() throws {
        let world = try make()
        world.saveTranscript(in: world.notes)
        world.saveSummary(in: world.clients)
        #expect(try world.files(in: world.notes).count == 1 && world.files(in: world.clients).count == 1)
        #expect(world.recording?.folderIDs == [world.notes.id, world.clients.id])

        // To the same place again: nothing changes.
        let path = world.recording?.exportPath
        world.saveTranscript(in: world.notes)
        #expect(world.recording?.exportPath == path)

        world.saveTranscript(in: world.clients)
        world.saveSummary(in: world.notes)
        #expect(try world.files(in: world.notes).count == 1 && world.files(in: world.clients).count == 1)
        let recording = try #require(world.recording)
        #expect(world.clients.holds(recording.exportPath) && world.notes.holds(recording.summaryPath))
        #expect(TranscriptExporter.owns(recording.exportPath, hash: recording.exportHash))

        world.saveTranscript(in: nil)
        world.saveSummary(in: nil)
        #expect(try world.files(in: world.notes).isEmpty && world.files(in: world.clients).isEmpty)
        #expect(world.recording?.result != nil && world.recording?.summary != nil)
        #expect(world.recording?.folderIDs.isEmpty == true && world.recording?.exportPath == nil)
    }

    @Test func aFileChangedOutsideTactStaysWhereItIs() throws {
        let world = try make()
        world.saveTranscript(in: world.notes)
        world.saveSummary(in: world.notes)
        let transcript = try #require(world.recording?.exportPath), summary = try #require(world.recording?.summaryPath)
        try "mine".write(toFile: transcript, atomically: true, encoding: .utf8)
        try "mine too".write(toFile: summary, atomically: true, encoding: .utf8)
        world.saveTranscript(in: world.clients)
        world.saveSummary(in: world.clients)
        #expect(try world.files(in: world.clients).count == 2)
        world.saveTranscript(in: nil)
        world.saveSummary(in: nil)
        #expect(try world.files(in: world.clients).isEmpty)
        #expect(try String(contentsOfFile: transcript, encoding: .utf8) == "mine")
        #expect(try String(contentsOfFile: summary, encoding: .utf8) == "mine too")
    }

    @Test func aNumberedNameStays() throws {
        let world = try make()
        world.saveSummary(in: world.notes)
        let name = try #require(world.files(in: world.notes).first)
        world.saveSummary(in: nil)
        try "someone else's".write(to: world.notes.url.appendingPathComponent(name), atomically: true, encoding: .utf8)
        world.saveSummary(in: world.notes)
        let path = try #require(world.recording?.summaryPath)
        #expect(path.hasSuffix(" 2.md"))
        try world.queue.edit(world.id, lines: [0], text: "changed", languageName: "English")
        #expect(world.recording?.summaryPath == path)
        #expect(try world.files(in: world.notes).count == 2)
    }

    @Test func aFolderThatIsAwayKeepsTheFileItHas() throws {
        let world = try make()
        world.saveTranscript(in: world.notes)
        let path = try #require(world.recording?.exportPath)
        let away = Folder(name: "Away", path: "/nowhere/\(UUID().uuidString)", position: 2)
        try world.library.save(away)
        world.saveTranscript(in: away)
        #expect(FileManager.default.fileExists(atPath: path) && world.recording?.exportPath == path)
    }

    @Test func aRemovedFolderKeepsItsFilesAndGetsNewOnesWhenItIsBack() throws {
        let world = try make()
        world.saveSummary(in: world.notes)
        try world.library.update(world.id) { $0.folderID = world.notes.id }
        let removed = try world.library.delete(world.notes)
        #expect(world.recording?.folderIDs.isEmpty == true)
        world.queue.export(world.id, languageName: "English")
        #expect(try world.files(in: world.notes).count == 1 && world.recording?.lastError == nil)
        try world.library.restore(removed)
        world.queue.saveMissingFiles { _ in "English" }
        #expect(try world.files(in: world.notes).count == 2)
    }

    @Test func aMeetingsEarlierOnesAreFound() throws {
        let meeting = Meeting(name: "Weekly", colorIndex: 0, mode: .inPerson, language: "en", folderID: nil, position: 0)
        let world = try make(meeting: meeting)
        #expect(world.library.onlyInTact(.transcript, of: meeting.id) == [world.id])
        #expect(world.library.onlyInTact(.summary, of: meeting.id) == [world.id])
        world.saveSummary(in: world.notes)
        #expect(world.library.onlyInTact(.transcript, of: meeting.id) == [world.id])
        #expect(world.library.onlyInTact(.summary, of: meeting.id).isEmpty)
        #expect(world.library.onlyInTact(.transcript, of: UUID()).isEmpty)
    }

    // MARK: Libraries from before

    private struct Old {
        let db: DatabaseQueue
        let meetings: [UUID]
        let recordings: [UUID]
    }

    /// Meetings: no folder and no rule, summaries beside the transcript, and in a folder of their own.
    /// Recordings: never saved, for want of a folder, and one with both files.
    private func makeOld(folders: [Folder]) throws -> Old {
        let db = try DatabaseQueue()
        try AppDatabase.migrator.migrate(db, upTo: "v16-search-index")
        let meetings = (0..<3).map { _ in UUID() }, recordings = (0..<2).map { _ in UUID() }
        try db.write { db in
            for folder in folders {
                try folder.insert(db)
            }
            let rules = [nil, #"{"auto":"immediately","place":"beside"}"#, folders.last.map { #"{"place":"\($0.id.uuidString)"}"# }]
            for (index, id) in meetings.enumerated() {
                let own = index == 1 ? folders.last?.id : nil
                try Meeting(id: id, name: "\(index)", colorIndex: 0, mode: .inPerson, language: "en", folderID: own, position: index).insert(db)
                try db.execute(sql: "UPDATE meeting SET summaryRule = ? WHERE id = ?", arguments: [rules[index], id])
            }
            for (index, id) in recordings.enumerated() {
                let last = index == 1 ? folders.last : nil
                var recording = Recording(id: id, title: "Old", meetingID: nil, startedAt: Date(timeIntervalSince1970: Double(index)),
                                          mode: .inPerson, language: "en", folderID: last?.id, attendeeIDs: [], audioDirectory: "/tmp",
                                          hasSystemTrack: false)
                recording.status = .done
                recording.hasTranscript = true
                recording.hasSummary = index == 1
                recording.lastError = index == 0 ? Recording.fileErrorPrefix + "Add a folder first." : nil
                recording.exportPath = last.map { $0.path + "/Old.md" }
                recording.summaryPath = last.map { $0.path + "/Old summary.md" }
                try recording.insert(db, without: ["summaryFolderID"])
            }
        }
        return Old(db: db, meetings: meetings, recordings: recordings)
    }

    @Test func anEarlierLibraryKeepsItsFolders() throws {
        let folders = ["A", "B", "C"].enumerated().map { Folder(name: $1, path: "/tmp/\($1)", position: $0) }
        let old = try makeOld(folders: folders)
        try AppDatabase.migrator(summaryFolder: folders[1].id).migrate(old.db)
        let library = Library(db: old.db)
        let meetings = old.meetings.map { id in library.meetings.first { $0.id == id } }
        #expect(meetings.map { $0?.folderID } == [folders[0].id, folders[2].id, folders[0].id])
        #expect(meetings.map { $0?.summaryRule?.folderID } == [folders[1].id, folders[2].id, folders[2].id])
        #expect(meetings[1]?.summaryRule?.auto == .immediately)
        #expect(library.recording(old.recordings[0])?.folderID == folders[0].id)
        #expect(library.recording(old.recordings[1])?.folderIDs == [folders[2].id])
    }

    @Test func anEarlierLibraryWithoutFoldersIsOnlyInTact() throws {
        let old = try makeOld(folders: [])
        try AppDatabase.migrator.migrate(old.db)
        let library = Library(db: old.db)
        #expect(library.meetings.count == 3 && library.meetings.allSatisfy { $0.folderID == nil && $0.summaryRule?.folderID == nil })
        #expect(library.recordings.count == 2 && library.recordings.allSatisfy { $0.folderIDs.isEmpty && $0.lastError == nil })
    }
}
