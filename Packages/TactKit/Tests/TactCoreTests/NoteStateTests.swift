import Foundation
import GRDB
import Testing
@testable import TactCore
@testable import TactEngineKit

/// Hears a voice in any parts.
private struct ListeningEngine: Engine {
    func run(_ job: EngineJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult {
        guard case .embedParts(let job) = job else {
            throw EngineError.crashed
        }
        let seconds = job.parts.reduce(0) { $0 + $1.duration }
        return .voice(VoiceEmbedding(embedding: [1, 0], embeddingModelID: "e", seconds: seconds))
    }
}

/// Undoing a change to a note and making it again: what it says, its name, its file and the voices learned from it.
@MainActor
@Suite struct NoteStateTests {
    private let db: DatabaseQueue
    private let library: Library
    private let teacher: VoiceTeacher
    private let queue: ProcessingQueue
    private let folder: Folder
    private let kim = Person(name: "민준", colorIndex: 0)
    private let lee = Person(name: "서윤", colorIndex: 1)

    init() throws {
        db = try AppDatabase.inMemory()
        let library = Library(db: db)
        self.library = library
        teacher = VoiceTeacher(library: library, engine: ListeningEngine(),
                               sourcesDirectory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
                               language: { .korean }, copyAudio: { _, _ in 600 })
        queue = ProcessingQueue(library: library, engine: ListeningEngine()) { nil }
        let place = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        folder = Folder(name: "회의록", path: place.path, position: 0)
        try library.save(folder)
        try library.save(kim)
        try library.save(lee)
    }

    /// Nobody in it has a name yet. Each speaker says as many lines of 6 seconds as told.
    private func note(_ lines: [Int]) throws -> Recording.ID {
        var segments: [Segment] = []
        for (index, count) in lines.enumerated() {
            for _ in 0..<count {
                let start = Double(segments.count) * 10
                segments.append(Segment(start: start, end: start + 6, text: "포스트맨 회의", speaker: index, track: .mic, quality: 0.9))
            }
        }
        var recording = Recording(title: "회의", meetingID: nil, startedAt: Date(), mode: .inPerson, language: "ko", folderID: folder.id,
                                  attendeeIDs: [], audioDirectory: "/tmp/none-\(UUID())", hasSystemTrack: false)
        recording.status = .done
        recording.result = MeetingResult(segments: segments, speakers: lines.enumerated().map { index, count in
            Speaker(index: index, personID: nil, unknownNumber: index + 1, embedding: [], talkTime: Double(count * 6))
        }, modelID: "m", embeddingModelID: "e")
        try library.save(recording)
        queue.export(recording.id, languageName: "")
        return recording.id
    }

    private func name(_ speaker: Int, in note: Recording.ID, as person: Person, insteadOf old: Person? = nil) async throws {
        try queue.relabel(note, speaker: speaker, as: person.id, languageName: "")
        teacher.named(speaker, in: note, insteadOf: old?.id)
        await teacher.finishLessons(of: note)
    }

    private func state(_ id: Recording.ID) throws -> NoteState { try #require(queue.noteState(id)) }

    /// Where its file is, and what it says.
    private func file(of id: Recording.ID) throws -> [String] {
        let path = try #require(library.recording(id)?.exportPath)
        return [path, try String(contentsOfFile: path, encoding: .utf8)]
    }

    /// Makes a change, takes it back and makes it again, as ⌘Z and ⇧⌘Z do. All is each time as it was.
    private func undoAndRedo(_ id: Recording.ID, _ change: @MainActor () async throws -> Void) async throws {
        let (before, oldFile) = try (state(id), file(of: id))
        try await change()
        let (after, newFile) = try (state(id), file(of: id))
        #expect(after != before && newFile != oldFile)

        try queue.put(back: before, from: after, languageName: "")
        #expect(queue.noteState(id) == before)
        #expect(try file(of: id) == oldFile)
        try queue.put(back: after, from: before, languageName: "")
        #expect(queue.noteState(id) == after)
        #expect(try file(of: id) == newFile)
    }

    // MARK: Back and forth

    @Test func anEdit() async throws {
        let id = try note([1, 1])
        try await undoAndRedo(id) { try queue.edit(id, lines: [0], text: "바뀐 말", languageName: "") }
    }

    @Test func aWordReplacedEverywhere() async throws {
        let id = try note([1, 1])
        try await undoAndRedo(id) {
            try queue.replace(id, places: [WordPlace(line: 0, word: 0), WordPlace(line: 1, word: 0)],
                              with: WordCorrection(heard: "포스트맨", word: "Postman"), languageName: "")
        }
    }

    @Test func aTitleWithItsFile() async throws {
        let id = try note([1])
        try await undoAndRedo(id) { try queue.rename(id, to: "예산", languageName: "") }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 1)
    }

    @Test func aNameWithTheVoiceItTaught() async throws {
        let id = try note([3, 1])
        try await undoAndRedo(id) { try await name(0, in: id, as: kim) }
        #expect(library.clips(of: kim.id).count == 1)
    }

    @Test func aNameThatTookAnothersVoice() async throws {
        let id = try note([3, 1])
        try await name(0, in: id, as: kim)
        try await undoAndRedo(id) { try await name(0, in: id, as: lee, insteadOf: kim) }
        #expect(library.clips(of: kim.id).isEmpty && library.clips(of: lee.id).count == 1)
    }

    /// Without the audio the sample goes from one to the other, and back.
    @Test func aNameThatWasGivenAnothersVoice() async throws {
        let id = try note([3, 1])
        try await name(0, in: id, as: kim)
        try library.update(id) { $0.audioDeleted = true }
        try await undoAndRedo(id) { try await name(0, in: id, as: lee, insteadOf: kim) }
        #expect(library.clips(of: lee.id).count == 1)
    }

    @Test func linesThatTookTheirSpeakerAway() async throws {
        let id = try note([3, 1])
        try await name(0, in: id, as: kim)
        try await undoAndRedo(id) {
            try queue.reassign(id, lines: [0, 1, 2], to: .person(lee.id), languageName: "")
            teacher.linesTaken(from: kim.id, in: id)
        }
        #expect(library.voiceClips.isEmpty)
    }

    @Test func aSplit() async throws {
        let id = try note([3, 5])
        try await name(0, in: id, as: kim)
        try await name(1, in: id, as: kim)
        let group = try #require(library.recording(id)?.result?.group(of: 0))
        try await undoAndRedo(id) {
            try queue.split(id, speaker: group.main.index, languageName: "")
            teacher.wasSplit(group, in: id)
        }
        // Learned again meanwhile, from the voice that kept the name.
        await teacher.finishLessons(of: id)
        #expect(library.clips(of: kim.id).map(\.parts) == [5])
    }

    // MARK: Voices

    /// Learning takes a moment, so the note is often kept before it is over.
    @Test(arguments: [false, true])
    func aVoiceLearnedSinceGoesWhileItCanBeLearnedAgain(audioDeleted: Bool) async throws {
        let id = try note([3, 1])
        let before = try state(id)
        try queue.relabel(id, speaker: 0, as: kim.id, languageName: "")
        teacher.named(0, in: id, insteadOf: nil)
        let after = try state(id)
        await teacher.finishLessons(of: id)
        #expect(after.clips.isEmpty && library.clips(of: kim.id).count == 1)

        try library.update(id) { $0.audioDeleted = audioDeleted }
        try queue.put(back: before, from: after, languageName: "")
        #expect(library.clips(of: kim.id).count == (audioDeleted ? 1 : 0))
    }

    @Test func aVoiceTheChangeDidNotTouchStaysAsItIsNow() async throws {
        let id = try note([3, 1])
        try await name(0, in: id, as: kim)
        let before = try state(id)
        try queue.edit(id, lines: [0], text: "바뀐 말", languageName: "")
        let after = try state(id)
        try library.forgetVoice(of: kim.id, from: id)
        try queue.put(back: before, from: after, languageName: "")
        #expect(library.voiceClips.isEmpty)
    }

    @Test func theVoiceOfSomeoneDeletedDoesNotComeBack() async throws {
        let id = try note([3, 1])
        try await name(0, in: id, as: kim)
        let before = try state(id)
        try queue.reassign(id, lines: [0, 1, 2], to: .person(lee.id), languageName: "")
        teacher.linesTaken(from: kim.id, in: id)
        let after = try state(id)
        try library.delete(kim)
        try queue.put(back: before, from: after, languageName: "")
        #expect(library.recording(id)?.result == before.result)
        #expect(library.voiceClips.isEmpty)
    }

    /// The disk is full as the voices follow: the text stays too, and ⌘Z can be pressed again once there is room.
    @Test(arguments: ["INSERT", "DELETE"])
    func theTextAndTheVoicesGoBackTogetherOrNotAtAll(refused: String) async throws {
        let id = try note([3, 1])
        try await name(0, in: id, as: kim)
        let before = try state(id)
        try await name(0, in: id, as: lee, insteadOf: kim)
        let after = try state(id)
        let oldFile = try file(of: id)
        try await db.write { db in
            try db.execute(sql: "CREATE TRIGGER noRoom BEFORE \(refused) ON voiceClip BEGIN SELECT RAISE(ABORT, 'full'); END")
        }
        #expect(throws: DatabaseError.self) { try queue.put(back: before, from: after, languageName: "") }
        #expect(queue.noteState(id) == after)
        let stored = Library(db: db)
        #expect(stored.recording(id)?.result == after.result && stored.voiceClips == after.clips)
        #expect(try file(of: id) == oldFile)

        try await db.write { try $0.execute(sql: "DROP TRIGGER noRoom") }
        try queue.put(back: before, from: after, languageName: "")
        #expect(queue.noteState(id) == before)
    }

    // MARK: Changed since

    /// A note whose text was edited, as it was before and after.
    private func edited() throws -> (before: NoteState, after: NoteState) {
        let id = try note([1, 1])
        let before = try state(id)
        try queue.edit(id, lines: [0], text: "바뀐 말", languageName: "")
        return (before, try state(id))
    }

    @Test func aNoteTranscribedAgainStaysAsItIs() throws {
        let (before, after) = try edited()
        var new = try #require(before.result)
        new.segments[1].text = "새로 들은 말"
        try library.update(before.id) { $0.result = new }
        #expect(throws: NoteChanged.self) { try queue.put(back: before, from: after, languageName: "") }
        #expect(library.recording(before.id)?.result == new)
    }

    @Test(arguments: [Recording.Status.queued, .processing])
    func aNoteAboutToBeReplacedStaysAsItIs(status: Recording.Status) throws {
        let (before, after) = try edited()
        try library.update(before.id) { $0.status = status }
        #expect(throws: NoteChanged.self) { try queue.put(back: before, from: after, languageName: "") }
        #expect(queue.noteState(before.id) == after)
    }

    @Test(arguments: [Recording.Status.queued, .processing])
    func aTitleGoesBackWhileTheNoteIsTranscribed(status: Recording.Status) throws {
        let id = try note([1, 1])
        let before = try state(id)
        try queue.rename(id, to: "예산", languageName: "")
        let after = try state(id)
        try library.update(id) { $0.status = status }
        try queue.put(back: before, from: after, languageName: "")
        #expect(queue.noteState(id) == before)
        #expect(library.recording(id)?.status == status)
    }

    @Test func aNoteThatIsGoneStaysGone() throws {
        let (before, after) = try edited()
        try library.delete(#require(library.recording(before.id)))
        #expect(throws: NoteChanged.self) { try queue.put(back: before, from: after, languageName: "") }
        #expect(library.recordings.isEmpty)
    }

    /// What the change didn't touch may be another by now, and stays that.
    @Test func aNewTranscriptKeepsNoTitleFromGoingBack() throws {
        let id = try note([1, 1])
        let before = try state(id)
        try queue.rename(id, to: "예산", languageName: "")
        let after = try state(id)
        try queue.edit(id, lines: [0], text: "바뀐 말", languageName: "")
        let text = library.recording(id)?.result
        try queue.put(back: before, from: after, languageName: "")
        #expect(library.recording(id)?.title == "회의" && library.recording(id)?.result == text)

        try queue.rename(id, to: "일정", languageName: "")
        #expect(throws: NoteChanged.self) { try queue.put(back: before, from: after, languageName: "") }
        #expect(library.recording(id)?.title == "일정")
    }

    @Test func aFileEditedOutsideIsLeftAlone() throws {
        let (before, after) = try edited()
        let path = try #require(library.recording(before.id)?.exportPath)
        try "mine".write(toFile: path, atomically: true, encoding: .utf8)
        var changes: [Bool] = []
        queue.onChange = { _, first in changes.append(first) }
        try queue.put(back: before, from: after, languageName: "")
        #expect(queue.noteState(before.id) == before)
        #expect(try file(of: before.id) == [path, "mine"])
        #expect(changes == [false])
    }
}
