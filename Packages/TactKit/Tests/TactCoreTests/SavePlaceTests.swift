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
        let db: DatabaseQueue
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

    /// Two empty folders, and a finished transcript, with a summary unless the test makes it, both only in Tact.
    private func make(meeting: Meeting? = nil, summarized: Bool = true) throws -> World {
        let db = try AppDatabase.inMemory()
        let library = Library(db: db)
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
                                  language: "en", folderID: nil, attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: false)
        recording.status = .done
        recording.result = MeetingResult(
            segments: [Segment(start: 0, end: 1, text: "hello", speaker: 0, track: .mic)],
            speakers: [Speaker(index: 0, personID: nil, unknownNumber: 1, embedding: [], talkTime: 1)],
            modelID: "fake", embeddingModelID: "fake"
        )
        if summarized {
            recording.summary = MeetingSummary(text: "- Ship.", pluginID: nil, pluginName: "Alli", createdAt: Date(timeIntervalSince1970: 100))
        }
        try library.save(recording)
        let remove: @Sendable (URL) throws -> URL? = { try FileManager.default.removeItem(at: $0); return nil }
        let queue = ProcessingQueue(library: library, engine: NoEngine(), removeFile: remove, context: { nil })
        let summarizer = Summarizer(library: library, secrets: MemoryPluginSecrets(), removeFile: remove) { _, _, _, _ in .success("- Ship.") }
        summarizer.transcriptFileName = { [weak queue] in queue?.fileName(for: $0, languageName: $1) ?? "" }
        queue.onExport = { [weak summarizer] in summarizer?.follow($0, languageName: $1) }
        return World(db: db, library: library, queue: queue, summarizer: summarizer, notes: folders[0], clients: folders[1], id: recording.id)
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
        #expect(world.recording?.fileNotSaved == true)
        #expect(FileManager.default.fileExists(atPath: path) && world.recording?.exportPath == path)
    }

    @Test(.timeLimit(.minutes(1))) func aRemovedFolderKeepsItsFilesAndGetsNewOnesWhenItIsBack() async throws {
        let world = try make()
        world.saveSummary(in: world.notes)
        try world.library.update(world.id) { $0.folderID = world.notes.id }
        let removed = try world.library.delete(world.notes)
        #expect(world.recording?.folderIDs.isEmpty == true)
        world.queue.export(world.id, languageName: "English")
        #expect(try world.files(in: world.notes).count == 1 && world.recording?.lastError == nil)
        try world.library.restore(removed)
        world.queue.saveMissingFiles { _ in "English" }
        while world.recording?.exportPath == nil {
            await Task.yield()
        }
        #expect(try world.files(in: world.notes).count == 2)

        // Put in Tact while the folder was gone: undoing that doesn't take it back.
        let again = try world.library.delete(world.notes)
        world.saveSummary(in: nil)
        try world.library.restore(again)
        world.summarizer.saveMissingFiles()
        #expect(world.recording?.summaryFolderID == nil && world.recording?.folderID == world.notes.id)
        #expect(try world.files(in: world.notes).count == 1)
    }

    /// The transcript's file was changed, or is gone: the summary's goes on without it.
    @Test func aSummaryFollowsWithoutTheTranscriptsFile() throws {
        for isGone in [true, false] {
            let world = try make()
            world.saveTranscript(in: world.notes)
            world.saveSummary(in: world.clients)
            let transcript = try #require(world.recording?.exportPath)
            if isGone {
                try FileManager.default.removeItem(atPath: transcript)
            } else {
                try "mine".write(toFile: transcript, atomically: true, encoding: .utf8)
            }
            try world.queue.rename(world.id, to: "Review", languageName: "English")
            let summary = try #require(world.recording?.summaryPath)
            #expect(summary.hasSuffix("Review summary.md"))
            #expect(try String(contentsOfFile: summary, encoding: .utf8).hasPrefix("# Review summary"))
            #expect(FileManager.default.fileExists(atPath: transcript) != isGone)
        }
    }

    @Test func withoutAMeetingTheSummaryStays() throws {
        let meeting = Meeting(name: "Weekly", colorIndex: 0, mode: .inPerson, language: "en", folderID: nil, position: 0)
        let world = try make(meeting: meeting)
        world.saveSummary(in: world.clients)
        let notes = world.notes.id
        world.summarizer.defaultRule = { SummaryRule(folderID: notes) }
        world.queue.onMeetingChange = { [summarizer = world.summarizer] in summarizer.moved($0, languageName: $1) }
        try world.queue.changeMeeting(world.id, to: nil, languageName: "English")
        #expect(world.clients.holds(world.recording?.summaryPath) && world.recording?.summaryFolderID == world.clients.id)
        #expect(try world.files(in: world.notes).isEmpty)
    }

    /// Others like it go to a folder, and the user kept this one in Tact: so its summary is too.
    @Test func aTranscriptKeptInTactKeepsItsFirstSummaryThere() async throws {
        for isKept in [true, false] {
            let world = try make(summarized: false)
            #expect(world.recording?.summary == nil)
            let (notes, clients) = (world.notes.id, world.clients.id)
            world.summarizer.defaultRule = { SummaryRule(folderID: clients) }
            world.summarizer.transcriptFolderID = { isKept ? notes : nil }
            var plugin = Plugin(name: "Alli", kind: .api, position: 0, connection: APIConnection(url: "https://alli.example.com/run"))
            plugin.isOn = true
            plugin.testedAt = Date(timeIntervalSince1970: 50)
            world.summarizer.summarize(world.id, with: plugin, languageName: "English")
            for _ in 0..<200 where world.recording?.summary == nil {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(world.recording?.summary != nil)
            #expect(world.recording?.summaryFolderID == (isKept ? nil : clients))
            #expect(try world.files(in: world.clients).count == (isKept ? 0 : 1))
        }
    }

    /// Its folder is off the list, so an update gave it the first one: the file stays all the same.
    @Test func aFileInAFolderOffTheListStays() throws {
        let meeting = Meeting(name: "Weekly", colorIndex: 0, mode: .inPerson, language: "en", folderID: nil, position: 0)
        let world = try make(meeting: meeting)
        world.saveTranscript(in: world.clients)
        try world.library.delete(world.clients)
        try world.library.update(world.id) { $0.folderID = world.notes.id }
        try world.queue.changeMeeting(world.id, to: nil, languageName: "English")
        #expect(world.clients.holds(world.recording?.exportPath))
        #expect(try world.files(in: world.notes).isEmpty)
    }

    @Test func aTranscriptPutElsewhereLetsGoOfItsSummarysOldPlace() throws {
        let world = try make(summarized: false)
        for place in [nil, world.notes] {
            try world.library.update(world.id) { $0.summaryFolderID = world.clients.id }
            world.saveTranscript(in: place)
            #expect(world.recording?.summaryFolderID == nil)
        }
        let summarized = try make()
        summarized.saveSummary(in: summarized.clients)
        summarized.saveTranscript(in: summarized.notes)
        #expect(summarized.recording?.summaryFolderID == summarized.clients.id)
    }

    @Test func onlyTheCaseOfANumberedNameChanges() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["weekly.md", "weekly 2.md"] {
            try "x".write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        let old = folder.appendingPathComponent("weekly 2.md")
        #expect(FileNaming.target(for: old, named: "Weekly.md", in: folder, taken: [])?.lastPathComponent == "Weekly 2.md")
        #expect(FileNaming.target(for: old, named: "weekly.md", in: folder, taken: []) == nil)
    }

    @Test func aMoveThatIsNotRecordedIsTakenBack() throws {
        struct Full: Error {}
        let world = try make()
        world.saveTranscript(in: world.notes)
        let old = URL(fileURLWithPath: try #require(world.recording?.exportPath))
        #expect(throws: Full.self) {
            try FileNaming.move(old, named: "New.md", to: world.clients.url, taken: []) { _ in throw Full() }
        }
        #expect(FileManager.default.fileExists(atPath: old.path))
        #expect(try world.files(in: world.clients).isEmpty)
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

    /// A meeting with three notes, all of them only in Tact.
    private func makeEarlier() throws -> (world: World, ids: [Recording.ID]) {
        let meeting = Meeting(name: "Weekly", colorIndex: 0, mode: .inPerson, language: "en", folderID: nil, position: 0)
        let world = try make(meeting: meeting)
        for title in ["Second", "Third"] {
            var another = try #require(world.recording)
            another.id = UUID()
            another.title = title
            try world.library.save(another)
        }
        let ids = world.library.onlyInTact(.transcript, of: meeting.id)
        #expect(ids.count == 3)
        return (world, ids)
    }

    /// Tact quits before the first of their files is written: opened again, it writes every one.
    @Test(.timeLimit(.minutes(1))) func earlierOnesAreAllSavedWhenTactQuitsMeanwhile() async throws {
        let (world, ids) = try makeEarlier()
        try world.library.keep(ids, in: world.notes.id, kind: .transcript)
        try world.library.keep(ids, in: world.clients.id, kind: .summary)
        #expect(ids.allSatisfy { world.library.row($0)?.folderIDs == [world.notes.id, world.clients.id] })
        #expect(try world.files(in: world.notes).isEmpty && world.files(in: world.clients).isEmpty)

        let library = Library(db: world.db)
        let queue = ProcessingQueue(library: library, engine: NoEngine()) { nil }
        let summarizer = Summarizer(library: library, secrets: MemoryPluginSecrets())
        queue.saveMissingFiles { _ in "English" }
        summarizer.saveMissingFiles()
        // One at a time, so the last of them may come after this turn.
        while library.recordings.contains(where: { $0.exportPath == nil || $0.summaryPath == nil }) {
            await Task.yield()
        }
        #expect(try world.files(in: world.notes).count == 3 && world.files(in: world.clients).count == 3)
        #expect(library.recordings.allSatisfy { world.notes.holds($0.exportPath) && world.clients.holds($0.summaryPath) })
    }

    /// The disk is full halfway: none of them goes to the folder, so they can be asked about again.
    @Test func earlierOnesGoTogetherOrNotAtAll() throws {
        let (world, ids) = try makeEarlier()
        try world.db.write { db in
            try db.execute(sql: """
                CREATE TRIGGER noRoom BEFORE UPDATE ON recording WHEN NEW.title = 'Third'
                BEGIN SELECT RAISE(ABORT, 'full'); END
                """)
        }
        #expect(throws: DatabaseError.self) { try world.library.keep(ids, in: world.notes.id, kind: .transcript) }
        #expect(world.library.recordings.allSatisfy { $0.folderID == nil })
        #expect(Library(db: world.db).recordings.allSatisfy { $0.folderID == nil })
    }

    /// One the user put somewhere else meanwhile isn't moved by an answer about those that are only in Tact.
    @Test func anEarlierOneWithAPlaceByNowKeepsIt() throws {
        let (world, ids) = try makeEarlier()
        world.saveTranscript(in: world.clients)
        try world.library.keep(ids, in: world.notes.id, kind: .transcript)
        #expect(world.recording?.folderID == world.clients.id && world.clients.holds(world.recording?.exportPath))
        #expect(world.library.recordings.count { $0.folderID == world.notes.id } == 2)
    }

    // MARK: Libraries from before

    private struct Old {
        let db: DatabaseQueue
        let meetings: [UUID]
        let recordings: [UUID]
    }

    /// A recording as it was: its meeting, by number, its folder and its files, by path.
    private struct Row {
        var meeting: Int?
        var folder: Folder?
        var file: String?
        var summary: String?
        var hasSummary = false
    }

    /// Meetings: no folder and no rule, summaries beside the transcript, and in a folder of their own.
    private func makeOld(folders: [Folder], rows: [Row]) throws -> Old {
        let db = try DatabaseQueue()
        try AppDatabase.migrator.migrate(db, upTo: "v16-search-index")
        let meetings = (0..<3).map { _ in UUID() }, recordings = rows.map { _ in UUID() }
        try db.write { db in
            for folder in folders {
                try folder.insert(db)
            }
            let rules = [nil, #"{"auto":"immediately","place":"beside"}"#, folders.last.map { #"{"place":"\#($0.id.uuidString)"}"# }]
            for (index, id) in meetings.enumerated() {
                let own = index == 1 ? folders.last?.id : nil
                try Meeting(id: id, name: "\(index)", colorIndex: 0, mode: .inPerson, language: "en", folderID: own, position: index)
                    .insert(db, without: ["showsLive", "presentation", "others"])
                try db.execute(sql: "UPDATE meeting SET summaryRule = ? WHERE id = ?", arguments: [rules[index], id])
            }
            for (row, id) in zip(rows, recordings) {
                var recording = Recording(id: id, title: "Old", meetingID: row.meeting.map { meetings[$0] }, startedAt: Date(),
                                          mode: .inPerson, language: "en", folderID: row.folder?.id, attendeeIDs: [], audioDirectory: "/nowhere",
                                          hasSystemTrack: false)
                recording.status = .done
                recording.hasTranscript = true
                recording.hasSummary = row.hasSummary || row.summary != nil
                recording.lastError = row.file == nil ? Recording.fileErrorPrefix + "Add a folder first." : nil
                recording.exportPath = row.file
                recording.summaryPath = row.summary
                try recording.insert(db, without: ["summaryFolderID", "detectsLanguage", "modePicked", "others"])
            }
        }
        return Old(db: db, meetings: meetings, recordings: recordings)
    }

    @Test func anEarlierLibraryKeepsItsFolders() throws {
        let folders = ["A", "B", "C"].enumerated().map { Folder(name: $1, path: "/tmp/\($1)", position: $0) }
        let (first, settings, last) = (folders[0], folders[1], folders[2])
        let old = try makeOld(folders: folders, rows: [
            Row(),
            Row(folder: last, file: "/tmp/C/1.md", summary: "/tmp/C/1 summary.md"),
            // Moved within the vault, a folder that was removed, and a summary never written for want of its drive.
            Row(folder: first, file: "/tmp/A/2.md", summary: "/tmp/A/2026/2 summary.md"),
            Row(file: "/tmp/C/3.md"),
            Row(meeting: 2, folder: first, file: "/tmp/A/4.md", hasSummary: true),
            // Beside the transcript, which was saved somewhere else than its meeting's.
            Row(meeting: 1, folder: first, file: "/tmp/A/5.md"),
            Row(meeting: 1, folder: last, file: "/tmp/C/6.md"),
        ])
        try AppDatabase.migrator(summaryFolder: settings.id).migrate(old.db)
        let library = Library(db: old.db)
        let meetings = old.meetings.map { id in library.meetings.first { $0.id == id } }
        #expect(meetings.map { $0?.folderID } == [first.id, last.id, first.id])
        #expect(meetings.map { $0?.summaryRule?.folderID } == [settings.id, last.id, last.id])
        #expect(meetings[1]?.summaryRule?.auto == .immediately)
        let recordings = old.recordings.map(library.recording)
        #expect(recordings.map { $0?.folderID } == [first.id, last.id, first.id, last.id, first.id, first.id, last.id])
        #expect(recordings.map { $0?.summaryFolderID } == [nil, last.id, settings.id, nil, last.id, first.id, nil])
    }

    @Test func anEarlierLibraryWithoutFoldersIsOnlyInTact() throws {
        let old = try makeOld(folders: [], rows: [Row(), Row(meeting: 0)])
        try AppDatabase.migrator.migrate(old.db)
        let library = Library(db: old.db)
        #expect(library.meetings.count == 3 && library.meetings.allSatisfy { $0.folderID == nil && $0.summaryRule?.folderID == nil })
        #expect(library.recordings.count == 2 && library.recordings.allSatisfy { $0.folderIDs.isEmpty && $0.lastError == nil })
    }
}
