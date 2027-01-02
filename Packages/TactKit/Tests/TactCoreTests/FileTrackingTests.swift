import Foundation
import Testing
import TactEngineKit
@testable import TactCore

private struct NoEngine: Engine {
    func run(_ job: EngineJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult {
        throw EngineError.crashed
    }
}

private final class Removed: @unchecked Sendable {
    var paths: [String] = []
}

/// Tact writes a file only where it left it, as it left it. Others are followed, never made again.
@MainActor
@Suite struct FileTrackingTests {
    @MainActor
    private struct World {
        let library: Library
        let folder: URL
        let queue: ProcessingQueue
        let id: Recording.ID
        let removed: Removed

        var path: String? { library.recording(id)?.exportPath }
        func text(_ path: String) throws -> String { try String(contentsOfFile: path, encoding: .utf8) }
    }

    private func make() throws -> World {
        let library = try Library(db: AppDatabase.inMemory())
        // Where macOS says the file is: /private/var, not /var.
        let temp = try #require(FileManager.default.temporaryDirectory.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath)
        let folder = URL(fileURLWithPath: temp).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try library.seedIfEmpty()
        try library.save(Folder(name: "Transcripts", path: folder.path, position: 0))
        var recording = Recording(title: "Standup", meetingID: nil, startedAt: Date(timeIntervalSince1970: 0), mode: .inPerson,
                                  language: "en", folderID: library.folders.first?.id, attendeeIDs: [], audioDirectory: "/nowhere",
                                  hasSystemTrack: false)
        recording.status = .done
        recording.result = MeetingResult(
            segments: [Segment(start: 0, end: 1, text: "hello", speaker: 0, track: .mic)],
            speakers: [Speaker(index: 0, personID: nil, unknownNumber: 1, embedding: [], talkTime: 1)],
            modelID: "fake",
            embeddingModelID: "fake"
        )
        try library.save(recording)
        let removed = Removed()
        let queue = ProcessingQueue(library: library, engine: NoEngine(), removeFile: { removed.paths.append($0.path); return nil },
                                    context: { nil })
        queue.export(recording.id, languageName: "English")
        return World(library: library, folder: folder, queue: queue, id: recording.id, removed: removed)
    }

    @Test func aDeletedFileIsNotMadeAgainUntilSavedAgain() throws {
        let world = try make()
        let path = try #require(world.path)
        #expect(try world.text(path).hasSuffix("<!-- tact-id: \(world.id.uuidString.lowercased()) -->\n"))
        try FileManager.default.removeItem(atPath: path)

        try world.queue.edit(world.id, lines: [0], text: "changed", languageName: "English")
        try world.queue.rename(world.id, to: "Renamed", languageName: "English")
        #expect(try FileManager.default.contentsOfDirectory(atPath: world.folder.path).isEmpty)
        #expect(world.path == path)

        try world.queue.saveAgain(world.id, languageName: "English")
        let again = try #require(world.path)
        #expect(try world.text(again).contains("changed"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: world.folder.path).count == 1)
    }

    @Test func aFileMovedOnThisMacIsFollowedAndLeftAlone() throws {
        let world = try make()
        let path = try #require(world.path)
        let archive = world.folder.appendingPathComponent("Archive")
        try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
        let moved = archive.appendingPathComponent("Standup notes.md").path
        try FileManager.default.moveItem(atPath: path, toPath: moved)
        let before = try world.text(moved)

        #expect(try !world.queue.edit(world.id, lines: [0], text: "changed", languageName: "English"))
        #expect(world.path == moved)
        #expect(world.library.recording(world.id)?.exportHash == nil)
        #expect(try world.text(moved) == before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: world.folder.path) == ["Archive"])

        // Someone else's file now: deleting the transcript leaves it.
        try world.queue.delete(world.id)
        #expect(!world.removed.paths.contains(moved))
    }

    @Test func aFileFromElsewhereIsFoundByItsHiddenLine() async throws {
        let world = try make()
        let path = try #require(world.path)
        // A git pull: the old file goes, a new one with the same text comes under another name.
        let pulled = world.folder.appendingPathComponent("Team").appendingPathComponent("standup.md")
        try FileManager.default.createDirectory(at: pulled.deletingLastPathComponent(), withIntermediateDirectories: true)
        try world.text(path).write(to: pulled, atomically: true, encoding: .utf8)
        try FileManager.default.removeItem(atPath: path)

        await world.library.findFiles(of: world.id)
        #expect(world.path == pulled.path)
        #expect(world.library.recording(world.id)?.exportHash == nil)
        #expect(world.library.missingFiles.isEmpty)
    }

    @Test func aFileThatIsGoneIsNamedUntilItIsBack() async throws {
        let world = try make()
        let path = try #require(world.path)
        let text = try world.text(path)
        try FileManager.default.removeItem(atPath: path)
        await world.library.findFiles(of: world.id)
        #expect(world.library.missingFiles == [path] && world.path == path)

        try text.write(toFile: path, atomically: true, encoding: .utf8)
        await world.library.findFiles(of: world.id)
        #expect(world.library.missingFiles.isEmpty && world.path == path)
        // Still as Tact wrote it, so still Tact's to write.
        #expect(world.library.recording(world.id)?.exportHash != nil)
    }

    /// Pulled in after the folders were read: not seen until they are read again, as Save again does.
    @Test func savingAgainLooksOnceMore() async throws {
        let world = try make()
        let path = try #require(world.path)
        let text = try world.text(path)
        try FileManager.default.removeItem(atPath: path)
        await world.library.findFiles(of: world.id)
        let pulled = world.folder.appendingPathComponent("pulled.md")
        try text.write(to: pulled, atomically: true, encoding: .utf8)
        await world.library.findFiles(of: world.id)
        #expect(world.path == path)
        await world.library.findFiles(of: world.id, fresh: true)
        #expect(world.path == pulled.path && world.library.missingFiles.isEmpty)
    }

    /// Another note took the name a file was found under: it isn't this recording's.
    @Test func aNoteWithoutTheLineIsNotTaken() async throws {
        let world = try make()
        let path = try #require(world.path)
        let moved = world.folder.appendingPathComponent("moved.md")
        try world.text(path).write(to: moved, atomically: true, encoding: .utf8)
        try FileManager.default.removeItem(atPath: path)
        // The folders are read now, for another recording.
        world.library.fileScan = FileScan(folders: Set(world.library.folders.map(\.url.standardizedFileURL.path)), date: Date(),
                                          files: Task { [mark = FileKind.transcript.mark(world.id)] in [mark: [moved]] })
        try "a stranger's note".write(to: moved, atomically: true, encoding: .utf8)
        await world.library.findFiles(of: world.id)
        #expect(world.path == path && world.library.missingFiles == [path])
    }

    @Test func theHiddenLineIsFoundAtTheEndOrAbove() throws {
        let world = try make()
        let mark = FileKind.transcript.mark(world.id)
        let long = String(repeating: "회의 내용 ", count: 500)
        let files = ["end.md": long + mark + "\n", "above.md": mark + "\n" + long, "none.md": long, "short.md": mark]
        let folder = world.folder.appendingPathComponent("Scan")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, text) in files {
            try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        #expect(Set(FileFinder.scan([folder])[mark]?.map(\.lastPathComponent) ?? []) == ["end.md", "above.md", "short.md"])
    }

    @Test func aFileEditedOutsideTactIsNeverOverwrittenOrTrashed() throws {
        let world = try make()
        let path = try #require(world.path)
        try "team notes".write(toFile: path, atomically: true, encoding: .utf8)
        #expect(try !world.queue.edit(world.id, lines: [0], text: "changed", languageName: "English"))
        #expect(try world.text(path) == "team notes")
        try world.queue.delete(world.id)
        #expect(!world.removed.paths.contains(path))
    }
}
