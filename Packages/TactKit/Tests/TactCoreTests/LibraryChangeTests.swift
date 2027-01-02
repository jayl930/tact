import Foundation
import GRDB
import Testing
import TactEngineKit
@testable import TactCore

/// What one change to a recording writes, and what the library holds after it without reading everything again.
@MainActor
@Suite struct LibraryChangeTests {
    private let db: DatabaseQueue
    private let library: Library

    init() throws {
        db = try AppDatabase.inMemory()
        library = Library(db: db)
    }

    private func makeRecording(_ title: String = "t", at seconds: Double = 0) -> Recording {
        Recording(title: title, meetingID: nil, startedAt: Date(timeIntervalSince1970: seconds), mode: .inPerson, language: "ko",
                  folderID: nil, attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: false)
    }

    private func transcript(_ text: String) -> MeetingResult {
        MeetingResult(segments: [Segment(start: 0, end: 1, text: text, speaker: 0, track: .mic)], speakers: [],
                      modelID: "m", embeddingModelID: "e")
    }

    private func summary(_ text: String) -> MeetingSummary {
        MeetingSummary(text: text, pluginID: nil, pluginName: "p", createdAt: Date(timeIntervalSince1970: 1_700_000_000))
    }

    /// One with both parts.
    private func saveWhole() throws -> Recording.ID {
        var recording = makeRecording()
        recording.result = transcript("견적서")
        recording.summary = summary("요약")
        try library.save(recording)
        return recording.id
    }

    // MARK: Transcript and summary

    private func stored(_ column: String) throws -> Data? {
        try db.read { try Data.fetchOne($0, sql: "SELECT CAST(\(column) AS BLOB) FROM recordingBody") }
    }

    /// The other part is put there as nothing in Tact would write it: writing it again would change it.
    private func mark(_ column: String) throws -> Data? {
        try db.write { try $0.execute(sql: "UPDATE recordingBody SET \(column) = ' ' || \(column)") }
        return try stored(column)
    }

    @Test func aSummaryLeavesTheTranscriptAsItIsStored() throws {
        let id = try saveWhole()
        let before = try mark("result")
        try library.update(id) { $0.summary = summary("새 요약") }
        #expect(try stored("result") == before)
        var row = try #require(library.row(id))
        row.summary = summary("또 새 요약")
        try library.update(row)
        try library.save(row)
        #expect(try stored("result") == before)
        #expect(Library(db: db).recording(id)?.summary?.text == "또 새 요약")
        #expect(Library(db: db).recording(id)?.result == transcript("견적서"))
    }

    @Test func aCorrectionLeavesTheSummaryAsItIsStored() async throws {
        let id = try saveWhole()
        let before = try mark("summary")
        try library.update(id) { $0.result = transcript("예산") }
        #expect(try stored("summary") == before)
        let text = try await db.read { try String.fetchOne($0, sql: "SELECT text FROM recordingText") }
        #expect(text == "예산")
        #expect(try await library.transcripts(saying: "예산").count == 1)
        #expect(try await library.transcripts(saying: "견적").isEmpty)
        #expect(Library(db: db).recording(id)?.summary == summary("요약"))
    }

    /// Nothing else that is changed writes either of them.
    @Test func aNewTitleWritesNeither() throws {
        let id = try saveWhole()
        let result = try mark("result"), kept = try mark("summary")
        try library.update(id) { $0.title = "새 제목" }
        try library.save(try #require(library.row(id)))
        #expect(try stored("result") == result)
        #expect(try stored("summary") == kept)
    }

    @Test(arguments: [true, false])
    func bothPartsAreThereAfterEitherChange(isOpen: Bool) throws {
        let id = try saveWhole()
        func look(_ text: String, _ summed: String) {
            let whole = library.recording(id)
            #expect(whole?.result == transcript(text))
            #expect(whole?.summary == summary(summed))
            #expect(Library(db: db).recording(id) == whole)
        }
        func close() {
            if !isOpen {
                library.dropWhole()
            }
        }
        look("견적서", "요약")
        close()
        try library.update(id) { $0.summary = summary("새 요약") }
        look("견적서", "새 요약")
        close()
        try library.update(id) { $0.result = transcript("예산") }
        look("예산", "새 요약")
        close()
        var row = try #require(library.row(id))
        row.summary = summary("셋째")
        try library.update(row)
        look("예산", "셋째")
    }

    /// Its first summary, which the transcript kept before knows nothing of.
    @Test func theFirstSummaryJoinsTheOpenTranscript() throws {
        var recording = makeRecording()
        recording.result = transcript("견적서")
        try library.save(recording)
        #expect(library.recording(recording.id)?.summary == nil)
        try library.update(recording.id) { $0.summary = summary("요약") }
        let whole = library.recording(recording.id)
        #expect(whole?.result == transcript("견적서"))
        #expect(whole?.summary == summary("요약"))
    }

    // MARK: What is kept

    @Test func theOneUsedLongestAgoMakesRoom() {
        var kept = WholeRecordings()
        let all = (0...WholeRecordings.most).map { makeRecording("\($0)") }
        for recording in all.dropLast() {
            kept.keep(recording)
        }
        // The first is open: it was looked at after the others.
        let open = kept.find(all[0].id)
        #expect(open == all[0])
        kept.keep(all[WholeRecordings.most])
        let found = all.map { kept.find($0.id)?.title }
        #expect(found[0] == "0")
        #expect(found[1] == nil)
        #expect(found.compactMap(\.self).count == WholeRecordings.most)
    }

    @Test func keepingOneAgainTakesNoOtherPlace() {
        var kept = WholeRecordings()
        let all = (0..<WholeRecordings.most).map { makeRecording("\($0)") }
        for recording in all {
            kept.keep(recording)
        }
        var changed = all[3]
        changed.title = "새 제목"
        kept.keep(changed)
        let titles = all.map { kept.find($0.id)?.title }
        #expect(titles.compactMap(\.self).count == WholeRecordings.most)
        #expect(titles[3] == "새 제목")
        kept.remove(changed.id)
        let gone = kept.find(changed.id)
        #expect(gone == nil)
    }

    // MARK: Voices

    @Test func voicesFollowEveryChangeOfARecording() throws {
        let dana = Person(name: "Dana", colorIndex: 0)
        try library.save(dana)
        let recording = makeRecording()
        try library.save(recording)
        func clip(_ seconds: Double) -> VoiceClip {
            VoiceClip(personID: dana.id, source: "t", duration: 9, embedding: [1, 0.5], embeddingModelID: "e",
                      createdAt: Date(timeIntervalSince1970: seconds), recordingID: recording.id)
        }
        func follows(_ count: Int) -> Bool {
            let held = library.voiceClips
            return held.count == count && held == Library(db: db).voiceClips
        }
        // Dates with more to them than is stored, two at the same time, and one between others.
        let old = clip(10.123_456_7), new = clip(30.987_654_3), middle = clip(20), same = clip(20)
        try library.update(recording.id, adding: [new, old]) { _ in }
        #expect(follows(2))
        try library.update(recording.id, adding: [middle]) { _ in }
        try library.update(recording.id, adding: [same]) { _ in }
        #expect(follows(4))
        #expect(library.voiceClips.map(\.id) == [new.id, middle.id, same.id, old.id])
        // One goes as another comes, and one is saved again.
        var longer = old
        longer.duration = 20
        try library.update(recording.id, removing: [middle], adding: [longer]) { _ in }
        #expect(follows(3))
        #expect(library.voiceClips.last?.duration == 20)

        // What was learned stays, without the link.
        try library.delete(recording)
        #expect(follows(3))
        #expect(library.voiceClips.allSatisfy { $0.recordingID == nil })
    }

    // MARK: A damaged row

    @Test func oneDamagedRowLeavesTheRest() throws {
        let all = (0..<3).map { makeRecording("\($0)", at: Double($0)) }
        for recording in all {
            try library.save(recording)
        }
        try db.write { try $0.execute(sql: "UPDATE recording SET status = 'nonsense' WHERE id = ?", arguments: [all[1].id]) }
        let damaged = Library(db: db)
        #expect(damaged.recordings.map(\.title) == ["2", "0"])
        // Its sound must not be taken for a recording's that is gone.
        #expect(!damaged.hasReadRecordings)
        try damaged.update(all[0].id) { $0.title = "새 제목" }
        #expect(damaged.row(all[0].id)?.title == "새 제목")

        try db.write { try $0.execute(sql: "UPDATE recording SET status = 'done'") }
        damaged.reload()
        #expect(damaged.recordings.count == 3)
        #expect(damaged.hasReadRecordings)
    }

    // MARK: A folder and what is in it

    private func makeFolder() throws -> (folder: Folder, notes: [Recording.ID]) {
        let folder = Folder(name: "회의록", path: "/tmp/old", position: 0)
        try library.save(folder)
        var notes: [Recording.ID] = []
        for index in 0..<5 {
            var recording = makeRecording("\(index)", at: Double(index))
            recording.result = transcript("견적서")
            recording.folderID = folder.id
            recording.exportPath = "/tmp/old/\(index).md"
            try library.save(recording)
            notes.append(recording.id)
        }
        return (folder, notes)
    }

    private func move(_ recording: inout Recording) {
        recording.exportPath = recording.exportPath?.replacingOccurrences(of: "/tmp/old/", with: "/tmp/new/")
    }

    @Test func aFolderMovesWithItsNotes() throws {
        let (folder, notes) = try makeFolder()
        var moved = folder
        moved.path = "/tmp/new"
        // One of them was deleted meanwhile.
        try library.update(moved, changing: notes + [UUID()], move)
        #expect(library.folders == [moved])
        #expect(notes.allSatisfy { library.row($0)?.exportPath?.hasPrefix("/tmp/new/") == true })
        #expect(library.fileCounts[folder.id] == 5)
        #expect(library.recording(notes[0])?.result == transcript("견적서"))
        let anew = Library(db: db)
        #expect(anew.folders == library.folders && anew.recordings == library.recordings && anew.fileCounts == library.fileCounts)
    }

    @Test func aFolderStaysWhenOneNoteCannotMove() throws {
        let (folder, notes) = try makeFolder()
        try db.write { db in
            try db.execute(sql: """
                CREATE TRIGGER full BEFORE UPDATE ON recording WHEN NEW.exportPath = '/tmp/new/2.md'
                BEGIN SELECT RAISE(ABORT, 'full'); END
                """)
        }
        var moved = folder
        moved.path = "/tmp/new"
        let before = library.recordings
        #expect(throws: DatabaseError.self) { try library.update(moved, changing: notes, move) }
        #expect(library.folders == [folder] && library.recordings == before)
        let anew = Library(db: db)
        #expect(anew.folders == [folder] && anew.recordings == before)
    }

    @Test func aDeletedFolderChangesNothing() throws {
        let (folder, notes) = try makeFolder()
        try library.delete(folder)
        let before = library.recordings
        try library.update(folder, changing: notes, move)
        #expect(library.folders.isEmpty && library.recordings == before)
        #expect(Library(db: db).recordings == before)
    }
}
