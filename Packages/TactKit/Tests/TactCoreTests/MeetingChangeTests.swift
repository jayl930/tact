import Foundation
import Testing
import TactEngineKit
@testable import TactCore

private struct NoEngine: Engine {
    func run(_ job: EngineJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult {
        throw EngineError.crashed
    }
}

/// A transcript started under the wrong meeting moves to the right one: meeting, attendees, voices and
/// files, and back again.
@MainActor
@Suite struct MeetingChangeTests {
    @MainActor
    private struct World {
        let library: Library
        let queue: ProcessingQueue
        let summarizer: Summarizer
        let weeklyFolder: URL
        let designFolder: URL
        let weekly: Meeting
        let design: Meeting
        let minho: Person
        let jisoo: Person
        let haneul: Person
        let id: Recording.ID

        var recording: Recording? { library.recording(id) }
        /// Who each speaker is, by index.
        var voices: [UUID?] { recording?.result?.speakers.sorted { $0.index < $1.index }.map(\.personID) ?? [] }
    }

    private static let minhoVoice: [Float] = [1, 0, 0]
    private static let jisooVoice: [Float] = [0, 1, 0]
    private static let haneulVoice: [Float] = [0, 0, 1]

    /// "Weekly" (민호, 지수) and "Design" (지수, 하늘), each with its own folder. A Weekly transcript of
    /// three voices: 민호 matched by voice, 지수 named by the user, and one nobody knew, who is 하늘.
    private func make(title: String = "Weekly") throws -> World {
        let library = try Library(db: AppDatabase.inMemory())
        try library.seedIfEmpty()
        let temp = try #require(FileManager.default.temporaryDirectory.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath)
        let root = URL(fileURLWithPath: temp).appendingPathComponent(UUID().uuidString)
        let weeklyFolder = root.appendingPathComponent("Weekly"), designFolder = root.appendingPathComponent("Design")
        for folder in [weeklyFolder, designFolder] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let first = Folder(name: "Weekly", path: weeklyFolder.path, position: 0)
        let second = Folder(name: "Design", path: designFolder.path, position: 1)
        try library.save(first)
        try library.save(second)
        let minho = Person(name: "민호", colorIndex: 0)
        let jisoo = Person(name: "지수", colorIndex: 1)
        let haneul = Person(name: "하늘", colorIndex: 2)
        for (person, voice) in [(minho, Self.minhoVoice), (jisoo, Self.jisooVoice), (haneul, Self.haneulVoice)] {
            try library.save(person)
            try library.save(VoiceClip(personID: person.id, source: "test", duration: 30, embedding: voice, embeddingModelID: "fake"))
        }
        let weekly = Meeting(name: "Weekly", colorIndex: 0, mode: .inPerson, language: "ko", folderID: first.id,
                             attendeeIDs: [minho.id, jisoo.id], position: 0)
        let design = Meeting(name: "Design", colorIndex: 1, mode: .inPerson, language: "ko", folderID: second.id,
                             attendeeIDs: [jisoo.id, haneul.id], position: 1)
        try library.save(weekly)
        try library.save(design)

        var recording = Recording(title: title, meetingID: weekly.id, startedAt: Date(timeIntervalSince1970: 0), mode: .inPerson,
                                  language: "ko", folderID: first.id, attendeeIDs: [minho.id, jisoo.id], audioDirectory: "/nowhere",
                                  hasSystemTrack: false)
        recording.duration = 60
        recording.status = .done
        var named = Speaker(index: 1, personID: jisoo.id, unknownNumber: nil, embedding: [0.2, 0.9, 0.1], talkTime: 2)
        named.named = true
        recording.result = MeetingResult(
            segments: [
                Segment(start: 0, end: 2, text: "시작할게요.", speaker: 0, track: .mic),
                Segment(start: 2, end: 4, text: "네.", speaker: 1, track: .mic),
                Segment(start: 4, end: 6, text: "목록부터 볼게요.", speaker: 2, track: .mic),
            ],
            speakers: [
                Speaker(index: 0, personID: minho.id, unknownNumber: nil, embedding: Self.minhoVoice, talkTime: 2),
                named,
                Speaker(index: 2, personID: nil, unknownNumber: 1, embedding: [0.1, 0.1, 0.95], talkTime: 2),
            ],
            modelID: "fake",
            embeddingModelID: "fake"
        )
        try library.save(recording)
        let queue = ProcessingQueue(library: library, engine: NoEngine(), removeFile: { try FileManager.default.removeItem(at: $0); return nil },
                                    context: { nil })
        let summarizer = Summarizer(library: library, secrets: MemoryPluginSecrets())
        queue.onExport = { [weak summarizer] id, languageName in
            summarizer?.follow(id, languageName: languageName)
        }
        queue.onMeetingChange = { [weak summarizer] id, languageName in
            summarizer?.moved(id, languageName: languageName)
        }
        queue.export(recording.id, languageName: "한국어")
        return World(library: library, queue: queue, summarizer: summarizer, weeklyFolder: weeklyFolder, designFolder: designFolder,
                     weekly: weekly, design: design, minho: minho, jisoo: jisoo, haneul: haneul, id: recording.id)
    }

    private func files(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    /// Not transcribed yet: the answer files it under the meeting with the people who came, and starts it.
    @Test func anAnswerFilesTheRecordingAndTranscribesIt() throws {
        let world = try make()
        let title = AppLanguage.korean.untitledMeeting(Date(timeIntervalSince1970: 0))
        try world.library.update(world.id) {
            $0.result = nil
            $0.hasTranscript = false
            $0.meetingID = nil
            $0.title = title
            $0.status = .queued
        }
        world.queue.hold(world.id)
        #expect(world.queue.held == world.id)
        let held = try #require(world.library.recordings.first)
        #expect((held.nextAttemptAt ?? .distantPast) > Date().addingTimeInterval(170))
        #expect(world.queue.canAnswer(held))

        try world.queue.answer(world.id, with: MeetingAnswer(meetingID: world.design.id, title: "Design", mode: .online, language: "en",
                                                             folderID: nil, attendeeIDs: [world.haneul.id], others: 3), languageName: "English")
        let recording = try #require(world.recording)
        #expect(recording.others == 3)
        #expect(recording.meetingID == world.design.id && recording.title == "Design")
        #expect(recording.attendeeIDs == [world.haneul.id])
        #expect(recording.language == "en" && recording.mode == .online && recording.modePicked == true)
        #expect(recording.status == .queued && recording.nextAttemptAt == nil && world.queue.held == nil)
    }

    @Test func withoutAnAnswerItIsTranscribedAsItIs() throws {
        let world = try make()
        try world.library.update(world.id) {
            $0.result = nil
            $0.hasTranscript = false
            $0.status = .queued
        }
        world.queue.hold(world.id)
        world.queue.letGo(world.id)
        #expect(world.recording?.nextAttemptAt == nil && world.recording?.status == .queued)
        #expect(world.recording?.meetingID == world.weekly.id)
    }

    /// Waiting on its own, it is asked about all the same, and can be answered on its page ever after.
    @Test func aWaitingRecordingIsAskedAboutAndGoesOnWaiting() throws {
        let world = try make()
        try world.library.update(world.id) {
            $0.result = nil
            $0.hasTranscript = false
            $0.status = .waiting
        }
        world.queue.hold(world.id)
        #expect(world.queue.held == world.id && world.recording?.nextAttemptAt == nil)
        world.queue.letGo(world.id)
        #expect(world.queue.held == nil && world.recording?.status == .waiting)
        #expect(try world.queue.canAnswer(#require(world.library.recordings.first)))
    }

    /// A person the user gave a second voice to keeps both when the meeting changes, and can be split again.
    @Test func bothVoicesOfAPersonSurviveAnotherMeeting() throws {
        let world = try make()
        try world.queue.relabel(world.id, speaker: 2, as: world.jisoo.id, languageName: "한국어")
        #expect(world.recording?.result?.groups.count == 2)
        try world.queue.changeMeeting(world.id, to: world.design.id, languageName: "한국어")
        #expect(world.voices == [nil, world.jisoo.id, world.jisoo.id])

        try world.queue.split(world.id, speaker: 1, languageName: "한국어")
        #expect(world.voices.compactMap { $0 } == [world.jisoo.id])
        #expect(world.recording?.result?.groups.count == 3)
    }

    @Test func movesMeetingPeopleVoicesAndFileTogether() throws {
        let world = try make()
        #expect(try files(in: world.weeklyFolder).count == 1)

        try world.queue.changeMeeting(world.id, to: world.design.id, languageName: "한국어")

        let recording = try #require(world.recording)
        #expect(recording.meetingID == world.design.id)
        #expect(recording.title == "Design")
        #expect(recording.attendeeIDs == [world.jisoo.id, world.haneul.id])
        #expect(recording.folderID == world.design.folderID)
        // 지수 was named by the user and stays; 민호 isn't in Design; the unknown voice is 하늘's.
        #expect(world.voices == [nil, world.jisoo.id, world.haneul.id])
        let path = try #require(recording.exportPath)
        #expect(URL(fileURLWithPath: path).deletingLastPathComponent().path == world.designFolder.path)
        #expect(try files(in: world.weeklyFolder).isEmpty)
        let text = try String(contentsOfFile: path, encoding: .utf8)
        #expect(text.contains("# Design") && text.contains("하늘"))
    }

    @Test func pickingTheOldMeetingPutsItAllBack() throws {
        let world = try make()
        let before = try #require(world.recording)
        try world.queue.changeMeeting(world.id, to: world.design.id, languageName: "한국어")
        try world.queue.changeMeeting(world.id, to: world.weekly.id, languageName: "한국어")

        let recording = try #require(world.recording)
        #expect(recording.meetingID == before.meetingID && recording.title == before.title)
        #expect(recording.attendeeIDs == before.attendeeIDs && recording.folderID == before.folderID)
        #expect(world.voices == [world.minho.id, world.jisoo.id, nil])
        #expect(recording.exportPath == before.exportPath)
        #expect(try files(in: world.designFolder).isEmpty)
    }

    @Test func takesHowManyOthersTheNewMeetingHas() throws {
        let world = try make()
        var design = world.design
        design.others = 2
        try world.library.update(design)
        try world.queue.changeMeeting(world.id, to: design.id, languageName: "한국어")
        #expect(world.recording?.others == 2)
        try world.queue.changeMeeting(world.id, to: nil, languageName: "한국어")
        #expect(world.recording?.others == nil)
    }

    /// Moved while it was transcribed: the voices are the new meeting's people, with its number of others.
    @Test func settlesVoicesInTheMeetingItIsInNow() throws {
        let world = try make()
        var design = world.design
        design.mode = .online
        design.attendeeIDs = [world.haneul.id]
        try world.library.update(design)
        let me = try #require(world.library.people.first { $0.isMe }).id
        let heard = MeetingResult(
            segments: (0..<3).map { Segment(start: Double($0), end: Double($0) + 1, text: "a", speaker: $0, track: $0 == 0 ? .mic : .system) },
            speakers: (0..<3).map { index in
                Speaker(index: index, personID: nil, unknownNumber: nil, embedding: (0..<4).map { $0 == index ? 1 : 0 }, talkTime: 20)
            },
            modelID: "m", embeddingModelID: "other"
        )
        try world.library.update(world.id) {
            $0.mode = .online
            $0.hasSystemTrack = true
            $0.result = heard
            $0.status = .processing
        }
        for (others, people) in [(nil, [me, nil, nil]), (0, [me, world.haneul.id, world.haneul.id])] as [(Int?, [UUID?])] {
            design.others = others
            try world.library.update(design)
            try world.library.update(world.id) { $0.meetingID = world.weekly.id }
            try world.queue.changeMeeting(world.id, to: design.id, languageName: "한국어")
            let moved = world.queue.matchMoved(heard, in: world.id, expected: [world.minho.id], named: [])
            #expect(world.queue.settleVoices(moved, of: world.id, replacing: nil).speakers.map(\.personID) == people)
        }
    }

    @Test func aTitleTheUserGaveStays() throws {
        let world = try make(title: "Kickoff")
        try world.queue.changeMeeting(world.id, to: world.design.id, languageName: "한국어")
        #expect(world.recording?.title == "Kickoff")
    }

    @Test func noMeetingKeepsTheFolderAndTheNamedPeople() throws {
        let world = try make()
        try world.queue.changeMeeting(world.id, to: nil, languageName: "한국어")

        let recording = try #require(world.recording)
        #expect(recording.meetingID == nil)
        #expect(AppLanguage.isUntitledMeeting(recording.title))
        #expect(recording.attendeeIDs == [world.jisoo.id])
        #expect(recording.folderID == world.weekly.folderID)
        #expect(try files(in: world.weeklyFolder).count == 1)
    }

    @Test func aFileEditedOutsideTactStays() throws {
        let world = try make()
        let path = try #require(world.recording?.exportPath)
        try "my own notes".write(toFile: path, atomically: true, encoding: .utf8)

        try world.queue.changeMeeting(world.id, to: world.design.id, languageName: "한국어")

        #expect(world.recording?.meetingID == world.design.id)
        #expect(world.recording?.exportPath == path)
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "my own notes")
        #expect(try files(in: world.designFolder).isEmpty)
    }

    @Test func theSummaryFileGoesWhereTheNewMeetingKeepsThem() throws {
        let world = try make()
        var design = world.design
        design.summaryRule = SummaryRule(folderID: design.folderID)
        try world.library.update(design)
        try world.library.update(world.id) {
            $0.summaryFolderID = $0.folderID
            $0.summary = MeetingSummary(text: "## Decisions\n- Ship.", pluginID: nil, pluginName: "Alli",
                                        createdAt: Date(timeIntervalSince1970: 100))
        }
        world.summarizer.export(world.id, languageName: "한국어")
        #expect(try files(in: world.weeklyFolder).count == 2)

        try world.queue.changeMeeting(world.id, to: world.design.id, languageName: "한국어")

        let summary = try #require(world.recording?.summaryPath)
        #expect(URL(fileURLWithPath: summary).deletingLastPathComponent().path == world.designFolder.path)
        #expect(try files(in: world.designFolder).count == 2)
        #expect(try files(in: world.weeklyFolder).isEmpty)
    }

    @Test func aMeetingKeptInTactTakesNoFileAway() throws {
        let world = try make()
        var design = world.design
        design.folderID = nil
        try world.library.update(design)
        let path = try #require(world.recording?.exportPath)
        try world.queue.changeMeeting(world.id, to: design.id, languageName: "한국어")
        #expect(world.recording?.folderID == world.weekly.folderID)
        #expect(try files(in: world.weeklyFolder).count == 1)
        #expect(!FileManager.default.fileExists(atPath: path))

        // Only in Tact until now: the new meeting's folder gets it.
        world.queue.save(world.id, in: nil, languageName: "한국어")
        #expect(try files(in: world.weeklyFolder).isEmpty)
        try world.queue.changeMeeting(world.id, to: world.weekly.id, languageName: "한국어")
        #expect(try files(in: world.weeklyFolder).count == 1)
    }

    @Test func notWhileRecording() throws {
        let world = try make()
        try world.library.update(world.id) { $0.status = .recording }
        try world.queue.changeMeeting(world.id, to: world.design.id, languageName: "한국어")
        #expect(world.recording?.meetingID == world.weekly.id)
    }

    @Test func voicesAreMatchedTrackByTrack() {
        let person = UUID()
        let result = MeetingResult(
            segments: [
                Segment(start: 0, end: 1, text: "a", speaker: 0, track: .mic),
                Segment(start: 1, end: 2, text: "b", speaker: 1, track: .system),
            ],
            speakers: [
                Speaker(index: 0, personID: nil, unknownNumber: 1, embedding: [1, 0], talkTime: 1),
                Speaker(index: 1, personID: nil, unknownNumber: 2, embedding: [1, 0], talkTime: 1),
            ],
            modelID: "fake",
            embeddingModelID: "fake"
        )
        let prints = [Voiceprint(personID: person, embedding: [1, 0], embeddingModelID: "fake")]
        // Heard in the room and through the speakers: the same person on both tracks.
        #expect(SpeakerRematch.rematch(result, voiceprints: prints, expected: []).speakers.map(\.personID) == [person, person])
        // Another diarizer's voices can't be compared.
        let other = [Voiceprint(personID: person, embedding: [1, 0], embeddingModelID: "other")]
        #expect(SpeakerRematch.rematch(result, voiceprints: other, expected: []).speakers.map(\.personID) == [nil, nil])
        #expect(SpeakerRematch.rematch(result, voiceprints: prints, expected: [UUID()]).speakers.map(\.personID) == [nil, nil])
    }
}
