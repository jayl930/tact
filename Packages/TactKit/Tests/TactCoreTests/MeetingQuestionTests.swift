import Foundation
import TactEngineKit
import Testing
@testable import TactCore

private final class Box<Value: Sendable>: @unchecked Sendable {
    var value: Value
    init(_ value: Value) {
        self.value = value
    }
}

private struct ListeningEngine: Engine {
    let jobs = Box<[MeetingJob]>([])

    func run(_ job: EngineJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult {
        if case .transcribeMeeting(let meeting) = job {
            jobs.value.append(meeting)
        }
        return .meeting(MeetingResult(
            segments: [Segment(start: 0, end: 1, text: "네", speaker: 0, track: .mic)],
            speakers: [Speaker(index: 0, personID: nil, unknownNumber: 1, embedding: [], talkTime: 1)],
            modelID: "fake",
            embeddingModelID: "fake"
        ))
    }
}

/// The question about a finished recording: how long it holds the transcription, and what stays of it without an
/// answer.
@MainActor
@Suite struct MeetingQuestionTests {
    private static let start = Date(timeIntervalSince1970: 1_800_000_000)

    private let library: Library
    private let queue: ProcessingQueue
    private let engine = ListeningEngine()
    private let clock = Box(MeetingQuestionTests.start)
    /// Until then the queue only waits.
    private let hasModel = Box(false)
    private let minho = Person(name: "민호", colorIndex: 0)
    private let weekly = Meeting(name: "주간", colorIndex: 0, mode: .auto, language: "ko", folderID: nil, attendeeIDs: [], position: 0)
    private let usual = AppLanguage.korean.untitledMeeting(MeetingQuestionTests.start)
    private let id: Recording.ID

    /// Recorded as a new meeting in Automatic, which found it online, and to be transcribed at once.
    init() throws {
        library = try Library(db: AppDatabase.inMemory())
        try library.save(minho)
        try library.save(weekly)
        var recording = Recording(title: usual, meetingID: nil, startedAt: Self.start, mode: .online, language: "ko", folderID: nil,
                                  attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: true)
        recording.modePicked = false
        recording.status = .queued
        try library.save(recording)
        id = recording.id
        let context = ProcessingQueue.Context(modelID: "fake", modelDirectory: "/m", languageName: { $0 }, usesHotwords: true)
        queue = ProcessingQueue(library: library, engine: engine, now: { [clock] in clock.value }, context: { [hasModel] in
            hasModel.value ? context : nil
        })
        queue.hold(id)
    }

    private var recording: Recording? { library.recordings.first { $0.id == id } }

    /// Seconds after Stop.
    private var transcribedAt: TimeInterval? { recording?.nextAttemptAt?.timeIntervalSince(Self.start) }

    private func ask() throws -> AskedRecording {
        try AskedRecording(#require(recording))
    }

    /// What the card says, with the usual name when none is given.
    private func card(_ title: String? = nil, of meeting: Meeting? = nil, people: [Person.ID] = [], mode: MeetingMode = .online) -> MeetingAnswer {
        MeetingAnswer(meetingID: meeting?.id, title: title ?? usual, mode: mode, language: "ko", folderID: nil, attendeeIDs: people)
    }

    // MARK: Holding

    @Test func waitsThreeMinutesAfterTheLastUse() {
        #expect(transcribedAt == 180)
        clock.value = Self.start + 100
        queue.keepHolding(id)
        #expect(transcribedAt == 280)
    }

    /// Every letter is a use, and is no change to the library.
    @Test func aUseRightAfterAnotherChangesNothing() {
        clock.value = Self.start + 4
        queue.keepHolding(id)
        #expect(transcribedAt == 180)
    }

    @Test func waitsAsLongAsSettingsSay() {
        queue.answerTime = 600
        clock.value = Self.start + 60
        queue.keepHolding(id)
        #expect(transcribedAt == 660)
    }

    @Test func isLetGoWithWhatWasTypedLastWhenNobodyUsesIt() async throws {
        let asked = try ask()
        queue.onNoAnswer = { [queue, id] in
            #expect(queue.held == id)
            _ = try? queue.keepPicks(card("예산"), of: asked)
        }
        queue.answerTime = 0.05
        queue.hold(id)
        try await untilLetGo()
        #expect(recording?.title == "예산" && recording?.status == .queued && recording?.nextAttemptAt == nil)
    }

    /// The Mac slept over the question: its time is long past as it wakes, and the queue looks for work before the
    /// question has gone.
    @Test func isNotStartedUntilTheQuestionIsOver() async throws {
        hasModel.value = true
        clock.value = Self.start + 10_000
        queue.userIsBack()
        #expect(queue.held == id && queue.worker == nil)
        let asked = try ask()
        queue.onNoAnswer = { [queue] in
            #expect(queue.worker == nil)
            _ = try? queue.keepPicks(card("예산", people: [minho.id]), of: asked)
        }
        queue.answerTime = 0.05
        queue.keepHolding(id)
        try await untilLetGo()
        await queue.worker?.value
        #expect(recording?.status == .done && recording?.title == "예산")
        #expect(engine.jobs.value.map(\.hotwords) == [["민호"]])
    }

    /// On return, and the user is back with the question still there: it is queued, and waits for the answer.
    @Test func theReturnDoesNotEndTheQuestion() async throws {
        hasModel.value = true
        try library.update(id) {
            $0.status = .waiting
            $0.waitReason = .onReturn
            $0.nextAttemptAt = nil
        }
        queue.userIsBack()
        let queued = try #require(recording)
        #expect(queued.status == .queued && queue.held == id && queue.worker == nil)
        #expect(queue.canAnswer(queued))
        queue.letGo(id)
        await queue.worker?.value
        #expect(recording?.status == .done)
    }

    /// On return and Manual: the question goes, and the recording waits as it would have.
    @Test func oneThatWaitsAnywayIsNotStartedByThat() async throws {
        try library.update(id) {
            $0.status = .waiting
            $0.waitReason = .onReturn
            $0.nextAttemptAt = nil
        }
        queue.answerTime = 0.05
        queue.hold(id)
        #expect(queue.held == id && recording?.nextAttemptAt == nil)
        try await untilLetGo()
        #expect(recording?.status == .waiting && recording?.waitReason == .onReturn)
        let waiting = try #require(recording)
        #expect(queue.canAnswer(waiting))
    }

    @Test func isOverOnceItIsAskedForElsewhere() throws {
        try queue.transcribeNow(id)
        #expect(queue.held == nil && recording?.nextAttemptAt == nil)
    }

    private func untilLetGo() async throws {
        for _ in 0..<200 where queue.held != nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(queue.held == nil)
    }

    // MARK: Without an answer

    @Test func whatWasTypedAndPickedStays() throws {
        let kept = try queue.keepPicks(card("예산"), of: ask())
        _ = try queue.keepPicks(card("예산 회의", people: [minho.id]), of: kept)
        queue.letGo(id)
        #expect(recording?.title == "예산 회의")
        #expect(recording?.attendeeIDs == [minho.id])
        #expect(recording?.status == .queued && recording?.nextAttemptAt == nil)
    }

    @Test func isTranscribedWithThePeopleWhoWerePicked() async throws {
        _ = try queue.keepPicks(card("예산", people: [minho.id]), of: ask())
        hasModel.value = true
        queue.letGo(id)
        for _ in 0..<200 where recording?.status != .done {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(recording?.status == .done && recording?.title == "예산")
        #expect(recording?.attendeeIDs == [minho.id])
        #expect(engine.jobs.value.map(\.hotwords) == [["민호"]])
    }

    @Test func aNameGivenInTheWindowMeanwhileStays() throws {
        let kept = try queue.keepPicks(card("예산"), of: ask())
        let typed = try #require(recording)
        #expect(!kept.isBehind(typed))
        try library.update(id) { $0.title = "분기 예산" }
        let renamed = try #require(recording)
        #expect(kept.isBehind(renamed))
        _ = try queue.keepPicks(card("예산", people: [minho.id]), of: kept)
        #expect(recording?.title == "분기 예산")
        #expect(recording?.attendeeIDs == [minho.id])
    }

    /// Cards start anew for a change from elsewhere, never for a letter typed on them.
    @Test func whatACardPutsInIsNoChangeFromElsewhere() throws {
        let other = try ask()
        var typing = other
        for picks in [card("ㅇ"), card("예"), card("예산", people: [minho.id]), card(people: [minho.id], mode: .auto), card("예", mode: .hybrid)] {
            typing = try queue.keepPicks(picks, of: typing)
            let now = try #require(recording)
            #expect(!typing.isBehind(now))
            #expect(other.isBehind(now))
        }
    }

    @Test func anEmptiedNameIsTheUsualOneAgain() throws {
        let kept = try queue.keepPicks(card("예산"), of: ask())
        _ = try queue.keepPicks(card(), of: kept)
        #expect(recording?.title == usual)
    }

    @Test func automaticIsAgainTheModeItSettledOn() throws {
        let kept = try queue.keepPicks(card(mode: .hybrid), of: ask())
        #expect(recording?.mode == .hybrid && recording?.modePicked == true)
        _ = try queue.keepPicks(card(mode: .auto), of: kept)
        #expect(recording?.mode == .online && recording?.modePicked == false)
    }

    @Test func aCardThatSaysNothingNewChangesNothing() throws {
        let before = recording
        let asked = try ask()
        #expect(try queue.keepPicks(card(), of: asked) == asked)
        #expect(recording == before)
    }

    @Test func aRecordingBeingTranscribedStaysAsItIs() throws {
        let asked = try ask()
        try library.update(id) { $0.status = .processing }
        _ = try queue.keepPicks(card("예산", people: [minho.id]), of: asked)
        #expect(recording?.title == usual)
        #expect(recording?.attendeeIDs.isEmpty == true)
    }

    /// Shown or chosen, only the answer makes it another meeting.
    @Test func aSavedMeetingNeedsTheAnswer() throws {
        _ = try queue.keepPicks(card("주간", of: weekly), of: ask())
        #expect(recording?.meetingID == nil && recording?.title == usual)
        try library.update(id) {
            $0.meetingID = weekly.id
            $0.title = "주간"
        }
        _ = try queue.keepPicks(card("예산"), of: ask())
        #expect(recording?.meetingID == weekly.id && recording?.title == "주간")
    }

    // MARK: With an answer

    @Test func aSavedMeetingTakesNothingThatWasTypedForANewOne() throws {
        let kept = try queue.keepPicks(card("예산", people: [minho.id], mode: .inPerson), of: ask())
        try queue.answer(id, with: card("주간", of: weekly, mode: .auto), after: kept, languageName: "한국어")
        #expect(recording?.meetingID == weekly.id && recording?.title == "주간")
        #expect(recording?.attendeeIDs.isEmpty == true)
        #expect(recording?.mode == .online && recording?.modePicked == false)
    }

    @Test func aNameFromBeforeTheQuestionStaysInASavedMeeting() throws {
        try library.update(id) { $0.title = "예산" }
        try queue.answer(id, with: card("주간", of: weekly), after: ask(), languageName: "한국어")
        #expect(recording?.meetingID == weekly.id && recording?.title == "예산")
    }

    @Test func aNameEmptiedBeforeTheAnswerIsTheUsualOne() throws {
        try library.update(id) { $0.title = "예산" }
        try queue.answer(id, with: card(people: [minho.id]), after: ask(), languageName: "한국어")
        #expect(recording?.title == usual)
        #expect(recording?.attendeeIDs == [minho.id])
    }
}
