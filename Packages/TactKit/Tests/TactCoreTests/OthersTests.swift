import Foundation
import GRDB
import Testing
@testable import TactEngineKit
@testable import TactCore

/// Gives back the voices it was made with, and keeps the jobs it was asked for.
private actor Recorder: Engine {
    private let result: MeetingResult
    private(set) var jobs: [MeetingJob] = []

    init(_ result: MeetingResult) {
        self.result = result
    }

    func run(_ job: EngineJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult {
        guard case .transcribeMeeting(let meeting) = job else {
            throw EngineError.crashed
        }
        jobs.append(meeting)
        return .meeting(result)
    }
}

/// Who the voices are when people come who aren't listed: the user said how many, or nobody said.
@MainActor
@Suite struct OthersTests {
    private let library: Library
    private let me: UUID
    private let ana = Person(name: "Ana", colorIndex: 0), ben = Person(name: "Ben", colorIndex: 1)
    private static let voices: [[Float]] = (0..<6).map { axis in (0..<6).map { $0 == axis ? 1 : 0 } }

    init() throws {
        library = Library(db: try AppDatabase.inMemory())
        try library.seedIfEmpty()
        me = try #require(library.people.first { $0.isMe }).id
        try library.save(ana)
        try library.save(ben)
    }

    private func recording(_ people: [Person], others: Int? = nil, mode: MeetingMode = .online, system: Bool = true) -> Recording {
        Recording(title: "T", meetingID: nil, startedAt: Date(timeIntervalSince1970: 0), mode: mode, language: "ko", folderID: nil,
                  attendeeIDs: people.map(\.id), others: others, audioDirectory: "/nowhere", hasSystemTrack: system)
    }

    private func voice(_ index: Int, _ embedding: [Float], talk: Double = 60, short: [Float]? = nil, person: UUID? = nil) -> Speaker {
        var speaker = Speaker(index: index, personID: person, unknownNumber: nil, embedding: embedding, talkTime: talk)
        speaker.shortVoice = short
        return speaker
    }

    /// Each voice says one line, in order. The mic hears the first `mic` of them.
    private func result(_ speakers: [Speaker], mic: Int = 1) -> MeetingResult {
        let segments = speakers.enumerated().map { place, speaker in
            Segment(start: Double(place) * 5, end: Double(place) * 5 + 4, text: "말", speaker: speaker.index, track: place < mic ? .mic : .system)
        }
        return MeetingResult(segments: segments, speakers: speakers, modelID: "m", embeddingModelID: "e")
    }

    /// The user on the mic and `count` clear voices on the Mac's side.
    private func call(_ count: Int) -> MeetingResult {
        result((0...count).map { voice($0, Self.voices[$0], talk: 60 + Double($0)) })
    }

    private func join(_ result: MeetingResult, _ recording: Recording) -> MeetingResult {
        ProcessingQueue(library: library, engine: Recorder(result), context: { nil }).join(result, in: recording)
    }

    private func transcribe(_ recording: Recording, hearing result: MeetingResult) async throws -> (Recording, MeetingJob) {
        var recording = recording
        recording.status = .queued
        try library.save(recording)
        let engine = Recorder(result)
        let queue = ProcessingQueue(library: library, engine: engine) {
            .init(modelID: "m", modelDirectory: "/m", languageName: { $0 })
        }
        queue.kick()
        for _ in 0..<500 where library.recording(recording.id)?.status != .done {
            try await Task.sleep(for: .milliseconds(10))
        }
        let done = try #require(library.recording(recording.id))
        return (done, try #require(await engine.jobs.first))
    }

    // MARK: Automatic

    /// One person was listed for an online meeting and four spoke: all of them became that person.
    @Test func fourVoicesOnACallAreNotTheOnePersonListed() async throws {
        let meeting = Meeting(name: "Weekly", colorIndex: 0, mode: .online, language: "ko", folderID: nil, attendeeIDs: [ana.id], position: 0)
        try library.save(meeting)
        var recording = recording([ana])
        recording.meetingID = meeting.id
        let (done, job) = try await transcribe(recording, hearing: call(4))
        let speakers = try #require(done.result).speakers
        #expect(speakers.map(\.personID) == [me, nil, nil, nil, nil])
        #expect(speakers.map(\.joined) == [nil, nil, nil, nil, nil])
        #expect(speakers.map(\.unknownNumber) == [nil, 1, 2, 3, 4])
        #expect(job.tracks.allSatisfy { $0.speakers == nil })
    }

    @Test func oneClearVoiceASideIsThatPersonWithTheShortOnes() {
        let heard = result([voice(0, Self.voices[0]), voice(1, Self.voices[1], talk: 5, short: [0.8, 0.6, 0, 0, 0, 0]),
                            voice(2, Self.voices[2]), voice(3, Self.voices[3], talk: 2, short: [])], mic: 2)
        let joined = join(heard, recording([ana]))
        #expect(joined.speakers.map(\.personID) == [me, me, ana.id, ana.id])
        #expect(joined == join(heard, recording([ana], others: 0)))
    }

    @Test func aShortVoiceClearlyUnlikeTheClearOneStays() {
        let heard = result([voice(0, Self.voices[0]), voice(1, Self.voices[1]), voice(2, Self.voices[2], talk: 5, short: Self.voices[2])])
        let joined = join(heard, recording([ana]))
        #expect(joined.speakers.map(\.personID) == [me, ana.id, nil])
        #expect(joined.speakers[2].joined == nil)
    }

    @Test func aSideWithSomeoneElseIsLeftAlone() {
        let heard = result([voice(0, Self.voices[0]), voice(1, Self.voices[1], person: ben.id), voice(2, Self.voices[2], talk: 2, short: [])])
        #expect(join(heard, recording([ana])).speakers.map(\.personID) == [me, ben.id, nil])
    }

    @Test func withoutAClearVoiceTheOneThatTalksMostStandsForTheSide() {
        let heard = result([voice(0, Self.voices[0]), voice(1, Self.voices[1], talk: 2, short: []), voice(2, Self.voices[1], talk: 6, short: [])])
        let joined = join(heard, recording([ana]))
        #expect(joined.speakers.map(\.joined) == [nil, 2, nil])
        #expect(joined.speakers.map(\.personID) == [me, ana.id, ana.id])
    }

    @Test func aStraySecondJoinsTheVoiceItIsClosestTo() {
        var heard = call(3)
        heard.speakers[2].personID = ana.id
        heard.speakers[3].talkTime = 1
        heard.speakers[3].shortVoice = []
        heard.speakers[3].embedding = [0, 0.1, 0.3, 0, 0, 0]
        let joined = join(heard, recording([ana]))
        #expect(joined.speakers.map(\.joined) == [nil, nil, nil, 2])
        #expect(joined.speakers.map(\.personID) == [me, nil, ana.id, ana.id])
        // Three seconds may be someone, and a voice the user took apart is.
        heard.speakers[3].talkTime = 3
        #expect(join(heard, recording([ana])).speakers[3].joined == nil)
        heard.speakers[3].talkTime = 1
        heard.speakers[3].named = true
        #expect(join(heard, recording([ana])).speakers[3].joined == nil)
    }

    @Test func amongSeveralVoicesOnlyAKnownOneIsNamed() {
        var heard = call(3)
        heard.speakers[2].personID = ana.id
        #expect(join(heard, recording([ana])).speakers.map(\.personID) == [me, nil, ana.id, nil])
    }

    @Test func whatTheUserSaidAboutAVoiceStays() {
        var heard = call(2)
        heard.speakers[0].named = true
        heard.speakers[1].personID = ben.id
        heard.speakers[1].named = true
        heard.speakers[2].named = true
        #expect(join(heard, recording([ana])) == heard)
    }

    // MARK: Nobody else

    @Test func nobodyElseMakesACallOfTwo() {
        let joined = join(call(4), recording([ana], others: 0))
        #expect(joined == VoiceJoining.joinCall(call(4), me: me, other: ana.id))
        #expect(joined.groups.count == 2)
    }

    @Test func nobodyElseWithSeveralListedNamesNobodyByGuess() {
        #expect(join(call(4), recording([ana, ben], others: 0)) == call(4))
    }

    @Test func nobodyElseWithNobodyListedIsAutomatic() {
        #expect(library.others(in: recording([], others: 0)) == nil)
        #expect(join(call(4), recording([], others: 0)) == join(call(4), recording([])))
    }

    // MARK: A number

    /// The mic is the user's, but the one voice of the other side needn't be the person listed.
    @Test func aNumberNamesOnlyTheUser() {
        #expect(join(call(1), recording([ana], others: 1)).speakers.map(\.personID) == [me, nil])
        #expect(join(call(3), recording([ana], others: 2)).speakers.map(\.personID) == [me, nil, nil, nil])
    }

    /// With a number, a short piece of the user's own voice became one more participant and the user lost the name.
    @Test func aNumberKeepsTheUsersShortVoiceTheirs() {
        let heard = result([voice(0, Self.voices[0], talk: 400), voice(1, Self.voices[0], talk: 11, short: Self.voices[0])]
            + (2..<5).map { voice($0, Self.voices[$0]) }, mic: 2)
        for others in [1, 2, 3, 4] {
            let speakers = join(heard, recording([ana], others: others)).speakers
            #expect(speakers.map(\.joined) == [nil, 0, nil, nil, nil])
            #expect(speakers.map(\.personID) == [me, me, nil, nil, nil])
        }
    }

    /// The user's voice in two on the mic, and `count` others.
    private func splitVoice(others count: Int) -> MeetingResult {
        let own = [voice(0, Self.voices[0], person: me), voice(1, Self.voices[0], talk: 5, short: Self.voices[0])]
        return result(own + (2..<(2 + count)).map { voice($0, Self.voices[$0]) }, mic: 2)
    }

    @Test func aNumberMakesRoomBeforeItIsCrowded() {
        // The user, Ana and one more: a fourth voice is one too many, a third isn't.
        #expect(join(splitVoice(others: 2), recording([ana], others: 1, mode: .hybrid)).speakers[1].joined == 0)
        #expect(join(splitVoice(others: 1), recording([ana], others: 1, mode: .hybrid)).speakers[1].joined == nil)
        #expect(join(splitVoice(others: 2), recording([ana], others: 2, mode: .hybrid)).speakers[1].joined == nil)
    }

    /// Ana is missing and known not to be the short voice. It can still be someone who isn't listed.
    @Test func theOthersHaveToBeFoundToo() {
        let prints = [Voiceprint(personID: ana.id, embedding: Self.voices[5], embeddingModelID: "e")]
        func joined(_ others: Int) -> Int? {
            VoiceJoining.join(splitVoice(others: 1), expected: [ana.id, me], others: others, voiceprints: prints).speakers[1].joined
        }
        #expect(joined(1) == 0)
        #expect(joined(2) == nil)
    }

    @Test(arguments: [nil, 1, 3])
    func differentVoicesAreNeverOne(others: Int?) {
        var heard = call(5)
        for index in 2...5 {
            heard.speakers[index].shortVoice = Self.voices[index]
        }
        #expect(join(heard, recording([ana], others: others)).speakers.allSatisfy { $0.joined == nil })
    }

    // MARK: Bounds

    private func bounds(_ mode: MeetingMode, online: Bool = false, system: Bool = true, others: Int?) -> [SpeakerBounds?] {
        let tracks = [Track(kind: .mic, path: "m")] + (system ? [Track(kind: .system, path: "s")] : [])
        return SpeakerCount.bound(tracks, mode: mode, surelyOnline: online, listed: 2, others: others).map(\.speakers)
    }

    @Test(arguments: MeetingMode.allCases)
    func automaticBoundsNothing(mode: MeetingMode) {
        #expect(bounds(mode, online: mode == .online, others: nil) == [nil, nil])
        #expect(bounds(mode, system: false, others: nil) == [nil])
    }

    @Test func boundsOfEachMode() {
        #expect(bounds(.online, online: true, others: 0) == [SpeakerBounds(most: 1), SpeakerBounds(most: 2)])
        #expect(bounds(.online, online: true, others: 3) == [nil, SpeakerBounds(least: 3, most: 5)])
        #expect(bounds(.inPerson, system: false, others: 0) == [SpeakerBounds(most: 3)])
        #expect(bounds(.inPerson, system: false, others: 3) == [SpeakerBounds(least: 3, most: 6)])
        for others in [0, 3] {
            let withUser = SpeakerBounds(most: 3 + others), without = SpeakerBounds(most: 2 + others)
            #expect(bounds(.hybrid, others: others) == [withUser, withUser])
            // Guessed, or in person with the Mac's track still there.
            #expect(bounds(.online, others: others) == [withUser, without])
            #expect(bounds(.inPerson, others: others) == [withUser, without])
            #expect(bounds(.auto, others: others) == [withUser, without])
            #expect(bounds(.online, system: false, others: others) == [withUser])
        }
    }

    @Test func theJobCarriesTheBounds() async throws {
        let (_, job) = try await transcribe(recording([ana], others: 3), hearing: call(4))
        #expect(job.tracks.map(\.speakers) == [nil, SpeakerBounds(least: 3, most: 4)])
        // Nobody else on a call of two: as heard, and then joined.
        let (_, alone) = try await transcribe(recording([ana], others: 0), hearing: call(1))
        #expect(alone.tracks.allSatisfy { $0.speakers == nil })
        var guessed = recording([ana], others: 0)
        guessed.modePicked = false
        let (_, other) = try await transcribe(guessed, hearing: call(1))
        #expect(other.tracks.map(\.speakers) == [SpeakerBounds(most: 2), SpeakerBounds(most: 1)])
    }

    // MARK: Kept

    @Test func roundTrips() throws {
        let meeting = Meeting(name: "Weekly", colorIndex: 0, folderID: nil, others: 4, position: 0)
        try library.save(meeting)
        let recording = recording([ana], others: 0)
        try library.save(recording)
        #expect(library.meetings.first?.others == 4)
        #expect(library.recordings.first?.others == 0 && library.recording(recording.id)?.others == 0)
    }

    @Test func earlierRowsAreAutomatic() throws {
        let db = try DatabaseQueue()
        try AppDatabase.migrator.migrate(db, upTo: "v21-mode-picked")
        let meeting = Meeting(name: "Weekly", colorIndex: 0, folderID: nil, attendeeIDs: [ana.id], position: 0)
        let recording = recording([ana])
        try db.write { db in
            try meeting.insert(db, without: ["others"])
            try recording.insert(db, without: ["others"])
        }
        try AppDatabase.migrator.migrate(db)
        let updated = Library(db: db)
        #expect(updated.meetings == [meeting])
        #expect(updated.recordings.map(\.id) == [recording.id] && updated.recordings.map(\.others) == [nil])
    }

    @Test func numbersGiveWayToThePeopleListed() {
        #expect(AttendeeLimit.others(nil, with: 3) == nil)
        #expect(AttendeeLimit.others(0, with: 3) == 0)
        #expect(AttendeeLimit.others(0, with: 0) == nil)
        #expect(AttendeeLimit.others(-1, with: 3) == 0)
        #expect(AttendeeLimit.others(99, with: 0) == 14)
        #expect(AttendeeLimit.others(14, with: 4) == 11)
        #expect(AttendeeLimit.others(3, with: 15) == nil)
        #expect(AttendeeLimit.others(0, with: 15) == 0)
    }

    @Test func choicesFitTheMeeting() {
        #expect(AttendeeLimit.othersChoices(with: 0) == [nil] + (1...14).map { $0 })
        #expect(AttendeeLimit.othersChoices(with: 13) == [0, nil, 1, 2])
        #expect(AttendeeLimit.othersChoices(with: 15) == [0, nil])
    }
}
