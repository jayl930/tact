import Foundation
import GRDB
@testable import TactCore
import TactEngineKit
import Testing

/// Hears the same each time, or can't read the audio.
private struct FakeEngine: Engine {
    var unreadable = false

    func run(_ job: EngineJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult {
        if unreadable {
            throw EngineError.unreadableAudio
        }
        let segment = Segment(start: 0, end: 1, text: "hello", speaker: 0, track: .mic)
        return .meeting(MeetingResult(segments: [segment], speakers: [], modelID: "fake", embeddingModelID: "fake"))
    }
}

/// What the library couldn't take yet, once it can be written again. The queue tries by itself only after half a
/// minute here: each test says when.
@MainActor
@Suite struct KeptChangesTests {
    private static let malformed = "database disk image is malformed"
    private let db: DatabaseQueue
    private let library: Library

    init() throws {
        db = try AppDatabase.inMemory()
        library = Library(db: db)
    }

    private func makeQueue(_ engine: FakeEngine = FakeEngine(), hasModel: Bool = false) -> ProcessingQueue {
        let context = ProcessingQueue.Context(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        return ProcessingQueue(library: library, engine: engine, removeFile: { _ in nil }, context: { hasModel ? context : nil })
    }

    private func add(_ status: Recording.Status, mode: MeetingMode = .online) throws -> Recording.ID {
        var recording = Recording(title: "Standup", meetingID: nil, startedAt: Date(timeIntervalSince1970: 0), mode: mode, language: "en",
                                  folderID: nil, attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: true)
        recording.status = status
        try library.save(recording)
        return recording.id
    }

    /// SQLite ends each change of a recording like this, but for marking it as being transcribed.
    private func fail(with code: ResultCode, _ message: String, when condition: String = "NEW.status <> 'processing'") throws {
        try db.write { db in
            db.add(function: DatabaseFunction("fails", argumentCount: 0) { _ in
                throw DatabaseError(resultCode: code, message: message)
            })
            // Else a trigger may not use it where SQLite was built to trust none.
            try db.execute(sql: "PRAGMA trusted_schema = ON")
            try db.execute(sql: "CREATE TRIGGER failing BEFORE UPDATE ON recording WHEN \(condition) BEGIN SELECT fails(); END")
        }
    }

    private func fillDisk() throws {
        try fail(with: .SQLITE_FULL, "database or disk is full")
    }

    private func heal() throws {
        try db.write { try $0.execute(sql: "DROP TRIGGER failing") }
    }

    private func row(_ id: Recording.ID) throws -> Recording { try #require(library.row(id)) }

    private func end(_ timing: TranscriptionTiming) -> RecordingEnd {
        RecordingEnd(at: Date(timeIntervalSince1970: 700), duration: 600, pauses: [], timing: timing)
    }

    // MARK: Refused after it waited

    @Test func anEndThatIsRefusedLaterIsTold() throws {
        let id = try add(.recording)
        let queue = makeQueue()
        var told: [ProcessingQueue.Writing] = []
        queue.onUnsavedEnd = { told.append($0) }
        try fillDisk()
        let isSaved = queue.end(id, as: end(.manual)) { Issue.record("It wasn't saved.") }
        #expect(!isSaved && told == [.waits])

        try heal()
        try fail(with: .SQLITE_CORRUPT, Self.malformed)
        queue.kick()
        #expect(told == [.waits, .refused(Self.malformed)])
        #expect(queue.unsaved.isEmpty)
    }

    @Test func anEndThatIsRefusedAtOnceIsToldOnce() throws {
        let id = try add(.recording)
        let queue = makeQueue()
        var told: [ProcessingQueue.Writing] = []
        queue.onUnsavedEnd = { told.append($0) }
        try fail(with: .SQLITE_CORRUPT, Self.malformed)
        let isSaved = queue.end(id, as: end(.manual)) { Issue.record("It wasn't saved.") }
        #expect(!isSaved && told == [.refused(Self.malformed)])
    }

    @Test func aFailureThatIsRefusedLaterIsTold() async throws {
        let id = try add(.queued)
        let queue = makeQueue(FakeEngine(unreadable: true), hasModel: true)
        var told: [String] = []
        queue.onFailure = { _, reason in told.append(reason) }
        try fillDisk()
        queue.kick()
        await queue.worker?.value
        #expect(told.isEmpty && library.row(id)?.status == .processing)

        try heal()
        try fail(with: .SQLITE_CORRUPT, Self.malformed)
        queue.kick()
        #expect(told == [Self.malformed])
    }

    /// Deleted to make room, say. The recording is kept without them.
    @Test func aMeetingAndAFolderThatAreGoneDoNotKeepTheEndBack() throws {
        let meeting = Meeting(name: "Weekly", colorIndex: 0, mode: .online, language: "en", folderID: nil, position: 0)
        let folder = Folder(name: "Notes", path: "/tmp/notes", position: 0)
        try library.save(meeting)
        try library.save(folder)
        let id = try add(.recording)
        let queue = makeQueue()
        var told: [ProcessingQueue.Writing] = []
        queue.onUnsavedEnd = { told.append($0) }
        var end = end(.manual)
        end.refile(as: MeetingAnswer(meetingID: meeting.id, title: "Weekly", mode: .online, language: "en", folderID: folder.id, attendeeIDs: []),
                   lastTitle: "Standup")
        try fillDisk()
        var saved = 0
        _ = queue.end(id, as: end) { saved += 1 }
        try heal()
        try library.delete(meeting)
        try library.delete(folder)
        queue.kick()
        let recording = try row(id)
        #expect(told == [.waits])
        #expect(saved == 1 && recording.status == .waiting && recording.duration == 600)
        #expect(recording.title == "Weekly" && recording.meetingID == nil && recording.folderID == nil)
    }

    @Test func aMeetingThatIsThereIsKept() throws {
        let meeting = Meeting(name: "Weekly", colorIndex: 0, mode: .online, language: "en", folderID: nil, position: 0)
        try library.save(meeting)
        let id = try add(.recording)
        var end = end(.manual)
        end.refile(as: MeetingAnswer(meetingID: meeting.id, title: "Weekly", mode: .online, language: "en", folderID: nil, attendeeIDs: []),
                   lastTitle: "Standup")
        let isSaved = makeQueue().end(id, as: end) {}
        let recording = try row(id)
        #expect(isSaved && recording.meetingID == meeting.id)
    }

    // MARK: On return

    /// Stopped on a full disk, away and back: then there is room.
    @Test func aReturnBeforeTheEndIsSavedCounts() throws {
        let id = try add(.recording)
        let queue = makeQueue()
        try fillDisk()
        _ = queue.end(id, as: end(.onReturn)) {}
        queue.userIsBack()
        queue.userIsBack()
        // The end, and one return.
        #expect(queue.unsaved.count == 2)
        try heal()
        queue.kick()
        #expect(try row(id).status == .queued)
    }

    @Test func aReturnThatFindsRoomCountsToo() throws {
        let id = try add(.recording)
        let queue = makeQueue()
        try fillDisk()
        _ = queue.end(id, as: end(.onReturn)) {}
        try heal()
        queue.userIsBack()
        #expect(try row(id).status == .queued)
    }

    /// Nobody was away since.
    @Test func withoutAReturnItGoesOnWaiting() throws {
        let id = try add(.recording)
        let queue = makeQueue()
        try fillDisk()
        _ = queue.end(id, as: end(.onReturn)) {}
        try heal()
        queue.kick()
        let recording = try row(id)
        #expect(recording.status == .waiting && recording.waitReason == .onReturn)
    }

    // MARK: Deleted and launched

    @Test func aRefusedRecordingIsTriedAgainOnceItIsBackFromDelete() async throws {
        let id = try add(.queued)
        let queue = makeQueue(hasModel: true)
        var told: [Recording.ID] = []
        queue.onFailure = { id, _ in told.append(id) }
        try fail(with: .SQLITE_CORRUPT, Self.malformed, when: "1")
        queue.kick()
        await queue.worker?.value
        #expect(told == [id] && queue.worker == nil)

        try heal()
        let removed = try #require(try queue.delete(id))
        try queue.restore(removed) { $0 }
        await queue.worker?.value
        #expect(try row(id).status == .done)
    }

    /// The app settles such a recording's mode and length then, which it can't before.
    @Test func whatWasCutShortIsToldOnceItIsSaved() throws {
        let cut = try add(.recording, mode: .auto)
        _ = try add(.processing)
        let queue = makeQueue()
        var recovered: [Recording] = []
        queue.onRecovered = { recovered.append($0) }
        try fillDisk()
        queue.start()
        #expect(recovered.isEmpty)
        try heal()
        queue.kick()
        #expect(recovered.map(\.id) == [cut] && recovered.first?.mode == .auto)
        #expect(try row(cut).status == .waiting)
    }

    @Test func withRoomItIsToldAtLaunch() throws {
        let cut = try add(.recording, mode: .auto)
        let queue = makeQueue()
        var recovered: [Recording.ID] = []
        queue.onRecovered = { recovered.append($0.id) }
        queue.start()
        #expect(recovered == [cut])
    }
}
