import Foundation
import GRDB
import Testing
import TactEngineKit
@testable import TactCore

extension PersistableRecord {
    /// As a version before those columns wrote it.
    func insert(_ db: Database, without later: [String]) throws {
        let values = try databaseDictionary.filter { !later.contains($0.key) }
        let columns = values.keys.sorted()
        try db.execute(sql: """
            INSERT INTO \(Self.databaseTableName) (\(columns.joined(separator: ", ")))
            VALUES (\(databaseQuestionMarks(count: columns.count)))
            """, arguments: StatementArguments(columns.map { values[$0] }))
    }
}

/// Opening a library file an earlier version made.
@MainActor
@Suite struct LibraryUpdateTests {
    private func place() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("Library.sqlite")
    }

    /// A library from before v15 with a recording of each kind: both parts, one of them, and neither.
    private func makeOld(at url: URL) throws -> [UUID] {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let db = try DatabaseQueue(path: url.path)
        try AppDatabase.migrator.migrate(db, upTo: "v14-recording-pauses")
        let ids = (0..<4).map { _ in UUID() }
        let result = MeetingResult(segments: [Segment(start: 0, end: 1, text: "견적서", speaker: 0, track: .mic)], speakers: [],
                                   modelID: "m", embeddingModelID: "e")
        let summary = MeetingSummary(text: "요약", pluginID: nil, pluginName: "p", createdAt: Date(timeIntervalSince1970: 1_700_000_000))
        let resultText = String(bytes: try Recording.databaseJSONEncoder(for: "result").encode(result), encoding: .utf8)
        let summaryText = String(bytes: try Recording.databaseJSONEncoder(for: "summary").encode(summary), encoding: .utf8)
        try db.write { db in
            let folder = Folder(name: "f", path: "/tmp", position: 0)
            try folder.insert(db)
            for (index, id) in ids.enumerated() {
                var recording = Recording(id: id, title: "\(index)", meetingID: nil, startedAt: Date(timeIntervalSince1970: Double(index)),
                                          mode: .inPerson, language: "ko", folderID: folder.id, attendeeIDs: [], audioDirectory: "/nowhere",
                                          hasSystemTrack: false)
                recording.hasTranscript = index < 2
                recording.hasSummary = index == 0 || index == 2
                try recording.insert(db, without: ["summaryFolderID", "detectsLanguage", "modePicked", "others"])
                try db.execute(sql: "UPDATE recording SET result = ?, summary = ? WHERE id = ?",
                               arguments: [index < 2 ? resultText : nil, recording.hasSummary ? summaryText : nil, id])
                if index < 2 {
                    try db.execute(sql: "INSERT INTO recordingText (recordingID, text) VALUES (?, '견적서')", arguments: [id])
                }
            }
        }
        return ids
    }

    @Test func everyKindOfRecordingComesAlong() async throws {
        let url = place()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let ids = try makeOld(at: url)
        let library = Library(db: try AppDatabase.open(at: url))
        #expect(library.recordings.count == 4 && library.hasReadRecordings)
        let whole = ids.map(library.recording)
        #expect(whole.map { $0?.result?.segments.first?.text } == ["견적서", "견적서", nil, nil])
        #expect(whole.map { $0?.summary?.text } == ["요약", nil, "요약", nil])
        #expect(whole.allSatisfy { $0?.folderID == library.folders.first?.id })
        #expect(try await library.transcripts(saying: "견적").count == 2)
        await library.indexTexts()
        #expect(try await library.transcripts(saying: "견적").count == 2)

        // As it was, beside it; and still there after opening it again soon.
        let backup = AppDatabase.backup(of: url)
        _ = try AppDatabase.open(at: url)
        let old = try DatabaseQueue(path: backup.path)
        #expect(try await old.read { try Int.fetchOne($0, sql: "SELECT COUNT(result) FROM recording") } == 2)
    }

    /// Closes a library with all of it in its main file, so what is done to that file is what opens next.
    private func letGo(of db: any DatabaseWriter) throws {
        _ = try db.writeWithoutTransaction { try $0.checkpoint(.truncate) }
        try db.close()
    }

    /// Writes over the index's own record of its parts, in the file: SQLite doesn't let a statement do it.
    private func damageIndex(at url: URL) throws {
        var data = try Data(contentsOf: url)
        let start = Data([0xFF, 0x00, 0x00, 0x01])
        var isDamaged = false
        while let place = data.range(of: start) {
            data.replaceSubrange(place, with: Data(repeating: 0xFF, count: 4))
            isDamaged = true
        }
        #expect(isDamaged)
        try data.write(to: url)
    }

    /// A damaged index never keeps a transcript from being saved, searched or deleted.
    @Test func aDamagedIndexStartsOver() async throws {
        let url = place()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let transcript = { (text: String) in
            MeetingResult(segments: [Segment(start: 0, end: 1, text: text, speaker: 0, track: .mic)], speakers: [],
                          modelID: "m", embeddingModelID: "e")
        }
        var db = try AppDatabase.open(at: url)
        var library = Library(db: db)
        var ids: [UUID] = []
        for index in 0..<20 {
            var recording = Recording(title: "\(index)", meetingID: nil, startedAt: Date(), mode: .inPerson, language: "ko", folderID: nil,
                                      attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: false)
            recording.result = transcript("견적서 \(index)")
            try library.save(recording)
            ids.append(recording.id)
        }
        try letGo(of: db)
        try damageIndex(at: url)
        db = try AppDatabase.open(at: url)
        library = Library(db: db)
        #expect(try await library.transcripts(saying: "견적").count == 20)
        try library.update(ids[0]) { $0.result = transcript("예산") }
        #expect(try await library.transcripts(saying: "예산").count == 1)
        await library.indexTexts()
        #expect(try await db.read { try SearchIndex.candidates(for: "예산", in: $0).count } == 1)
        #expect(try await library.transcripts(saying: "견적").count == 19)
        try letGo(of: db)
        try damageIndex(at: url)
        library = Library(db: try AppDatabase.open(at: url))
        try library.delete(try #require(library.recording(ids[1])))
        #expect(try await library.transcripts(saying: "견적").count == 18)
    }

    @Test func theCopyGoesAfterAWeekAndANewLibraryHasNone() throws {
        let url = place()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let backup = AppDatabase.backup(of: url)
        _ = try AppDatabase.open(at: url)
        #expect(!FileManager.default.fileExists(atPath: backup.path))
        try Data().write(to: backup)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-8 * 86_400)], ofItemAtPath: backup.path)
        _ = try AppDatabase.open(at: url)
        #expect(!FileManager.default.fileExists(atPath: backup.path))
    }

    @Test func aNewerLibraryIsLeftAlone() throws {
        let url = place()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let db = try AppDatabase.open(at: url)
        try db.write { try $0.execute(sql: "INSERT INTO grdb_migrations (identifier) VALUES ('v99-later')") }
        #expect(throws: AppDatabase.NewerLibrary.self) { try AppDatabase.open(at: url) }
    }
}
