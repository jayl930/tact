import Foundation
import GRDB
import Testing
import TactEngineKit
@testable import TactCore

private func line(_ start: Double, _ end: Double, _ text: String, speaker: Int = 0, words: [Double]? = nil) -> Segment {
    Segment(start: start, end: end, text: text, speaker: speaker, track: .mic, wordStarts: words)
}

private func result(_ segments: [Segment]) -> MeetingResult {
    MeetingResult(segments: segments, speakers: [], modelID: "m", embeddingModelID: "e")
}

@Suite struct TranscriptTests {
    /// However long the pause, the same speaker goes on in the same paragraph.
    @Test func mergesLinesUntilTheSpeakerChanges() {
        let segments = [line(0, 2, "one"), line(60, 62, "two"), line(62, 63, " "), line(63, 64, "three", speaker: 1), line(65, 66, "four")]
        let paragraphs = Transcript.paragraphs(result(segments))
        #expect(paragraphs.map(\.lines) == [[0, 1], [3], [4]])
        #expect(paragraphs.map(\.start) == [0, 63, 65])
        #expect(Transcript.text(of: paragraphs[0], in: segments, language: "ko") == "one two")
        #expect(Transcript.text(of: paragraphs[0], in: segments, language: "ja") == "onetwo")
    }

    /// Tact heard one person as two voices; named as the same person, they read as one.
    @Test func mergesVoicesNamedAsTheSamePerson() {
        let jisoo = UUID()
        var split = result([line(0, 1, "one"), line(1, 2, "two", speaker: 1), line(2, 3, "three", speaker: 2)])
        split.speakers = [(0, jisoo), (1, jisoo), (2, nil)].map {
            Speaker(index: $0.0, personID: $0.1, unknownNumber: nil, embedding: [], talkTime: 1)
        }
        #expect(Transcript.paragraphs(split).map(\.lines) == [[0, 1], [2]])
    }

    /// Lines 0 and 1 are one paragraph, 2 has no words, 3 and 4 are a paragraph each.
    @Test func aLineIsFoundInItsParagraph() {
        let segments = [line(0, 2, "one"), line(60, 62, "two"), line(62, 63, " "), line(63, 64, "three", speaker: 1), line(65, 66, "four")]
        let paragraphs = Transcript.paragraphs(result(segments))
        #expect(Transcript.paragraph(of: 0, in: paragraphs) == 0)
        #expect(Transcript.paragraph(of: 1, in: paragraphs) == 0)
        #expect(Transcript.paragraph(of: 3, in: paragraphs) == 1)
        #expect(Transcript.paragraph(of: 4, in: paragraphs) == 2)
        // A line without words is in no paragraph, and neither is one the transcript doesn't have.
        #expect(Transcript.paragraph(of: 2, in: paragraphs) == nil)
        #expect(Transcript.paragraph(of: 5, in: paragraphs) == nil)
        #expect(Transcript.paragraph(of: -1, in: paragraphs) == nil)
        #expect(Transcript.paragraph(of: 0, in: []) == nil)
    }

    @Test func aLineIsFoundAmongManyParagraphs() {
        let segments = (0..<900).map { line(Double($0), Double($0) + 1, "word", speaker: ($0 / 3) % 2) }
        let paragraphs = Transcript.paragraphs(result(segments))
        #expect(paragraphs.count == 300)
        for index in stride(from: 0, to: 900, by: 7) {
            #expect(Transcript.paragraph(of: index, in: paragraphs) == index / 3)
        }
    }

    /// By how much of the paragraph's text is before the line: 10, 20 and 10 letters.
    @Test func aLineStartsAsFarIntoItsParagraphAsTheTextBeforeIt() {
        let segments = [line(0, 1, "aaaaaaaaaa"), line(1, 2, "bbbbbbbbbbbbbbbbbbbb"), line(2, 3, "cccccccccc")]
        let paragraph = Transcript.paragraphs(result(segments))[0]
        #expect(Transcript.share(before: 0, in: paragraph, of: segments) == 0)
        #expect(Transcript.share(before: 1, in: paragraph, of: segments) == 0.25)
        #expect(Transcript.share(before: 2, in: paragraph, of: segments) == 0.75)
        // Past its last line, all of it.
        #expect(Transcript.share(before: 3, in: paragraph, of: segments) == 1)
    }

    /// The line without words in the middle is not the paragraph's, so its text counts for nothing.
    @Test func aLineWithoutWordsIsNoPartOfTheTextBeforeALine() {
        let segments = [line(0, 1, "aaaaaaaaaa"), line(1, 2, " "), line(2, 3, "bbbbbbbbbb")]
        let paragraph = Transcript.paragraphs(result(segments))[0]
        #expect(paragraph.lines == [0, 2])
        #expect(Transcript.share(before: 2, in: paragraph, of: segments) == 0.5)
    }

    @Test func wordTimesFallBackToAnEstimate() {
        #expect(Transcript.words(of: line(0, 4, "ab cd", words: [0, 3]), language: "en").map(\.start) == [0, 3])
        // Two times for three words: the text was changed since.
        #expect(Transcript.words(of: line(0, 6, "ab cd ef", words: [0, 3]), language: "en").map(\.start) == [0, 2, 4])
        #expect(Transcript.words(of: line(0, 2, "今日"), language: "ja").map(\.text) == ["今", "日"])
    }

    @Test func findsTheLineBeingSaid() {
        let segments = [line(1, 2, "a"), line(5, 6, "b")]
        #expect(Transcript.line(at: 0.5, in: segments) == nil)
        #expect(Transcript.line(at: 4, in: segments) == 0)
        #expect(Transcript.line(at: 5, in: segments) == 1)
    }

    /// Lines 1 and 2 start at the same moment, each on their own track.
    @Test func aLineIsCountedAmongThoseThatStartWithIt() {
        let segments = [line(0, 2, "one"), line(3, 5, "two"), line(3, 4, "three", speaker: 1), line(6, 7, "four")]
        #expect(segments.indices.map { Transcript.nth(of: $0, in: segments) } == [0, 0, 1, 0])
        // A line the transcript doesn't have.
        #expect(Transcript.nth(of: -1, in: segments) == 0)
        #expect(Transcript.nth(of: 4, in: segments) == 0)
        #expect(Transcript.nth(of: 0, in: []) == 0)
    }

    @Test func aLineIsFoundAgainAtItsOwnNumber() {
        let segments = [line(0, 2, "one"), line(60, 62, "two"), line(60, 61, "three", speaker: 1), line(63, 64, "four")]
        for index in segments.indices {
            #expect(Transcript.line(index, of: segments, in: segments) == index)
        }
    }

    /// The correction leaves the second line without words, which takes it out: the third is now the second.
    @Test func aLineIsFoundAgainAfterACorrectionTookOneOut() {
        let before = result([line(0, 2, "one"), line(60, 62, "two"), line(63, 64, "three", speaker: 1)])
        let after = Transcript.edit(before, lines: [0, 1], text: "one", language: "en").segments
        #expect(after.count == 2)
        #expect(after.map(\.text) == ["one", "three"])
        #expect(Transcript.line(2, of: before.segments, in: after) == 1)
    }

    /// The correction takes out the first line, and the two that start together are now 1 and 2. The old
    /// number of the first of them is now the other's.
    @Test func linesThatStartTogetherAreEachFoundAgainAfterACorrectionBeforeThem() {
        let before = result([line(0, 2, "one"), line(3, 4, "two"), line(5, 7, "three", speaker: 1), line(5, 6, "four", speaker: 2)])
        let after = Transcript.edit(before, lines: [0, 1], text: "two", language: "en").segments
        #expect(after.map(\.text) == ["two", "three", "four"])
        #expect(Transcript.line(1, of: before.segments, in: after) == 0)
        #expect(Transcript.line(2, of: before.segments, in: after) == 1)
        #expect(Transcript.line(3, of: before.segments, in: after) == 2)
    }

    /// The first of the two that start together is taken out: both numbers lead to the one that is left.
    @Test func ofLinesThatStartTogetherTheOneLeftIsFoundWhenTheFirstIsTakenOut() {
        let before = result([line(0, 2, "one"), line(5, 7, "two"), line(5, 6, "three", speaker: 1)])
        let after = Transcript.edit(before, lines: [0, 1], text: "one", language: "en").segments
        #expect(after.map(\.text) == ["one", "three"])
        #expect(Transcript.line(1, of: before.segments, in: after) == 1)
        #expect(Transcript.line(2, of: before.segments, in: after) == 1)
    }

    @Test func ofLinesThatStartTogetherTheOneLeftIsFoundWhenTheSecondIsTakenOut() {
        let before = result([line(5, 6, "one", speaker: 1), line(5, 7, "two"), line(8, 9, "three")])
        let after = Transcript.edit(before, lines: [1, 2], text: "three", language: "en").segments
        #expect(after.map(\.text) == ["one", "three"])
        #expect(Transcript.line(0, of: before.segments, in: after) == 0)
        #expect(Transcript.line(1, of: before.segments, in: after) == 0)
        #expect(Transcript.line(2, of: before.segments, in: after) == 1)
    }

    /// The correction takes out the line that the second speaker's paragraph began with. It leads to the
    /// line that paragraph starts with now, not to the one in the paragraph above.
    @Test func aParagraphsFirstLineTakenOutLeadsToTheLineItStartsWithNow() {
        let before = result([line(0, 2, "one"), line(3, 4, "two", speaker: 1), line(5, 6, "three", speaker: 1), line(7, 8, "four")])
        let after = Transcript.edit(before, lines: [1, 2], text: "three", language: "en")
        #expect(after.segments.map(\.text) == ["one", "three", "four"])
        #expect(Transcript.paragraphs(after).map(\.lines) == [[0], [1], [2]])
        #expect(Transcript.line(1, of: before.segments, in: after.segments) == 1)
        #expect(Transcript.line(2, of: before.segments, in: after.segments) == 1)
        #expect(Transcript.line(3, of: before.segments, in: after.segments) == 2)
    }

    @Test func aLineTheTranscriptDidNotHaveIsNotFound() {
        let segments = [line(1, 2, "a"), line(5, 6, "b")]
        #expect(Transcript.line(-1, of: segments, in: segments) == nil)
        #expect(Transcript.line(2, of: segments, in: segments) == nil)
        #expect(Transcript.line(0, of: [], in: segments) == nil)
    }

    /// Two people start at the same moment, each on their own track.
    @Test func ofLinesThatStartTogetherTheOneInThatPlaceIsFound() {
        let segments = [line(0, 2, "one"), line(3, 5, "two"), line(3, 4, "three", speaker: 1), line(6, 7, "four")]
        #expect(Transcript.line(startingAt: 3, nth: 0, in: segments) == 1)
        #expect(Transcript.line(startingAt: 3, nth: 1, in: segments) == 2)
        // With fewer than that, the last of them, and never one before the first.
        #expect(Transcript.line(startingAt: 3, nth: 2, in: segments) == 2)
        #expect(Transcript.line(startingAt: 3, nth: -1, in: segments) == 1)
    }

    /// Taken out by a correction, or transcribed again so that the lines start elsewhere: the next is taken.
    @Test func whenNoLineStartsThenTheNextOneIsFound() {
        let segments = [line(1, 2, "a"), line(5, 6, "b")]
        #expect(Transcript.line(startingAt: 4, nth: 1, in: segments) == 1)
        #expect(Transcript.line(startingAt: 0.5, nth: 0, in: segments) == 0)
        // Nothing starts after that, so the one being said then. A transcript without lines has none.
        #expect(Transcript.line(startingAt: 5.5, nth: 0, in: segments) == 1)
        #expect(Transcript.line(startingAt: 5, nth: 1, in: []) == nil)
        // A line without words is passed over.
        let withSilence = [line(1, 2, "a"), line(3, 4, " "), line(5, 6, "b")]
        #expect(Transcript.line(startingAt: 2.5, nth: 0, in: withSilence) == 2)
    }

    @Test func aLinkLeadsBackToItsLine() throws {
        let segments = [line(0, 1, "a"), line(1.5, 2, "b"), line(2.25, 3, "c")]
        for index in segments.indices {
            let link = try #require(Transcript.link(to: index, in: segments))
            #expect(Transcript.line(of: link, in: segments) == index)
        }
        // A line the transcript doesn't have.
        #expect(Transcript.link(to: 3, in: segments) == nil)
        #expect(Transcript.link(to: -1, in: segments) == nil)
    }

    /// The links were drawn before a correction took out the second line, and are clicked after it.
    @Test func aLinkStillLeadsToItsSentenceWhenALineBeforeItIsTakenOut() throws {
        let before = [line(0, 1, "a"), line(1, 2, "b"), line(2, 3, "c"), line(3, 4, "d")]
        let after = [line(0, 1, "a"), line(2, 3, "c"), line(3, 4, "d")]
        let second = try #require(Transcript.link(to: 1, in: before))
        let third = try #require(Transcript.link(to: 2, in: before))
        let fourth = try #require(Transcript.link(to: 3, in: before))
        #expect(Transcript.line(of: third, in: after) == 1)
        #expect(Transcript.line(of: fourth, in: after) == 2)
        // The one that was taken out leads to the next one that is left.
        #expect(Transcript.line(of: second, in: after) == 1)
    }

    /// Lines 1 and 2 start at the same moment, each on their own track.
    @Test func linksToLinesThatStartTogetherAreToldApart() throws {
        let before = [line(0, 1, "a"), line(5, 6, "b"), line(5, 6, "c", speaker: 1), line(6, 7, "d")]
        let first = try #require(Transcript.link(to: 1, in: before))
        let second = try #require(Transcript.link(to: 2, in: before))
        #expect(first != second)
        #expect(Transcript.line(of: first, in: before) == 1)
        #expect(Transcript.line(of: second, in: before) == 2)
        // The line before them is taken out.
        let after = [line(5, 6, "b"), line(5, 6, "c", speaker: 1), line(6, 7, "d")]
        #expect(Transcript.line(of: first, in: after) == 0)
        #expect(Transcript.line(of: second, in: after) == 1)
    }

    /// Among them a link with only the line's number, as they were before.
    @Test func anotherLinkLeadsNowhere() throws {
        let segments = [line(0, 1, "a"), line(1, 2, "b")]
        let others = ["https://example.com/0/0", "tact://line/5", "tact://line/x/0", "tact://line/0/0/0", "tact://line/0/"]
        for other in others {
            let link = try #require(URL(string: other))
            #expect(Transcript.line(of: link, in: segments) == nil)
        }
        // The bit pattern of 0 is 0, so this is the first line's.
        let link = try #require(URL(string: "tact://line/0/0"))
        #expect(Transcript.line(of: link, in: segments) == 0)
    }

    @Test func editKeepsTheTimesOfUntouchedWords() {
        let before = result([line(0, 3, "배포 이슈 볼게요.", words: [0, 1, 2]), line(4, 6, "엘엘엠 모델 좋아요.", words: [4, 5, 5.5])])
        let after = Transcript.edit(before, lines: [0, 1], text: "배포 이슈 먼저 볼게요. LLM\n모델 좋아요.", language: "ko")
        #expect(after.segments.map(\.text) == ["배포 이슈 먼저 볼게요.", "LLM 모델 좋아요."])
        #expect(after.segments.map(\.wordStarts) == [[0, 1, 1, 2], [4, 5, 5.5]])
        #expect(after.edited == true)
    }

    @Test func editDropsLinesLeftWithoutWordsButNeverAll() {
        let before = result([line(0, 1, "one."), line(1, 2, "two."), line(2, 3, "other", speaker: 1)])
        #expect(Transcript.edit(before, lines: [0, 1], text: "two.", language: "en").segments.map(\.text) == ["two.", "other"])
        #expect(Transcript.edit(before, lines: [0, 1], text: "  ", language: "en") == before)
        #expect(Transcript.edit(before, lines: [0, 1], text: "one. two.", language: "en") == before)
        let rewritten = Transcript.edit(before, lines: [0, 1], text: "something else entirely here", language: "en")
        #expect(rewritten.segments.map(\.text) == ["something else", "entirely here", "other"])
    }
}

@Suite struct AppLanguageTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    @Test func untitledMeetingsAreNamedByDayAndPartOfDay() throws {
        let calendar = self.calendar
        func at(_ hour: Int) throws -> Date {
            try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: hour, minute: 5)))
        }
        #expect(AppLanguage.korean.untitledMeeting(try at(9), calendar: calendar) == "12월 11일 오전 회의")
        #expect(AppLanguage.korean.untitledMeeting(try at(12), calendar: calendar) == "12월 11일 오후 회의")
        #expect(AppLanguage.korean.untitledMeeting(try at(18), calendar: calendar) == "12월 11일 저녁 회의")
        #expect(AppLanguage.english.untitledMeeting(try at(9), calendar: calendar) == "11 Dec morning meeting")
        #expect(AppLanguage.korean.timeRange(try at(11), try at(12).addingTimeInterval(35 * 60), calendar: calendar) == "11:05~12:40")
        #expect(AppLanguage.korean.timeRange(try at(9), nil, calendar: calendar) == "09:05~")
    }

    @Test func aRecordingEndsWhenStopWasPressed() {
        var recording = Recording(title: "t", meetingID: nil, startedAt: Date(), mode: .inPerson, language: "ko",
                                  folderID: nil, attendeeIDs: [], audioDirectory: "/tmp", hasSystemTrack: false)
        #expect(recording.end == nil)
        recording.status = .done
        recording.duration = 600
        #expect(recording.end == recording.startedAt.addingTimeInterval(600))
        let stop = recording.startedAt.addingTimeInterval(900)
        recording.endedAt = stop
        #expect(recording.end == stop)
    }

    @Test func firstLaunchFollowsTheMac() {
        #expect(AppLanguage.initial(preferredLanguages: ["ko-KR", "en-US"]) == .korean)
        #expect(AppLanguage.initial(preferredLanguages: ["en-US", "ko-KR"]) == .english)
        #expect(AppLanguage.initial(preferredLanguages: ["ja-JP"]) == .english)
        #expect(AppLanguage.initial(preferredLanguages: []) == .english)
    }

    @MainActor
    @Test func theSeededPersonFollowsTheLanguageUntilRenamed() throws {
        let library = try Library(db: AppDatabase.inMemory())
        try library.seedIfEmpty(language: .english)
        try library.nameMe(.korean)
        #expect(library.people.map(\.name) == ["나"])
        var me = try #require(library.people.first)
        me.name = "Alex"
        try library.save(me)
        try library.nameMe(.english)
        #expect(library.people.map(\.name) == ["Alex"])
    }

    @Test func lengths() {
        let seconds: [Double] = [12, 18 * 60, 62 * 60, 7200]
        #expect(seconds.map(AppLanguage.english.length) == ["12 s", "18 min", "1 h 2 min", "2 h"])
        #expect(seconds.map(AppLanguage.korean.length) == ["12초", "18분", "1시간 2분", "2시간"])
        #expect(AppLanguage.english.length(59.7) == "1 min")
        #expect(AppLanguage.korean.secondsLength(100) == "1분 40초")
    }

    @Test func days() {
        let now = Date(timeIntervalSince1970: 1_765_533_600) // 2025-12-12 10:00 UTC
        let monday = now.addingTimeInterval(-4 * 86_400)
        #expect(AppLanguage.english.dayAndTime(now, now: now, calendar: calendar) == "Today 10:00")
        #expect(AppLanguage.korean.day(now.addingTimeInterval(-86_400), now: now, calendar: calendar) == "어제")
        #expect(AppLanguage.english.day(monday, now: now, calendar: calendar) == "Mon, 8 Dec")
        #expect(AppLanguage.korean.day(monday, now: now, calendar: calendar) == "12월 8일 (월)")
        #expect(AppLanguage.english.day(now.addingTimeInterval(-365 * 86_400), now: now, calendar: calendar) == "Thu, 12 Dec 2024")
        #expect(AppLanguage.english.date(monday, now: now, calendar: calendar) == "8 Dec")
        #expect(AppLanguage.korean.date(monday, now: now, calendar: calendar) == "12월 8일")
        #expect(AppLanguage.korean.date(now.addingTimeInterval(-365 * 86_400), now: now, calendar: calendar) == "2024년 12월 12일")
    }
}

@MainActor
@Suite struct FavoriteTests {
    private func makeRecording(folder: UUID? = nil, meeting: UUID? = nil, people: [UUID] = []) -> Recording {
        Recording(title: "t", meetingID: meeting, startedAt: Date(), mode: .inPerson, language: "ko",
                  folderID: folder, attendeeIDs: people, audioDirectory: "/tmp", hasSystemTrack: false)
    }

    @Test func everythingPickedHasToMatch() {
        let (ana, ben, design) = (UUID(), UUID(), UUID())
        var recording = makeRecording(folder: design, people: [ana])
        #expect(TranscriptFilter().matches(recording))
        #expect(TranscriptFilter(personIDs: [ana], folderID: design).matches(recording))
        #expect(!TranscriptFilter(personIDs: [ana], folderID: UUID()).matches(recording))
        #expect(!TranscriptFilter(personIDs: [ana, ben]).matches(recording))
        recording.result = MeetingResult(
            segments: [],
            speakers: [Speaker(index: 0, personID: ben, unknownNumber: nil, embedding: [], talkTime: 1)],
            modelID: "m",
            embeddingModelID: "e"
        )
        #expect(TranscriptFilter(personIDs: [ana, ben]).matches(recording))
    }

    /// Added from the sidebar: named as typed, or after its first pick alone, and never the same one twice.
    @Test func addingAFavoriteNamesIt() throws {
        let library = try Library(db: AppDatabase.inMemory())
        let person = Person(name: "지수", colorIndex: 0)
        let meeting = Meeting(name: "Daily", colorIndex: 0, mode: .online, language: "ko", folderID: nil, position: 0)
        try library.save(person)
        try library.save(meeting)
        let both = TranscriptFilter(personIDs: [person.id], meetingID: meeting.id)
        #expect(library.suggestedName(for: both) == "Daily")
        #expect(library.suggestedName(for: TranscriptFilter()) == nil)
        try library.addFavorite(named: " ", filter: both, colors: 6)
        try library.addFavorite(named: "again", filter: both, colors: 6)
        try library.addFavorite(named: "", filter: TranscriptFilter(), colors: 6)
        try library.addFavorite(named: " 보고 ", filter: TranscriptFilter(personIDs: [person.id]), colors: 6)
        #expect(library.favorites.map(\.name) == ["Daily", "보고"])
        #expect(library.favorites.map(\.colorIndex) == [0, 1])
        #expect(library.favorites.first?.filter == both)
    }

    /// Deleting something a favorite filters by drops that part, then the favorite once nothing is left.
    @Test func deletingCleansUpFavorites() throws {
        let library = try Library(db: AppDatabase.inMemory())
        let person = Person(name: "지수", colorIndex: 0)
        let folder = Folder(name: "Design", path: "/d", position: 0)
        try library.save(person)
        try library.save(folder)
        try library.save(Favorite(name: "both", colorIndex: 0, filter: .init(personIDs: [person.id], folderID: folder.id), position: 0))
        try library.save(Favorite(name: "folder", colorIndex: 1, filter: .init(folderID: folder.id), position: 1))
        try library.delete(folder)
        #expect(library.favorites.map(\.name) == ["both"])
        #expect(library.favorites.first?.filter == TranscriptFilter(personIDs: [person.id]))
        try library.delete(person)
        #expect(library.favorites.isEmpty)
    }

    /// A removed folder only leaves the list: its meetings and transcripts stay, without a folder.
    @Test func deletingAFolderKeepsItsMeetingsAndTranscripts() throws {
        let library = try Library(db: AppDatabase.inMemory())
        let folder = Folder(name: "Design", path: "/d", position: 0)
        try library.save(folder)
        try library.save(Meeting(name: "Daily", colorIndex: 0, mode: .online, language: "ko", folderID: folder.id, position: 0))
        try library.save(makeRecording(folder: folder.id, people: []))
        try library.delete(folder)
        #expect(library.meetings.map(\.folderID) == [nil])
        #expect(library.recordings.map(\.folderID) == [nil])
    }

    /// Meetings sat in the sidebar before favorites; updating keeps them there.
    @Test func meetingsBecomeFavoritesOnUpdate() throws {
        let db = try DatabaseQueue()
        try AppDatabase.migrator.migrate(db, upTo: "v2-voice-parts")
        let meeting = Meeting(name: "Daily", colorIndex: 2, mode: .online, language: "ko", folderID: nil, position: 0)
        // Written as that version would have, without the columns added later.
        try db.write { db in
            var values = try meeting.databaseDictionary
            values["fileName"] = nil
            values["summaryRule"] = nil
            let columns = values.keys.sorted()
            try db.execute(sql: "INSERT INTO meeting (\(columns.joined(separator: ", "))) VALUES (\(databaseQuestionMarks(count: columns.count)))",
                           arguments: StatementArguments(columns.map { values[$0] }))
        }
        try AppDatabase.migrator.migrate(db)
        let library = Library(db: db)
        #expect(library.favorites.map(\.name) == ["Daily"])
        #expect(library.favorites.first?.filter == TranscriptFilter(meetingID: meeting.id))
    }
}
