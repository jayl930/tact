import Foundation
import GRDB
@testable import TactCore
import TactEngineKit
import Testing

/// Undoing a delete puts back the record, what went with it and the links to it.
@MainActor
@Suite struct UndeleteTests {
    private struct NoEngine: Engine {
        func run(_ job: EngineJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult {
            throw EngineError.crashed
        }
    }

    /// A library where everything points to everything, with a transcript's real files.
    @MainActor private struct World {
        let db: DatabaseQueue
        let library: Library
        let queue: ProcessingQueue
        let trash: URL
        let id: Recording.ID

        var recording: Recording? { library.recording(id) }
        /// All rows of all tables, in the order they are listed.
        func snapshot() throws -> [String: [String]] {
            try db.read { db in
                var tables: [String: [String]] = [:]
                for table in ["folder", "person", "personGroup", "meeting", "voiceClip", "favorite", "recording", "recordingBody",
                              "recordingText"] {
                    let order = table == "personGroup" ? "rowid" : "1"
                    tables[table] = try Row.fetchAll(db, sql: "SELECT * FROM \(table) ORDER BY \(order)").map(\.description)
                }
                return tables
            }
        }
    }

    private func make() throws -> World {
        let db = try AppDatabase.inMemory()
        let library = Library(db: db)
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let trash = base.appendingPathComponent("Trash")
        let audio = base.appendingPathComponent("Audio")
        for folder in [trash, audio, base.appendingPathComponent("Notes")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data("sound".utf8).write(to: audio.appendingPathComponent("mic.caf"))
        let folder = Folder(name: "Notes", path: base.appendingPathComponent("Notes").path, position: 0)
        try library.save(folder)
        let dana = Person(name: "Dana", colorIndex: 1)
        try library.save(dana)
        let meeting = Meeting(name: "Standup", colorIndex: 0, mode: .inPerson, language: "en", folderID: folder.id,
                              attendeeIDs: [dana.id], position: 0)
        try library.save(meeting)
        try library.save(PersonGroup(name: "Team", memberIDs: [dana.id]))
        try library.save(PersonGroup(name: "Later"))
        var recording = Recording(title: "Standup", meetingID: meeting.id, startedAt: Date(timeIntervalSince1970: 0), mode: .inPerson,
                                  language: "en", folderID: folder.id, attendeeIDs: [dana.id], audioDirectory: audio.path,
                                  hasSystemTrack: false)
        recording.status = .done
        recording.result = MeetingResult(
            segments: [Segment(start: 0, end: 1, text: "hello", speaker: 0, track: .mic)],
            speakers: [Speaker(index: 0, personID: dana.id, unknownNumber: nil, embedding: [], talkTime: 1)],
            modelID: "fake", embeddingModelID: "fake"
        )
        try library.save(recording)
        try library.save(VoiceClip(personID: dana.id, source: "Standup", duration: 9, embedding: [1, 0], embeddingModelID: "fake",
                                   recordingID: recording.id))
        let filter = TranscriptFilter(personIDs: [dana.id], folderID: folder.id, meetingID: meeting.id)
        try library.save(Favorite(name: "Dana's", colorIndex: 0, filter: TranscriptFilter(personIDs: [dana.id]), position: 0))
        try library.save(Favorite(name: "All", colorIndex: 0, filter: filter, position: 1))
        try library.save(Favorite(name: "Notes", colorIndex: 0, filter: TranscriptFilter(folderID: folder.id), position: 2))
        let queue = ProcessingQueue(library: library, engine: NoEngine(), removeFile: { file in
            let trashed = trash.appendingPathComponent(UUID().uuidString)
            try FileManager.default.moveItem(at: file, to: trashed)
            return trashed
        }, context: { nil })
        queue.export(recording.id, languageName: "English")
        let path = try #require(library.recording(recording.id)?.exportPath)
        let summary = path.replacingOccurrences(of: ".md", with: " summary.md")
        try "notes".write(toFile: summary, atomically: true, encoding: .utf8)
        try library.update(recording.id) {
            $0.summaryFolderID = folder.id
            $0.summaryPath = summary
            $0.summaryHash = TranscriptExporter.hash(Data("notes".utf8))
        }
        return World(db: db, library: library, queue: queue, trash: trash, id: recording.id)
    }

    @Test func everyKindComesBackWithItsLinks() throws {
        let world = try make()
        let library = world.library
        let before = try world.snapshot()
        func check(_ delete: () throws -> Deleted) throws {
            let deleted = try delete()
            #expect(try world.snapshot() != before)
            try library.restore(deleted)
            #expect(try world.snapshot() == before)
        }
        try check { try library.delete(library.folders[0]) }
        try check { try library.delete(library.meetings[0]) }
        try check { try library.delete(library.people[0]) }
        try check { try library.delete(library.groups[0]) }
        try check { try library.delete(library.voiceClips[0]) }
        try check { try library.delete(library.favorites[0]) }
        // The list's recording, which lacks its transcript.
        try check { try library.delete(library.recordings[0]) }
    }

    /// An empty path would be the folder Tact runs in, and all of it would go to the Trash.
    @Test func aRecordingWithoutAnAudioFolderTakesNoOther() throws {
        let library = try Library(db: AppDatabase.inMemory())
        let queue = ProcessingQueue(library: library, engine: NoEngine(), removeFile: { file in
            Issue.record("removed \(file.path)")
            return nil
        }, context: { nil })
        var recording = Recording(title: "Standup", meetingID: nil, startedAt: Date(timeIntervalSince1970: 0), mode: .inPerson,
                                  language: "en", folderID: nil, attendeeIDs: [], audioDirectory: "", hasSystemTrack: false)
        // One that is still being recorded is never deleted.
        recording.status = .done
        try library.save(recording)
        try queue.delete(recording.id)
        #expect(library.recordings.isEmpty)
    }

    @Test func severalDeletesComeBackInTurn() throws {
        let world = try make()
        let library = world.library
        let before = try world.snapshot()
        let folder = try library.delete(library.folders[0])
        let meeting = try library.delete(library.meetings[0])
        let person = try library.delete(library.people[0])
        #expect(library.favorites.isEmpty)
        for deleted in [person, meeting, folder] {
            try library.restore(deleted)
        }
        #expect(try world.snapshot() == before)
    }

    @Test func aTakenNameIsRefused() throws {
        let world = try make()
        let person = try world.library.delete(world.library.people[0])
        let meeting = try world.library.delete(world.library.meetings[0])
        try world.library.addPerson(named: "dana ")
        try world.library.save(Meeting(name: "Standup", colorIndex: 0, mode: .inPerson, language: "en", folderID: nil,
                                       attendeeIDs: [], position: 0))
        #expect(throws: Library.NameTaken.self) { try world.library.restore(person) }
        #expect(throws: Library.NameTaken.self) { try world.library.restore(meeting) }
        #expect(world.library.people.count == 1)
    }

    @Test func whatChangedSinceStays() throws {
        let world = try make()
        let library = world.library
        let folder = try library.delete(library.folders[0])
        let other = Folder(name: "Other", path: "/tmp/other", position: 0)
        try library.save(other)
        try library.update(world.id) { $0.folderID = other.id }
        try library.restore(folder)
        #expect(world.recording?.folderID == other.id)
        // Its meeting is gone by the time it comes back.
        let recording = try library.delete(library.recordings[0])
        try library.delete(library.meetings[0])
        try library.restore(recording)
        #expect(world.recording?.meetingID == nil)
    }

    @Test func aTranscriptComesBackWithItsFiles() async throws {
        let world = try make()
        let before = try world.snapshot()
        let whole = try #require(world.recording)
        let paths = [whole.audioDirectory + "/mic.caf", try #require(whole.exportPath), try #require(whole.summaryPath)]
        let removed = try #require(try world.queue.delete(world.id))
        #expect(paths.allSatisfy { !FileManager.default.fileExists(atPath: $0) })
        try world.queue.restore(removed) { $0 }
        #expect(paths.allSatisfy { FileManager.default.fileExists(atPath: $0) })
        #expect(try world.snapshot() == before)
        #expect(world.recording == whole)
        #expect(try FileManager.default.contentsOfDirectory(atPath: world.trash.path).isEmpty)
        #expect(try await world.library.transcripts(saying: "hello").keys.contains(world.id))
    }

    @Test func anEmptiedTrashLeavesATranscriptWithoutAudio() throws {
        let world = try make()
        let whole = try #require(world.recording)
        let removed = try #require(try world.queue.delete(world.id))
        for file in try FileManager.default.contentsOfDirectory(at: world.trash, includingPropertiesForKeys: nil) {
            try FileManager.default.removeItem(at: file)
        }
        var exported = 0
        world.queue.onExport = { _, _ in exported += 1 }
        try world.queue.restore(removed) { $0 }
        let recording = try #require(world.recording)
        #expect(recording.audioDeleted)
        #expect(recording.result == whole.result)
        #expect(TranscriptExporter.owns(recording.exportPath, hash: recording.exportHash))
        #expect(recording.summaryPath == nil)
        #expect(exported == 1)
    }

    @Test func aFileThatTookItsPlaceIsLeftAlone() throws {
        let world = try make()
        let path = try #require(world.recording?.exportPath)
        let removed = try #require(try world.queue.delete(world.id))
        try "someone else's".write(toFile: path, atomically: true, encoding: .utf8)
        try world.queue.restore(removed) { $0 }
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "someone else's")
        let recording = try #require(world.recording)
        #expect(recording.exportPath != path)
        #expect(TranscriptExporter.owns(recording.exportPath, hash: recording.exportHash))
        #expect(!recording.audioDeleted)
    }
}
