import Foundation
import GRDB
@testable import TactCore
import Testing

/// A folder that is somewhere else now, and the notes in it: all of it is saved, or none.
@MainActor
@Suite struct FolderMoveTests {
    private let db: DatabaseQueue
    private let library: Library
    private let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    init() throws {
        db = try AppDatabase.inMemory()
        library = Library(db: db)
    }

    private func note(_ title: String, in folder: Folder, at seconds: Double) throws -> Recording.ID {
        var recording = Recording(title: title, meetingID: nil, startedAt: Date(timeIntervalSince1970: seconds), mode: .inPerson,
                                  language: "ko", folderID: folder.id, attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: false)
        recording.status = .done
        recording.exportPath = folder.path + "/\(title).md"
        recording.exportHash = "hash"
        try title.write(toFile: folder.path + "/\(title).md", atomically: true, encoding: .utf8)
        try library.save(recording)
        return recording.id
    }

    private func makeFolder() throws -> Folder {
        let place = base.appendingPathComponent("회의록")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let folder = Folder(name: "회의록", path: place.path, position: 0)
        try library.save(folder)
        return folder
    }

    private func move(_ folder: Folder) throws -> Folder {
        var moved = folder
        moved.name = "옮긴 회의록"
        moved.path = base.appendingPathComponent(moved.name).path
        try FileManager.default.moveItem(atPath: folder.path, toPath: moved.path)
        return moved
    }

    @Test func aFailureLeavesTheFolderAndItsNotesAsTheyWere() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let folder = try makeFolder()
        let ids = try [note("주간", in: folder, at: 2), note("예산", in: folder, at: 1)]
        let before = library.recordings
        let moved = try move(folder)
        // The disk is full at the second of them to be written, whichever that is.
        try await db.write { db in
            try db.execute(sql: "CREATE TABLE written (id BLOB)")
            try db.execute(sql: """
                CREATE TRIGGER failing AFTER UPDATE ON recording BEGIN
                    INSERT INTO written VALUES (NEW.id);
                    SELECT RAISE(ABORT, 'full') WHERE (SELECT COUNT(*) FROM written) = 2;
                END
                """)
        }
        await #expect(throws: DatabaseError.self) {
            try await library.filesMoved(with: moved, from: folder.path)
        }
        #expect(library.folders == [folder] && library.recordings == before)
        library.reload()
        #expect(library.folders == [folder] && library.recordings == before)

        try await db.write { try $0.execute(sql: "DROP TRIGGER failing") }
        try await library.filesMoved(with: moved, from: folder.path)
        #expect(library.folders == [moved])
        #expect(ids.map { library.row($0)?.exportPath } == ["주간", "예산"].map { moved.path + "/\($0).md" })
        #expect(ids.allSatisfy { library.row($0)?.exportBookmark != nil && library.row($0)?.exportHash == "hash" })
    }

    /// The files are looked for before anything is saved, and a note can be saved elsewhere meanwhile.
    @Test func aFileThatWasSavedElsewhereMeanwhileStaysThere() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let folder = try makeFolder()
        let id = try note("주간", in: folder, at: 1)
        let moved = try move(folder)
        let row = try #require(library.row(id))
        let files = try #require(MovedFiles(of: row, from: folder.path, to: moved.path))
        try library.update(id) { $0.exportPath = "/elsewhere/주간.md" }
        try library.save(moved, with: [id: files])
        #expect(library.folders == [moved])
        #expect(library.row(id)?.exportPath == "/elsewhere/주간.md")
    }
}
