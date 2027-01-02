import Foundation
import GRDB
import Testing
import TactEngineKit
@testable import TactCore

/// A library on disk, as the app opens it: read while it is written, searched and indexed beside both, and copied
/// before an update.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LibraryPoolTests {
    /// Says once that something was reached.
    private struct Signal: Sendable {
        private let stream: AsyncStream<Void>
        private let continuation: AsyncStream<Void>.Continuation

        init() {
            (stream, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        }

        func send() {
            continuation.yield()
        }

        func wait() async {
            for await _ in stream {
                return
            }
        }
    }

    private func place() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("Library.sqlite")
    }

    private func recording(saying text: String) -> Recording {
        var recording = Recording(title: text, meetingID: nil, startedAt: Date(timeIntervalSince1970: 0), mode: .inPerson, language: "ko",
                                  folderID: nil, attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: false)
        recording.result = MeetingResult(segments: [Segment(start: 0, end: 1, text: text, speaker: 0, track: .mic)], speakers: [],
                                         modelID: "m", embeddingModelID: "e")
        return recording
    }

    /// The write here ends only once the reads are over: if they waited for it, neither would end.
    @Test func aReadDoesNotWaitForAWrite() async throws {
        let url = place()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let db = try AppDatabase.open(at: url)
        let library = Library(db: db)
        let saved = recording(saying: "견적서")
        try library.save(saved)
        library.dropWhole()

        let writing = Signal()
        let readingIsOver = DispatchSemaphore(value: 0)
        let write = Task.detached {
            try await db.write { db in
                try db.execute(sql: "UPDATE recording SET title = '새 제목'")
                writing.send()
                readingIsOver.wait()
            }
        }
        await writing.wait()
        // Only the time limit cancels this. It lets the write end then, so the test can fail instead of hanging.
        let found = try await withTaskCancellationHandler {
            try await library.transcripts(saying: "견적")
        } onCancel: {
            readingIsOver.signal()
        }
        #expect(found.count == 1)
        // The main actor's own read, and it sees nothing of the change that isn't over.
        #expect(library.recording(saved.id)?.result == saved.result)
        #expect(library.recording(saved.id)?.title == "견적서")
        readingIsOver.signal()
        try await write.value
        library.reload()
        #expect(library.row(saved.id)?.title == "새 제목")
    }

    @Test func everyTextIsIndexedAndFound() async throws {
        let url = place()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let db = try AppDatabase.open(at: url)
        let library = Library(db: db)
        for index in 0..<60 {
            try library.save(recording(saying: "견적서 \(index)"))
        }
        // As the update that brought the index leaves them.
        try await db.write { db in
            let index = try #require(try SearchIndex.name(in: db))
            try db.execute(sql: "DROP TABLE \(index)")
            try SearchIndex.create(in: db)
            try db.execute(sql: "UPDATE recordingText SET indexed = 0")
        }
        #expect(try await library.transcripts(saying: "견적").count == 60)
        await library.indexTexts()
        let left = try await db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM recordingText WHERE indexed = 0") }
        #expect(left == 0)
        #expect(try await library.transcripts(saying: "견적").count == 60)
        // Only the index can tell this without reading a text.
        #expect(try await db.read { try SearchIndex.candidates(for: "없는 말", in: $0).isEmpty })
    }

    /// The search is stopped while it is at the first text: here the connection waits there until that is done.
    @Test func aCancelledSearchEndsAndTheLibraryGoesOn() async throws {
        let url = place()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let reading = Signal()
        let isCancelled = DispatchSemaphore(value: 0)
        var configuration = Configuration()
        configuration.prepareDatabase { db in
            db.trace { event in
                guard case .statement(let statement) = event, statement.sql.hasPrefix("SELECT recordingID, text") else {
                    return
                }
                reading.send()
                isCancelled.wait()
                // The searches after it don't wait.
                isCancelled.signal()
            }
        }
        // Made by the app's own opening, then opened again to watch it.
        try AppDatabase.open(at: url).close()
        let library = Library(db: try DatabasePool(path: url.path, configuration: configuration))
        for index in 0..<5 {
            try library.save(recording(saying: "견적서 \(index)"))
        }
        let search = Task { try await library.transcripts(saying: "견적") }
        await reading.wait()
        search.cancel()
        isCancelled.signal()
        await #expect(throws: CancellationError.self) { try await search.value }

        #expect(try await library.transcripts(saying: "견적").count == 5)
        try library.save(recording(saying: "견적서"))
        #expect(try await library.transcripts(saying: "견적").count == 6)
    }

    // MARK: The copy kept before an update

    /// A library from before the last migration, with its newest row still in the file beside it. The one that has it
    /// open is returned: closing it would bring the main file up to date.
    private func makeOld(at url: URL) throws -> DatabasePool {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let old = try DatabasePool(path: url.path)
        try AppDatabase.migrator.migrate(old, upTo: "v22-others")
        try old.write { try Folder(name: "마지막", path: "/tmp", position: 0).insert($0) }
        let wal = try FileManager.default.attributesOfItem(atPath: url.path + "-wal")[.size] as? Int
        #expect((wal ?? 0) > 0)
        return old
    }

    /// The kept copy, moved away from everything that was beside it.
    private func folders(inCopyOf url: URL) throws -> [String] {
        let backup = AppDatabase.backup(of: url)
        #expect(!FileManager.default.fileExists(atPath: backup.path + "-wal"))
        let alone = url.deletingLastPathComponent().appendingPathComponent("alone.sqlite")
        try FileManager.default.moveItem(at: backup, to: alone)
        let copy = try DatabaseQueue(path: alone.path)
        return try copy.read { db in
            #expect(try String.fetchOne(db, sql: "PRAGMA integrity_check") == "ok")
            #expect(try AppDatabase.migrator.appliedMigrations(db).last == "v22-others")
            return try String.fetchAll(db, sql: "SELECT name FROM folder ORDER BY position")
        }
    }

    @Test func theCopyHasTheNewestChanges() throws {
        let url = place()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let old = try makeOld(at: url)
        let library = Library(db: try AppDatabase.open(at: url))
        #expect(library.folders.map(\.name) == ["마지막"])
        #expect(try folders(inCopyOf: url) == ["마지막"])
        try old.close()
    }

    /// Something that reads the library keeps its main file from being brought up to date: what was written since it
    /// began can't go there.
    @Test func theCopyIsWholeWhileSomethingElseReads() async throws {
        let url = place()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let old = try makeOld(at: url)
        let reading = Signal()
        let isOpened = DispatchSemaphore(value: 0)
        let read = Task.detached {
            try await old.read { db in
                let count = try Folder.fetchCount(db)
                reading.send()
                isOpened.wait()
                return count
            }
        }
        await reading.wait()
        try await old.write { try Folder(name: "그 뒤", path: "/tmp/b", position: 1).insert($0) }
        let opened = Result { try AppDatabase.open(at: url) }
        isOpened.signal()
        #expect(try await read.value == 1)
        let library = Library(db: try opened.get())
        #expect(library.folders.map(\.name) == ["마지막", "그 뒤"])
        #expect(try folders(inCopyOf: url) == ["마지막", "그 뒤"])
        try old.close()
    }

    /// Libraries were in SQLite's older kind of file before. They come along, and that kind of opening still works.
    @Test func aLibraryOfTheOlderKindComesAlong() throws {
        let url = place()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let old = try DatabaseQueue(path: url.path)
        try AppDatabase.migrator.migrate(old)
        try old.write { try Folder(name: "전", path: "/tmp", position: 0).insert($0) }
        #expect(try old.read { try String.fetchOne($0, sql: "PRAGMA journal_mode") } == "delete")
        try old.close()

        let db = try AppDatabase.open(at: url)
        #expect(try db.read { try String.fetchOne($0, sql: "PRAGMA journal_mode") } == "wal")
        try Library(db: db).save(Folder(name: "후", path: "/tmp/b", position: 1))
        try db.close()
        let again = try DatabaseQueue(path: url.path)
        #expect(try again.read { try String.fetchAll($0, sql: "SELECT name FROM folder ORDER BY position") } == ["전", "후"])
    }

    /// Nothing can be made beside the library, as on a disk with no room left: it opens as the kind it is and every
    /// note is read. A change says that it wasn't saved. With room again the library is a pool.
    @Test(.enabled(if: getuid() != 0, "Whoever runs everything may write in any folder"))
    func anOlderLibraryOpensWhereNoFileCanBeMade() throws {
        let url = place()
        let folder = url.deletingLastPathComponent()
        let files = FileManager.default
        defer {
            try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            try? files.removeItem(at: folder)
        }
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = try DatabaseQueue(path: url.path)
        try AppDatabase.migrator.migrate(old)
        try old.write { try Folder(name: "전", path: "/tmp", position: 0).insert($0) }
        try old.close()

        try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        let db = try AppDatabase.open(at: url)
        #expect(db is DatabaseQueue)
        let library = Library(db: db)
        #expect(library.folders.map(\.name) == ["전"])
        #expect(throws: DatabaseError.self) { try library.save(Folder(name: "후", path: "/tmp/b", position: 1)) }
        #expect(library.folders.map(\.name) == ["전"])
        try db.close()

        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        let pool = try AppDatabase.open(at: url)
        #expect(pool is DatabasePool)
        #expect(try pool.read { try String.fetchAll($0, sql: "SELECT name FROM folder ORDER BY position") } == ["전"])
        try pool.close()
    }

    /// The library has been a pool, and Tact was cut off: the last change is only in the pool's second file. What a
    /// pool shares through its third file can't be made, as on a disk with no room left. It opens all the same, with
    /// that change, and is a pool again once the file can be made.
    @Test(.enabled(if: getuid() != 0, "Whoever runs everything may write in any folder"))
    func aLibraryCutOffAsAPoolOpensWhereNoFileCanBeMade() throws {
        let url = place()
        let folder = url.deletingLastPathComponent()
        let cutOff = folder.appendingPathComponent("cut-off")
        let files = FileManager.default
        defer {
            try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cutOff.path)
            try? files.removeItem(at: folder)
        }
        try files.createDirectory(at: cutOff, withIntermediateDirectories: true)
        let first = try AppDatabase.open(at: url)
        try first.write { try Folder(name: "전", path: "/nowhere", position: 0).insert($0) }
        // As the files are while Tact runs, without the third one.
        let copy = cutOff.appendingPathComponent("Library.sqlite")
        for ending in ["", "-wal"] {
            try files.copyItem(atPath: url.path + ending, toPath: copy.path + ending)
        }
        try first.close()

        try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: cutOff.path)
        let db = try AppDatabase.open(at: copy)
        #expect(db is DatabaseQueue)
        #expect(Library(db: db).folders.map(\.name) == ["전"])
        try db.close()

        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cutOff.path)
        let pool = try AppDatabase.open(at: copy)
        #expect(pool is DatabasePool)
        #expect(try pool.read { try String.fetchAll($0, sql: "SELECT name FROM folder ORDER BY position") } == ["전"])
        try pool.close()
    }

    /// The same for a library that was closed in good order: its second file is there and empty, as macOS leaves it.
    @Test(.enabled(if: getuid() != 0, "Whoever runs everything may write in any folder"))
    func aLibraryClosedAsAPoolOpensWhereNoFileCanBeMade() throws {
        let url = place()
        let folder = url.deletingLastPathComponent()
        let files = FileManager.default
        defer {
            try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            try? files.removeItem(at: folder)
        }
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let first = try AppDatabase.open(at: url)
        try first.write { try Folder(name: "전", path: "/nowhere", position: 0).insert($0) }
        try first.close()
        try? files.removeItem(atPath: url.path + "-shm")
        if !files.fileExists(atPath: url.path + "-wal") {
            #expect(files.createFile(atPath: url.path + "-wal", contents: nil))
        }

        try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        let db = try AppDatabase.open(at: url)
        #expect(db is DatabaseQueue)
        #expect(Library(db: db).folders.map(\.name) == ["전"])
        try db.close()
    }
}
