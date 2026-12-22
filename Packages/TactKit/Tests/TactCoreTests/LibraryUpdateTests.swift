import Foundation
import GRDB
import Testing
import TactEngineKit
@testable import TactCore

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
                                          mode: .inPerson, language: "ko", folderID: folder.id, attendeeIDs: [], audioDirectory: "/tmp",
                                          hasSystemTrack: false)
                recording.hasTranscript = index < 2
                recording.hasSummary = index == 0 || index == 2
                try recording.insert(db)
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
