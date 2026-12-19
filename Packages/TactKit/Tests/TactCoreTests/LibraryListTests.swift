import Foundation
import GRDB
import Testing
import TactEngineKit
@testable import TactCore

private func makeRecording(title: String = "t", startedAt: Date = Date()) -> Recording {
    Recording(title: title, meetingID: nil, startedAt: startedAt, mode: .inPerson, language: "ko",
              folderID: nil, attendeeIDs: [], audioDirectory: "/tmp", hasSystemTrack: false)
}

private func transcript(_ lines: [String], people: [UUID?] = [nil]) -> MeetingResult {
    MeetingResult(
        segments: lines.enumerated().map { index, text in
            Segment(start: Double(index), end: Double(index) + 1, text: text, speaker: 0, track: .mic)
        },
        speakers: people.enumerated().map { Speaker(index: $0.offset, personID: $0.element, unknownNumber: nil, embedding: [], talkTime: 1) },
        modelID: "m",
        embeddingModelID: "e"
    )
}

@MainActor
@Suite struct LibraryListTests {
    /// The list holds recordings without their transcripts; asking for one gives it whole.
    @Test func listsWithoutTranscriptsAndReadsOneWhole() throws {
        let db = try AppDatabase.inMemory()
        let jisoo = UUID()
        var recording = makeRecording()
        recording.status = .done
        recording.result = transcript(["견적서 보낼게요"], people: [jisoo, nil])
        recording.summary = MeetingSummary(text: "요약", pluginID: nil, pluginName: "p", createdAt: Date(timeIntervalSince1970: 1_700_000_000))
        try Library(db: db).save(recording)

        let library = Library(db: db)
        let row = try #require(library.recordings.first)
        #expect(row.result == nil && row.summary == nil)
        #expect(row.isListed && row.transcribed && row.hasSummary)
        #expect(row.namedSpeakers == [jisoo] && row.voiceCount == 2)
        #expect(TranscriptFilter(personIDs: [jisoo]).matches(row))
        let whole = try #require(library.recording(recording.id))
        #expect(whole.result == recording.result && whole.summary == recording.summary)
    }

    /// Saving a row from the list changes what it changes and keeps the transcript and summary.
    @Test func savingAListedRowKeepsTheTranscript() throws {
        let db = try AppDatabase.inMemory()
        var recording = makeRecording()
        recording.result = transcript(["하나"])
        recording.summary = MeetingSummary(text: "요약", pluginID: nil, pluginName: "p", createdAt: Date(timeIntervalSince1970: 1_700_000_000))
        try Library(db: db).save(recording)

        let library = Library(db: db)
        var row = try #require(library.recordings.first)
        row.title = "새 제목"
        try library.save(row)
        try library.update(row)
        let stored = try #require(try db.read { try Recording.fetchOne($0, key: recording.id) })
        #expect(stored.title == "새 제목" && stored.result == recording.result && stored.summary == recording.summary)
        #expect(library.recording(recording.id)?.result == recording.result)
        #expect(library.recordings.first?.result == nil)
    }

    /// A changed transcript is searched as it is now; a deleted one isn't searched at all.
    @Test func searchFollowsTheTranscript() async throws {
        let library = try Library(db: AppDatabase.inMemory())
        var recording = makeRecording()
        recording.result = transcript(["다음 분기 견적서 양식은", "견적서는 금요일까지, 견적서 최종본"])
        try library.save(recording)

        let found = try await library.transcripts(saying: "견적서")
        let match = try #require(found[recording.id])
        #expect(match.count == 3)
        #expect(match.before == "다음 분기 " && match.found == "견적서" && match.after == " 양식은")

        try library.update(recording.id) { $0.result = transcript(["예산 이야기만"]) }
        #expect(try await library.transcripts(saying: "견적서").isEmpty)
        #expect(try await library.transcripts(saying: "예산")[recording.id]?.count == 1)

        try library.delete(try #require(library.recording(recording.id)))
        #expect(try await library.transcripts(saying: "예산").isEmpty)
    }

    /// What is typed is looked for as written: % and _ are no wildcards, and case doesn't matter.
    @Test func searchTakesTextAsWritten() async throws {
        let library = try Library(db: AppDatabase.inMemory())
        var recording = makeRecording()
        recording.result = transcript(["LLM 성능 50% 개선", "file_name"])
        try library.save(recording)

        #expect(try await library.transcripts(saying: "llm")[recording.id]?.found == "LLM")
        #expect(try await library.transcripts(saying: "50%")[recording.id] != nil)
        #expect(try await library.transcripts(saying: "0%개").isEmpty)
        #expect(try await library.transcripts(saying: "fil_").isEmpty)
        #expect(try await library.transcripts(saying: "%").count == 1)
    }

    @Test func snippetIsCutAroundTheWords() throws {
        let long = String(repeating: "가", count: 40) + " 견적서 " + String(repeating: "나", count: 100)
        let match = try #require(TextMatch(finding: "견적서", in: long))
        #expect(match.before.hasPrefix("… ") && match.before.count <= TextMatch.context + 2)
        #expect(match.after.hasSuffix(" …"))
        #expect(TextMatch(finding: "없음", in: long) == nil)
        #expect(TextMatch.ranges(of: "ab", in: "AB ab aB").count == 3)
    }

    /// Updating from the version before: the list's fields and the text to search come from the
    /// transcripts already there.
    @Test func updateFillsTheListFieldsAndTheText() throws {
        let db = try DatabaseQueue()
        try AppDatabase.migrator.migrate(db, upTo: "v13-file-bookmarks")
        let jisoo = UUID()
        var recording = makeRecording()
        recording.result = transcript(["예전 회의 견적서"], people: [jisoo])
        recording.summary = MeetingSummary(text: "요약", pluginID: nil, pluginName: "p", createdAt: Date(timeIntervalSince1970: 1_700_000_000))
        // Written as that version would have, without the columns added later.
        try db.write { db in
            var values = try recording.databaseDictionary
            for column in ["speakerPersonIDs", "speakerCount", "hasTranscript", "hasSummary", "pauses"] {
                values[column] = nil
            }
            let columns = values.keys.sorted()
            try db.execute(sql: "INSERT INTO recording (\(columns.joined(separator: ", "))) VALUES (\(databaseQuestionMarks(count: columns.count)))",
                           arguments: StatementArguments(columns.map { values[$0] }))
        }
        try AppDatabase.migrator.migrate(db)
        let library = Library(db: db)
        let row = try #require(library.recordings.first)
        #expect(row.hasTranscript && row.hasSummary && row.namedSpeakers == [jisoo] && row.voiceCount == 1)
        let text = try db.read { try String.fetchOne($0, sql: "SELECT text FROM recordingText") }
        #expect(text == "예전 회의 견적서")
    }
}

/// Timing with hundreds of hour-long transcripts, old way and new. Run with TACT_BENCH=1.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["TACT_BENCH"] != nil))
struct LibraryBenchmark {
    @Test func hundredsOfTranscripts() async throws {
        let count = Int(ProcessInfo.processInfo.environment["TACT_BENCH_COUNT"] ?? "") ?? 500
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tact-bench-\(UUID()).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let db = try AppDatabase.open(at: url)
        let words = ["견적서", "일정", "디자인", "개발", "회의", "다음", "주까지", "확인", "부탁", "드릴게요", "그러면", "좋아요"]
        try await db.write { db in
            var generator = SystemRandomNumberGenerator()
            for index in 0..<count {
                var recording = makeRecording(title: "회의 \(index)", startedAt: Date().addingTimeInterval(-Double(index) * 86_400 / 2))
                // About an hour: 900 lines of 10 words, a time for each word.
                var time = 0.0
                let segments = (0..<900).map { _ in
                    let starts = (0..<10).map { _ in time += Double.random(in: 0.1...0.5, using: &generator); return time }
                    let text = (0..<10).map { _ in words[Int.random(in: 0..<words.count, using: &generator)] }.joined(separator: " ")
                    return Segment(start: starts[0], end: time, text: text, speaker: Int.random(in: 0..<5, using: &generator),
                                   track: .mic, quality: 0.8, wordStarts: starts)
                }
                let result = MeetingResult(segments: segments, speakers: (0..<5).map {
                    Speaker(index: $0, personID: UUID(), unknownNumber: nil, embedding: Array(repeating: 0.1, count: 256), talkTime: 60)
                }, modelID: "m", embeddingModelID: "e")
                recording.result = result
                recording.status = .done
                recording.refreshListFields()
                try recording.insert(db)
                try db.execute(sql: "INSERT INTO recordingText (recordingID, text) VALUES (?, ?)",
                               arguments: [recording.id, Recording.searchText(result)])
            }
        }
        let size = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0) / 1_000_000
        let clock = ContinuousClock()

        var all: [Recording] = []
        let before = try clock.measure {
            all = try db.read { try Recording.order(Column("startedAt").desc).fetchAll($0) }
        }
        var library: Library?
        let after = clock.measure { library = Library(db: db) }
        let oldSearch = clock.measure {
            _ = all.filter { $0.result?.segments.contains { $0.text.localizedCaseInsensitiveContains("주까지 확인") } == true }
        }
        let shown = try #require(library)
        var hits = 0
        let newSearch = try await clock.measure {
            hits = try await shown.transcripts(saying: "주까지 확인").count
        }
        var rare = 0
        let rareSearch = try await clock.measure {
            rare = try await shown.transcripts(saying: "없는 말").count
        }
        let open = clock.measure { _ = shown.recording(all[count / 2].id) }
        print("""
        BENCH \(count) transcripts, database \(size) MB
        BENCH launch list  old \(before)  new \(after)
        BENCH search       old \(oldSearch)  new \(newSearch) (\(hits) found)
        BENCH search rare  new \(rareSearch) (\(rare) found)
        BENCH open one     \(open)
        """)
        #expect(shown.recordings.count == count)
    }
}
