import Foundation
import GRDB
import Testing
import TactEngineKit
@testable import TactCore

private func automatic(hasSystemTrack: Bool = true) -> Recording {
    Recording(title: "T", meetingID: nil, startedAt: Date(timeIntervalSince1970: 0), mode: .auto, language: SpokenLanguage.auto,
              folderID: nil, attendeeIDs: [], audioDirectory: "/tmp/x", hasSystemTrack: hasSystemTrack)
}

@Suite struct AutomaticModeTests {
    @Test func theMacsSoundTellsTheMode() {
        #expect(MeetingMode.auto.settled(systemSeconds: 0) == .inPerson)
        #expect(MeetingMode.auto.settled(systemSeconds: 2.9) == .inPerson)
        #expect(MeetingMode.auto.settled(systemSeconds: 3) == .online)
        #expect(MeetingMode.auto.settled(systemSeconds: 1_800) == .online)
        // System audio wasn't allowed, or it is an uploaded file.
        #expect(MeetingMode.auto.settled(systemSeconds: nil) == .inPerson)
    }

    @Test(arguments: [MeetingMode.inPerson, .online, .hybrid])
    func aPickedModeStays(_ mode: MeetingMode) {
        for seconds in [nil, 0, 100] as [Double?] {
            #expect(mode.settled(systemSeconds: seconds) == mode)
        }
    }

    @Test func automaticRecordsBothButNeedsOnlyTheMicrophone() {
        #expect(MeetingMode.allCases == [.auto, .inPerson, .online, .hybrid])
        #expect(MeetingMode.allCases.filter(\.capturesSystemAudio) == [.auto, .online, .hybrid])
        #expect(MeetingMode.allCases.filter(\.needsSystemAudio) == [.online, .hybrid])
    }

    @Test func aSilentSystemTrackIsLeftOut() {
        var inPerson = automatic()
        inPerson.settleMode(long: 0, all: 1)
        #expect(inPerson.mode == .inPerson)
        #expect(inPerson.tracks.map(\.kind) == [.mic])
        var online = automatic()
        online.settleMode(long: 60, all: 50)
        #expect(online.mode == .online)
        #expect(online.tracks.map(\.kind) == [.mic, .system])
        // Someone picked Online and nobody spoke there: both tracks stay, as before.
        var picked = automatic()
        picked.mode = .online
        picked.settleMode(long: 0, all: 0)
        #expect(picked.mode == .online)
        #expect(picked.hasSystemTrack)
    }

    /// Someone on the other side who only gives short answers: nothing of theirs may be lost.
    @Test func shortAnswersKeepTheSystemTrack() {
        var answers = automatic()
        answers.settleMode(long: 0, all: 108)
        #expect(answers.mode == .inPerson)
        #expect(answers.tracks.map(\.kind) == [.mic, .system])
        // The gaps between words are part of long sound, not of all that is loud.
        var gaps = automatic()
        gaps.settleMode(long: 3.2, all: 2.4)
        #expect(gaps.mode == .online)
        #expect(gaps.hasSystemTrack)
        // Not counted, so not known to be silent.
        var unknown = automatic()
        unknown.settleMode(long: nil, all: nil)
        #expect(unknown.hasSystemTrack)
    }

    @Test func wordsOnTheSystemTrackMakeItOnline() {
        func said(_ lines: [(TrackKind, String)]) -> MeetingResult {
            MeetingResult(segments: lines.map { Segment(start: 0, end: 1, text: $0.1, speaker: 0, track: $0.0) },
                          speakers: [], modelID: "m", embeddingModelID: "e")
        }
        var unsure = automatic()
        unsure.settleMode(long: 0, all: 108)
        #expect(unsure.settledMode(in: said([(.mic, "시작할게요."), (.system, "네.")])) == .online)
        #expect(unsure.settledMode(in: said([(.mic, "시작할게요.")])) == .inPerson)
        #expect(unsure.settledMode(in: said([(.mic, "시작할게요."), (.system, " ...")])) == .inPerson)
        // A picked mode, and one that is known, stay.
        for mode in [MeetingMode.online, .hybrid] {
            var picked = automatic()
            picked.mode = mode
            #expect(picked.settledMode(in: said([])) == mode)
        }
        var alone = automatic(hasSystemTrack: false)
        alone.mode = .inPerson
        #expect(alone.settledMode(in: said([(.mic, "시작할게요.")])) == .inPerson)
    }

    /// It never got its stop: both tracks are kept, and it isn't automatic any more.
    @Test func aCrashLeavesNoAutomaticRecording() {
        #expect(QueuePolicy.recoverAfterLaunch(automatic())?.mode == .online)
        #expect(QueuePolicy.recoverAfterLaunch(automatic())?.hasSystemTrack == true)
        #expect(QueuePolicy.recoverAfterLaunch(automatic(hasSystemTrack: false))?.mode == .inPerson)
        var hybrid = automatic()
        hybrid.mode = .hybrid
        #expect(QueuePolicy.recoverAfterLaunch(hybrid)?.mode == .hybrid)
    }
}

@Suite struct SpokenLanguageTests {
    private func detected(_ text: String, _ fallback: AppLanguage) -> String {
        SpokenLanguage.detect(text, fallback: fallback)
    }

    @Test func theTextTellsTheLanguage() {
        let korean = "안녕하세요, 오늘은 다음 분기 예산과 일정에 대해서 이야기하겠습니다. 먼저 지난주에 정한 내용을 확인할게요."
        let english = "Good morning everyone, let's go over the budget for the next quarter and then look at the schedule."
        #expect(detected(korean, .english) == "ko")
        #expect(detected(english, .korean) == "en")
    }

    @Test func aKoreanMeetingWithEnglishWordsIsKorean() {
        let text = "이번 스프린트에서는 API 응답 시간을 줄이는 게 목표예요. dashboard는 다음 주에 배포하고, 리뷰는 금요일 오후에 하겠습니다."
        #expect(detected(text, .english) == "ko")
    }

    @Test func tooLittleTextTakesTheAppsLanguage() {
        for text in ["", " \n", "...", "123 456", "OK.", "Zoom"] {
            #expect(detected(text, .korean) == "ko")
            #expect(detected(text, .english) == "en")
        }
        // Korean letters tell by themselves.
        #expect(detected("네, 알겠습니다.", .english) == "ko")
    }

    @Test func aPickedLanguageStays() {
        let result = MeetingResult(segments: [Segment(start: 0, end: 1, text: "네, 알겠습니다.", speaker: 0, track: .mic)],
                                   speakers: [], modelID: "m", embeddingModelID: "e")
        #expect(SpokenLanguage.settled("en", in: result, fallback: .english) == "en")
        #expect(SpokenLanguage.settled(SpokenLanguage.auto, in: result, fallback: .english) == "ko")
    }
}

@MainActor
@Suite struct AutomaticLibraryTests {
    @Test func aNewMeetingIsAutomaticAndStaysSo() throws {
        let library = Library(db: try AppDatabase.inMemory())
        let meeting = Meeting(name: "Weekly", colorIndex: 0, folderID: nil, position: 0)
        #expect(meeting.mode == .auto)
        #expect(meeting.language == SpokenLanguage.auto)
        try library.save(meeting)
        #expect(library.meetings.first == meeting)
    }

    /// Meetings from before there was Automatic keep what they had.
    @Test func earlierMeetingsKeepTheirModeAndLanguage() throws {
        let db = try DatabaseQueue()
        try AppDatabase.migrator.migrate(db, upTo: "v17-save-places")
        try db.write { db in
            for (position, mode) in [MeetingMode.inPerson, .online, .hybrid].enumerated() {
                try Meeting(name: mode.rawValue, colorIndex: 0, mode: mode, language: position == 0 ? "ko" : "en",
                            folderID: nil, position: position).insert(db, without: ["showsLive", "presentation", "others"])
            }
        }
        try AppDatabase.migrator.migrate(db)
        let meetings = Library(db: db).meetings.sorted { $0.position < $1.position }
        #expect(meetings.map(\.mode) == [.inPerson, .online, .hybrid])
        #expect(meetings.map(\.language) == ["ko", "en", "en"])
    }

    /// An earlier Tact stops at a migration it doesn't know, before it reads a mode it doesn't know.
    @Test func anEarlierTactDoesNotOpenIt() throws {
        let applied = try AppDatabase.inMemory().read { try AppDatabase.migrator.appliedIdentifiers($0) }
        #expect(applied.contains("v18-automatic"))
    }
}

/// Hears a language of its own each time, and keeps what it was asked for.
private actor Listener: Engine {
    private var texts: [String]
    private(set) var jobs: [MeetingJob] = []

    init(_ texts: [String]) {
        self.texts = texts
    }

    func run(_ job: EngineJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult {
        guard case .transcribeMeeting(let meeting) = job, !texts.isEmpty else {
            throw EngineError.unreadableAudio
        }
        jobs.append(meeting)
        let segment = Segment(start: 0, end: 1, text: texts.removeFirst(), speaker: 0, track: .mic)
        return .meeting(MeetingResult(segments: [segment], speakers: [], modelID: "m", embeddingModelID: "e"))
    }
}

@MainActor
@Suite struct TranscribingAgainTests {
    private static let korean = "네, 알겠습니다."
    private static let english = "Good morning everyone, let's go over the budget for the next quarter and then look at the schedule."

    /// Transcribes a recording twice, and gives it after each time.
    private func twice(_ language: String, engine: Listener) async throws -> [Recording] {
        let library = Library(db: try AppDatabase.inMemory())
        var recording = Recording(title: "T", meetingID: nil, startedAt: Date(), mode: .inPerson, language: language, folderID: nil,
                                  attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: false)
        recording.status = .queued
        try library.save(recording)
        let queue = ProcessingQueue(library: library, engine: engine) {
            .init(modelID: "m", modelDirectory: "/m", languageName: { $0 })
        }
        var after: [Recording] = []
        for _ in 0..<2 {
            try queue.transcribeNow(recording.id)
            queue.kick()
            for _ in 0..<500 where queue.worker != nil {
                try await Task.sleep(for: .milliseconds(10))
            }
            after.append(try #require(library.recording(recording.id)))
        }
        return after
    }

    @Test func anAutomaticRecordingHearsTheLanguageAgain() async throws {
        let engine = Listener([Self.korean, Self.english])
        let after = try await twice(SpokenLanguage.auto, engine: engine)
        #expect(after.map(\.status) == [.done, .done])
        #expect(after.map(\.language) == ["ko", "en"])
        #expect(after.map(\.detectsLanguage) == [true, true])
        let jobs = await engine.jobs
        #expect(jobs.map(\.language) == [SpokenLanguage.auto, SpokenLanguage.auto])
        #expect(jobs.map(\.fallbackLanguage) == ["en", "en"])
    }

    @Test func aPickedLanguageIsNeverAutomatic() async throws {
        let engine = Listener([Self.korean, Self.english])
        let after = try await twice("ko", engine: engine)
        #expect(after.map(\.language) == ["ko", "ko"])
        #expect(after.map(\.detectsLanguage) == [false, false])
        let jobs = await engine.jobs
        #expect(jobs.map(\.language) == ["ko", "ko"])
        #expect(jobs.map(\.fallbackLanguage) == [nil, nil])
    }

    /// Whether they were automatic isn't known: they keep the language they have.
    @Test func earlierRecordingsKeepTheirLanguage() throws {
        let db = try DatabaseQueue()
        try AppDatabase.migrator.migrate(db, upTo: "v19-meeting-switches")
        var recording = automatic()
        recording.language = "ko"
        try db.write { try recording.insert($0, without: ["detectsLanguage", "modePicked", "others"]) }
        try AppDatabase.migrator.migrate(db)
        let library = Library(db: db)
        #expect(library.recordings.map(\.language) == ["ko"])
        #expect(library.recordings.map(\.detectsLanguage) == [false])
    }
}
