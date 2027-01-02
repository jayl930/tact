import Foundation
import GRDB
import Testing
import TactEngineKit
@testable import TactCore

private func makeRecording(title: String = "t", startedAt: Date = Date()) -> Recording {
    Recording(title: title, meetingID: nil, startedAt: startedAt, mode: .inPerson, language: "ko",
              folderID: nil, attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: false)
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
        #expect(row.namedSpeakers == [jisoo] && row.speakerCount == 2)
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
        let stored = try #require(try db.read { try Recording.whole(recording.id, in: $0) })
        #expect(stored.title == "새 제목" && stored.result == recording.result && stored.summary == recording.summary)
        #expect(library.recording(recording.id)?.result == recording.result)
        #expect(library.recordings.first?.result == nil)
    }

    /// A view asks for a row while it draws, so that reads nothing: here there is nothing left to read from.
    @Test func aRowIsFoundWithoutReading() throws {
        let db = try AppDatabase.inMemory()
        var recording = makeRecording(title: "주간 회의")
        recording.result = transcript(["하나"])
        try Library(db: db).save(recording)

        let library = Library(db: db)
        try db.close()
        #expect(library.row(recording.id)?.title == "주간 회의")
        #expect(library.row(recording.id) == library.recordings.first)
        #expect(library.row(UUID()) == nil)
    }

    /// Whatever moves the rows, each is found as it is now.
    @Test func everyRowIsFoundAfterEveryChange() throws {
        let library = try Library(db: AppDatabase.inMemory())
        let all = [30.0, 10, 40, 20].map { makeRecording(title: "\($0)", startedAt: Date(timeIntervalSince1970: $0)) }
        func follows(_ seconds: [Double]) -> Bool {
            library.recordings.map(\.startedAt.timeIntervalSince1970) == seconds
                && library.recordings.allSatisfy { library.row($0.id) == $0 }
        }
        for recording in all {
            try library.save(recording)
        }
        #expect(follows([40, 30, 20, 10]))
        try library.update(all[3].id) { $0.title = "새 제목" }
        #expect(follows([40, 30, 20, 10]) && library.row(all[3].id)?.title == "새 제목")
        let deleted = try library.delete(all[0])
        #expect(follows([40, 20, 10]) && library.row(all[0].id) == nil)
        try library.restore(deleted)
        #expect(follows([40, 30, 20, 10]))
        try library.delete(all[1])
        #expect(follows([40, 30, 20]) && library.row(all[1].id) == nil)
    }

    /// The numbers beside favorites and folders follow each change, and are what counting them anew gives.
    @Test func countsFollowEveryChange() throws {
        let db = try AppDatabase.inMemory()
        let library = Library(db: db)
        let jisoo = Person(name: "지수", colorIndex: 0), folder = Folder(name: "회의록", path: "/tmp/notes", position: 0)
        let favorite = Favorite(name: "지수", colorIndex: 0, filter: TranscriptFilter(personIDs: [jisoo.id]), position: 0)
        try library.save(jisoo)
        try library.save(folder)
        try library.save(favorite)
        func counts(_ shown: Int?, _ files: Int) -> Bool {
            let anew = Library(db: db)
            return library.favoriteCounts[favorite.id] == shown && library.fileCounts[folder.id] == files
                && anew.favoriteCounts == library.favoriteCounts && anew.fileCounts == library.fileCounts
        }
        let first = makeRecording(), second = makeRecording()
        try library.save(first)
        #expect(counts(0, 0))
        try library.update(first.id) {
            $0.attendeeIDs = [jisoo.id]
            $0.exportPath = "/tmp/notes/a.md"
            $0.summaryPath = "/tmp/notes/a summary.md"
        }
        #expect(counts(1, 2))
        try library.save(second)
        try library.update(second.id) { $0.result = transcript(["네"], people: [jisoo.id]) }
        #expect(counts(2, 2))
        try library.update(first.id) { $0.exportPath = "/tmp/elsewhere/a.md" }
        #expect(counts(2, 1))
        let deleted = try library.delete(first)
        #expect(counts(1, 0))
        try library.restore(deleted)
        #expect(counts(2, 1))
        var moved = folder
        moved.path = "/tmp/elsewhere"
        try library.update(moved)
        try library.update(second.id) { $0.exportPath = "/tmp/elsewhere/b.md" }
        #expect(counts(2, 2))
        // A favorite that filters by nobody any more goes, with its number.
        try library.delete(jisoo)
        #expect(counts(nil, 2))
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

    /// A first transcript and an edited one are counted; what leaves the text alone isn't.
    @Test func changedTextIsCounted() throws {
        let library = try Library(db: AppDatabase.inMemory())
        var recording = makeRecording()
        try library.save(recording)
        #expect(library.textChanges == 0)
        try library.update(recording.id) { $0.result = transcript(["견적서"]) }
        #expect(library.textChanges == 1)
        recording.result = transcript(["예산"])
        try library.save(recording)
        #expect(library.textChanges == 2)
        try library.update(recording.id) { $0.title = "새 제목" }
        try library.save(try #require(library.recordings.first))
        #expect(library.textChanges == 2)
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

    /// The bytes are compared for most searches and String looks for the rest: both count and cut the same.
    @Test func everyPlaceIsCounted() throws {
        let body = "Ábc 가나가\nABC 가가가 abc\r\n각 🎉"
        #expect(TextMatch(finding: "가", in: body)?.count == 5)
        #expect(TextMatch(finding: "가가", in: body)?.count == 1)
        #expect(TextMatch(finding: "Abc", in: body)?.count == 2)
        #expect(TextMatch(finding: "ábc", in: body)?.found == "Ábc")
        let last = try #require(TextMatch(finding: "각", in: body))
        #expect(last.before.isEmpty && last.found == "각" && last.after == " 🎉")
        let middle = try #require(TextMatch(finding: "ABC", in: body))
        #expect(middle.before.isEmpty && middle.found == "ABC" && middle.after == " 가가가 abc")
        #expect(TextMatch(finding: "", in: body) == nil)
        #expect(TextMatch(finding: "가", in: "") == nil)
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
            try recording.insert(db, without: ["speakerPersonIDs", "speakerCount", "hasTranscript", "hasSummary", "pauses", "summaryFolderID",
                                               "detectsLanguage", "modePicked", "others"])
            try db.execute(sql: "UPDATE recording SET result = ?, summary = ?",
                           arguments: [try stored(recording.result, as: "result"), try stored(recording.summary, as: "summary")])
        }
        try AppDatabase.migrator.migrate(db)
        let library = Library(db: db)
        let row = try #require(library.recordings.first)
        #expect(row.hasTranscript && row.hasSummary && row.namedSpeakers == [jisoo] && row.speakerCount == 1)
        let text = try db.read { try String.fetchOne($0, sql: "SELECT text FROM recordingText") }
        #expect(text == "예전 회의 견적서")
        // The transcript and summary came along whole, and the text can be searched.
        let whole = try #require(library.recording(recording.id))
        #expect(whole.result == recording.result && whole.summary == recording.summary)
        #expect(try db.read { try SearchIndex.candidates(for: "견적", in: $0).count } == 1)
        #expect(try db.read { try $0.columns(in: "recording").map(\.name) }.contains("result") == false)
        #expect(try db.read { try $0.tableExists("oldRecordingText") } == false)
        // Found before it is indexed, and after.
        #expect(try db.read { try SearchIndex.candidates(for: "없는 말", in: $0).count } == 1)
        #expect(try db.write { try SearchIndex.indexNext(in: $0) })
        #expect(try db.write { try SearchIndex.indexNext(in: $0) } == false)
        #expect(try db.read { try SearchIndex.candidates(for: "없는 말", in: $0).count } == 0)
        #expect(try db.read { try SearchIndex.candidates(for: "견적", in: $0).count } == 1)
    }

    private func stored(_ value: (some Encodable)?, as column: String) throws -> DatabaseValue {
        String(bytes: try Recording.databaseJSONEncoder(for: column).encode(value), encoding: .utf8)?.databaseValue ?? .null
    }

    /// `Recording` writes its columns by hand: one left out would never be saved.
    @Test func everyColumnIsSaved() throws {
        let db = try AppDatabase.inMemory()
        let columns = try db.read { try $0.columns(in: Recording.databaseTableName).map(\.name) }
        #expect(Set(try makeRecording().databaseDictionary.keys) == Set(columns))
    }

    /// Two syllables, one, a phrase with a space, signs and an emoji: found by the index as by reading it all.
    @Test func theIndexFindsWhatTheTextSays() async throws {
        let library = try Library(db: AppDatabase.inMemory())
        let lines = ["다음 분기 견적서를 보낼게요", "견적은 적서라고 안 해요", "Budget은 50% 줄이고 🎉 끝", "회", "e\u{301}clair"]
        var recordings: [Recording] = []
        for line in lines {
            var recording = makeRecording(title: line)
            recording.result = transcript([line, "네"])
            try library.save(recording)
            recordings.append(recording)
        }
        for text in ["견적", "견적서", "견", "회", "분기 견적", "budget", "50%", "% 줄", "🎉", "끝", "É", "네", "없는 말", "서를 보", " "] {
            let expected = Set(recordings.filter { TextMatch(finding: text, in: Recording.searchText($0.result ?? transcript([]))) != nil }.map(\.id))
            #expect(Set(try await library.transcripts(saying: text).keys) == expected, "\(text)")
        }
        #expect(try await library.transcripts(saying: "").isEmpty)
    }

    /// A word that is in every text, and a query longer than the pairs asked for.
    @Test func findsManyAndLongTexts() async throws {
        let library = try Library(db: AppDatabase.inMemory())
        let long = (0..<200).map { "문장 \($0)번은 서로 달라요" }.joined(separator: " ")
        for index in 0..<120 {
            var recording = makeRecording(title: "\(index)")
            recording.result = transcript(["견적서 \(index)", index == 7 ? long : "네"])
            try library.save(recording)
        }
        #expect(try await library.transcripts(saying: "견적").count == 120)
        #expect(try await library.transcripts(saying: long).count == 1)
    }

    /// Letters whose composed form exists only in lower case are kept apart, as the text has them.
    @Test func marksOnCapitalsAreFound() async throws {
        let library = try Library(db: AppDatabase.inMemory())
        var recording = makeRecording()
        recording.result = transcript(["H\u{331}amza"])
        try library.save(recording)
        #expect(try await library.transcripts(saying: "H").count == 1)
    }

    /// A summary leaves the text and its number alone; new text keeps the number a running search holds.
    @Test func theTextKeepsItsNumber() throws {
        let db = try AppDatabase.inMemory()
        let library = Library(db: db)
        for text in ["하나", "둘"] {
            var recording = makeRecording(title: text)
            recording.result = transcript([text])
            try library.save(recording)
        }
        let numbers = { try db.read { try Int64.fetchAll($0, sql: "SELECT id FROM recordingText ORDER BY id") } }
        let id = try #require(library.recordings.first { $0.title == "하나" }?.id)
        let summary = MeetingSummary(text: "요약", pluginID: nil, pluginName: "p", createdAt: Date(timeIntervalSince1970: 0))
        try library.update(id) { $0.summary = summary }
        try library.update(id) { $0.result = transcript(["셋"]) }
        #expect(try numbers() == [1, 2])
        let whole = try #require(library.recording(id))
        #expect(whole.summary == summary && whole.result == transcript(["셋"]))
        #expect(Library(db: db).recording(id) == whole)
    }

    /// The index lets go of old text: after a change, and after a delete.
    @Test func theIndexFollowsChangesAndDeletes() throws {
        let db = try AppDatabase.inMemory()
        let library = Library(db: db)
        var recording = makeRecording()
        recording.result = transcript(["견적서"])
        try library.save(recording)
        let candidates = { (text: String) in try db.read { try SearchIndex.candidates(for: text, in: $0).count } }
        #expect(try candidates("견적") == 1)
        try library.update(recording.id) { $0.result = transcript(["예산"]) }
        #expect(try candidates("견적") == 0 && candidates("예산") == 1)
        try library.update(recording.id) { $0.title = "새 제목" }
        #expect(try candidates("예산") == 1)
        try library.delete(try #require(library.recording(recording.id)))
        #expect(try candidates("예산") == 0)
        #expect(try db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM recordingBody") } == 0)
    }
}

/// Timing with hundreds of hour-long transcripts, old way and new. Run with TACT_BENCH=1.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["TACT_BENCH"] != nil))
struct LibraryBenchmark {
    @Test func hundredsOfTranscripts() async throws {
        let count = Int(ProcessInfo.processInfo.environment["TACT_BENCH_COUNT"] ?? "") ?? 500
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tact-bench-\(UUID())")
        let url = folder.appendingPathComponent("Library.sqlite")
        defer { try? FileManager.default.removeItem(at: folder) }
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
                try recording.saveBody(in: db)
            }
        }
        // The newest changes are in a file beside it until then.
        _ = try await db.writeWithoutTransaction { try $0.checkpoint(.truncate) }
        let size = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0) / 1_000_000
        let clock = ContinuousClock()

        var all: [Recording] = []
        let before = try clock.measure {
            all = try db.read { db in try Recording.fetchAll(db).compactMap { try Recording.whole($0.id, in: db) } }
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
