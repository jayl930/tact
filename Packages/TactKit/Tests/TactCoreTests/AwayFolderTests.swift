import Foundation
import GRDB
import os
@testable import TactCore
import TactEngineKit
import Testing

private struct NoEngine: Engine {
    func run(_ job: EngineJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult {
        throw EngineError.unreadableAudio
    }
}

/// The folders whose drive isn't connected, and every time one was asked about.
private final class Drives: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (away: Set<String>(), asked: [String]()))

    func take(_ folder: Folder) { state.withLock { _ = $0.away.insert(folder.path) } }
    func bringBack(_ folder: Folder) { state.withLock { _ = $0.away.remove(folder.path) } }

    func isThere(_ path: String) -> Bool {
        state.withLock {
            $0.asked.append(path)
            return !$0.away.contains(path)
        }
    }

    /// What was asked since the last time this was called.
    func asked() -> [String] {
        state.withLock { state in
            defer { state.asked = [] }
            return state.asked
        }
    }
}

/// Files that couldn't be written because their folder's drive is away. The folders are real, so what is written can
/// be looked at; only whether they are there is made up.
@MainActor
@Suite struct AwayFolderTests {
    private let db: DatabaseQueue
    private let library: Library
    private let queue: ProcessingQueue
    private let summarizer: Summarizer
    private let drives = Drives()
    /// Everything the library's database was asked to do, while `statements(during:)` listens.
    private let log = OSAllocatedUnfairLock(initialState: [String]())
    private let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    init() throws {
        db = try AppDatabase.inMemory()
        library = Library(db: db)
        let exporter = TranscriptExporter(isThere: { [drives] in drives.isThere($0) })
        queue = ProcessingQueue(library: library, engine: NoEngine(), exporter: exporter) { nil }
        summarizer = Summarizer(library: library, secrets: MemoryPluginSecrets(), exporter: exporter)
    }

    private func folder(_ name: String) throws -> Folder {
        let place = base.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let folder = Folder(name: name, path: place.path, position: library.folders.count)
        try library.save(folder)
        return folder
    }

    /// A note whose transcript, or whose summary, belongs in the folder and has no file yet. The one with the highest
    /// `age` is the last in the list.
    @discardableResult
    private func note(_ title: String, _ kind: FileKind, in folder: Folder, age: Double = 0) throws -> Recording.ID {
        var recording = Recording(title: title, meetingID: nil, startedAt: Date(timeIntervalSince1970: 1_000_000 - age * 1_000),
                                  mode: .inPerson, language: "en", folderID: nil, attendeeIDs: [], audioDirectory: "/nowhere",
                                  hasSystemTrack: false)
        recording.status = .done
        let segment = Segment(start: 0, end: 1, text: "hello", speaker: 0, track: .mic)
        recording.result = MeetingResult(segments: [segment], speakers: [], modelID: "m", embeddingModelID: "e")
        switch kind {
        case .transcript:
            recording.folderID = folder.id
        case .summary:
            recording.summary = MeetingSummary(text: "- Ship.", pluginID: nil, pluginName: "Alli", createdAt: Date(timeIntervalSince1970: 100))
            recording.summaryFolderID = folder.id
        }
        try library.save(recording)
        return recording.id
    }

    /// What the app does when a drive is connected, until all of it is done.
    private func saveMissingFiles() async {
        let saving = queue.saveMissingFiles { $0 }
        summarizer.saveMissingFiles()
        await saving.value
        await summarizer.fileWriting?.value
    }

    private func hasError(_ id: Recording.ID, _ kind: FileKind) -> Bool {
        switch kind {
        case .transcript: library.row(id)?.fileNotSaved == true
        case .summary: summarizer.fileErrors[id] != nil
        }
    }

    private func path(of id: Recording.ID, _ kind: FileKind) -> String? {
        let row = library.row(id)
        return kind == .transcript ? row?.exportPath : row?.summaryPath
    }

    private func files(in folder: Folder) throws -> Int { try FileManager.default.contentsOfDirectory(atPath: folder.path).count }

    /// Every read and write of the library while `work` runs. No note is in memory whole when it starts.
    private func statements(during work: () async -> Void) async throws -> [String] {
        library.dropWhole()
        try await db.write { [log] db in
            db.trace { event in
                let statement = event.description
                log.withLock { $0.append(statement) }
            }
        }
        // The end of that transaction isn't the work's.
        log.withLock { $0 = [] }
        await work()
        let statements = log.withLock { $0 }
        try await db.write { $0.trace(options: []) }
        return statements
    }

    @Test(.timeLimit(.minutes(1)), arguments: [FileKind.transcript, .summary])
    func nothingIsReadOrWrittenWhileTheFolderIsAway(_ kind: FileKind) async throws {
        let drive = try folder("Drive")
        drives.take(drive)
        let ids = try ["One", "Two", "Three"].map { try note($0, kind, in: drive) }
        await saveMissingFiles()
        #expect(ids.allSatisfy { hasError($0, kind) })

        _ = drives.asked()
        let statements = try await statements { await saveMissingFiles() }
        #expect(statements.isEmpty)
        // One question is enough for all of them.
        #expect(drives.asked() == [drive.path])
        #expect(ids.allSatisfy { hasError($0, kind) })
        #expect(try files(in: drive) == 0)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [FileKind.transcript, .summary])
    func theFilesAreWrittenOnceTheFolderIsBack(_ kind: FileKind) async throws {
        let drive = try folder("Drive")
        drives.take(drive)
        let ids = try ["One", "Two", "Three"].map { try note($0, kind, in: drive) }
        await saveMissingFiles()
        await saveMissingFiles()
        #expect(ids.allSatisfy { path(of: $0, kind) == nil })

        drives.bringBack(drive)
        await saveMissingFiles()
        #expect(ids.allSatisfy { path(of: $0, kind) != nil && !hasError($0, kind) })
        #expect(try files(in: drive) == 3)
    }

    /// One made since the others failed says why it has no file, too.
    @Test(.timeLimit(.minutes(1)), arguments: [FileKind.transcript, .summary])
    func aNoteWithoutAnErrorGetsItOnceAndIsThenLeftAlone(_ kind: FileKind) async throws {
        let drive = try folder("Drive")
        drives.take(drive)
        try note("Old", kind, in: drive)
        await saveMissingFiles()
        let new = try note("New", kind, in: drive, age: 1)
        #expect(!hasError(new, kind))
        await saveMissingFiles()
        #expect(hasError(new, kind))
        let statements = try await statements { await saveMissingFiles() }
        #expect(statements.isEmpty)
        #expect(hasError(new, kind) && path(of: new, kind) == nil)
    }

    /// One drive being away holds back nothing of another.
    @Test(.timeLimit(.minutes(1)), arguments: [FileKind.transcript, .summary])
    func aFolderThatIsBackMeanwhileGetsItsFilesInTheSameRun(_ kind: FileKind) async throws {
        let (drive, place) = try (folder("Drive"), folder("Notes"))
        drives.take(drive)
        let passed = try note("Passed over by then", kind, in: drive, age: 0)
        let waiting = try note("Still in line", kind, in: drive, age: 2)
        await saveMissingFiles()
        let other = try note("Other", kind, in: place, age: 1)
        var begun = 0
        // Called as each of them is about to be written, or just was.
        let isBack = { [drives, queue, summarizer] in
            begun += 1
            if begun == 1 {
                drives.bringBack(drive)
                queue.saveMissingFiles { $0 }
                summarizer.saveMissingFiles()
            }
        }
        switch kind {
        case .transcript: queue.onExport = { _, _ in isBack() }
        case .summary: summarizer.languageName = { isBack(); return $0 }
        }
        await saveMissingFiles()
        #expect([passed, waiting, other].allSatisfy { path(of: $0, kind) != nil && !hasError($0, kind) })
        // Each was written once.
        #expect(begun == 3)
        #expect(try files(in: drive) == 2 && files(in: place) == 1)
    }

    /// Its file is there already, from before, and has to follow the transcript: it is the file's own folder that counts.
    @Test(.timeLimit(.minutes(1))) func aFileThatIsBehindWaitsForItsDriveToo() async throws {
        let drive = try folder("Drive")
        let id = try note("One", .transcript, in: drive)
        await saveMissingFiles()
        let path = try #require(self.path(of: id, .transcript))
        let error = Recording.fileErrorPrefix + "The disk is full."
        try library.update(id) {
            $0.title = "Renamed"
            $0.lastError = error
        }
        drives.take(drive)
        let statements = try await statements { await saveMissingFiles() }
        #expect(statements.isEmpty)
        #expect(library.row(id)?.lastError == error)

        drives.bringBack(drive)
        await saveMissingFiles()
        #expect(library.row(id)?.lastError == nil && library.row(id)?.exportPath == path)
        #expect(try String(contentsOfFile: path, encoding: .utf8).contains("Renamed"))
        #expect(try files(in: drive) == 1)
    }
}
