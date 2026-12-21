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
                                  language: "en", folderID: library.folders.first?.id, attendeeIDs: [], audioDirectory: "/tmp",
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

        await world.library.findFiles(scan: false)
        #expect(world.library.missingFiles == [path])
        await world.library.findFiles(scan: true)
        #expect(world.path == pulled.path)
        #expect(world.library.missingFiles.isEmpty)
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
