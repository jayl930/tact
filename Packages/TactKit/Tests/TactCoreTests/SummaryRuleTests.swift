import Foundation
import Testing
import TactEngineKit
@testable import TactCore

/// Hears one voice it doesn't know.
private struct OneVoiceEngine: Engine {
    func run(_ job: EngineJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult {
        .meeting(MeetingResult(
            segments: [Segment(start: 0, end: 1, text: "hello", speaker: 0, track: .mic)],
            speakers: [Speaker(index: 0, personID: nil, unknownNumber: 1, embedding: [], talkTime: 1)],
            modelID: "fake",
            embeddingModelID: "fake"
        ))
    }
}

/// Counts what plugins were sent, and answers with a summary or a failure.
private final class Asked: @unchecked Sendable {
    var answer: Result<String, PluginFailure> = .success("- Ship on Friday.")
    var urls: [String] = []

    var send: Summarizer.Send {
        { [self] plugin, _, _, _ in
            urls.append(plugin.connection.url)
            return answer
        }
    }
}

@Suite struct SummaryRuleTests {
    @Test func aTitleTactGaveIsKnownByItsShape() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Seoul"))
        for hour in [9, 12, 18] {
            let start = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: hour)))
            for language in AppLanguage.allCases {
                #expect(AppLanguage.isUntitledMeeting(language.untitledMeeting(start, calendar: calendar)))
            }
        }
        for title in ["Standup", "주간 데이터 회의", "12월 11일 오전 회의 2", "Our 11 Dec morning meeting", ""] {
            #expect(!AppLanguage.isUntitledMeeting(title))
        }
    }

    @Test func needsAreWhatTheRuleWaitsForAndTheRecordingLacks() {
        let jisoo = UUID()
        var recording = Recording(title: "12월 11일 오전 회의", meetingID: nil, startedAt: Date(timeIntervalSince1970: 0), mode: .inPerson,
                                  language: "ko", folderID: nil, attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: false)
        recording.result = MeetingResult(
            segments: [],
            speakers: [
                Speaker(index: 0, personID: jisoo, unknownNumber: nil, embedding: [], talkTime: 2),
                Speaker(index: 1, personID: nil, unknownNumber: 1, embedding: [], talkTime: 2),
                // Their person was deleted since.
                Speaker(index: 2, personID: UUID(), unknownNumber: nil, embedding: [], talkTime: 2),
            ],
            modelID: "fake",
            embeddingModelID: "fake"
        )
        let names = [jisoo: "지수"]
        #expect(SummaryNeed.needs(of: recording, wait: .titleAndNames, names: names) == [.title, .names(2)])
        #expect(SummaryNeed.needs(of: recording, wait: .names, names: names) == [.names(2)])
        #expect(SummaryNeed.needs(of: recording, wait: .title, names: names) == [.title])

        recording.title = "주간 데이터 회의"
        recording.result?.speakers[1].personID = jisoo
        recording.result?.speakers[2].personID = jisoo
        #expect(SummaryNeed.needs(of: recording, wait: .titleAndNames, names: names).isEmpty)
    }

    @Test func aRuleSavedByAnotherVersionStillReads() throws {
        let folder = UUID()
        let rule = SummaryRule(auto: .whenReady, wait: .names, pluginID: UUID(), folderID: folder)
        #expect(try JSONDecoder().decode(SummaryRule.self, from: JSONEncoder().encode(rule)) == rule)

        let partial = try JSONDecoder().decode(SummaryRule.self, from: Data(#"{"auto":"immediately"}"#.utf8))
        #expect(partial == SummaryRule(auto: .immediately))
        // A way to ask that this version doesn't know never asks by itself.
        let unknown = try JSONDecoder().decode(SummaryRule.self, from: Data(#"{"auto":"hourly","place":"somewhere"}"#.utf8))
        #expect(unknown == SummaryRule())
    }

    @MainActor @Test func aMeetingKeepsItsRule() throws {
        let library = try Library(db: AppDatabase.inMemory())
        var meeting = Meeting(name: "Weekly", colorIndex: 0, mode: .inPerson, language: "ko", folderID: nil, position: 0)
        try library.save(meeting)
        #expect(library.meetings.first?.summaryRule == nil)
        meeting.summaryRule = SummaryRule(auto: .whenReady, wait: .title, folderID: UUID())
        try library.update(meeting)
        #expect(library.meetings.first?.summaryRule == meeting.summaryRule)
    }
}

@MainActor
@Suite struct AutoSummaryTests {
    private struct World {
        let library: Library
        let queue: ProcessingQueue
        let summarizer: Summarizer
        let asked: Asked
        let id: Recording.ID
    }

    /// A finished recording Tact titled itself, with one voice it knows and one it doesn't, and one
    /// plugin that is ready. Summaries are made by hand unless the test says otherwise.
    private func make(meeting: Meeting? = nil) throws -> World {
        let library = try Library(db: AppDatabase.inMemory())
        try library.seedIfEmpty()
        let jisoo = Person(name: "지수", colorIndex: 1)
        try library.save(jisoo)
        if let meeting {
            try library.save(meeting)
        }
        try ready("Alli", in: library)
        var recording = Recording(title: "12월 11일 오전 회의", meetingID: meeting?.id, startedAt: Date(timeIntervalSince1970: 0),
                                  mode: .inPerson, language: "ko", folderID: nil, attendeeIDs: [], audioDirectory: "/nowhere",
                                  hasSystemTrack: false)
        recording.status = .done
        recording.result = MeetingResult(
            segments: [Segment(start: 4, end: 6, text: "다들 들어오셨죠?", speaker: 0, track: .mic)],
            speakers: [
                Speaker(index: 0, personID: jisoo.id, unknownNumber: nil, embedding: [], talkTime: 2),
                Speaker(index: 1, personID: nil, unknownNumber: 1, embedding: [], talkTime: 2),
            ],
            modelID: "fake",
            embeddingModelID: "fake"
        )
        try library.save(recording)
        let queue = ProcessingQueue(library: library, engine: OneVoiceEngine()) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        let asked = Asked()
        let summarizer = Summarizer(library: library, secrets: MemoryPluginSecrets(), send: asked.send)
        queue.onChange = { [weak summarizer] id, first in
            if first {
                summarizer?.transcribed(id)
            } else {
                summarizer?.check(id)
            }
        }
        return World(library: library, queue: queue, summarizer: summarizer, asked: asked, id: recording.id)
    }

    @discardableResult
    private func ready(_ name: String, in library: Library, isOn: Bool = true) throws -> Plugin {
        var plugin = Plugin(name: name, kind: .api, position: library.plugins.count,
                            connection: APIConnection(url: "https://\(name.lowercased()).example.com/run"))
        plugin.isOn = isOn
        plugin.testedAt = Date(timeIntervalSince1970: 50)
        try library.save(plugin)
        return plugin
    }

    private func settle(_ world: World) async {
        for _ in 0..<200 {
            if case .making = world.summarizer.states[world.id] {
                try? await Task.sleep(for: .milliseconds(10))
            } else {
                return
            }
        }
    }

    private func waiting(_ world: World) -> Bool {
        world.library.recording(world.id)?.summaryWaiting == true
    }

    @Test func byHandMeansNothingIsAskedByItself() async throws {
        let world = try make()
        world.summarizer.transcribed(world.id)
        await settle(world)
        #expect(world.asked.urls.isEmpty)
        #expect(!waiting(world))
    }

    @Test func rightAwayAsksOnceAndNeverAgain() async throws {
        let world = try make()
        world.summarizer.defaultRule = { SummaryRule(auto: .immediately) }
        world.summarizer.transcribed(world.id)
        await settle(world)
        #expect(world.asked.urls == ["https://alli.example.com/run"])
        #expect(world.library.recording(world.id)?.summary?.pluginName == "Alli")
        #expect(!waiting(world))

        world.summarizer.transcribed(world.id)
        world.summarizer.checkWaiting()
        await settle(world)
        #expect(world.asked.urls.count == 1)
    }

    @Test func aSilentRecordingIsNeverSentByItself() async throws {
        let world = try make()
        world.summarizer.defaultRule = { SummaryRule(auto: .immediately) }
        var silent = try #require(world.library.recording(world.id)?.result)
        silent.segments = [Segment(start: 0, end: 1, text: "  ", speaker: 0, track: .mic)]
        try world.library.update(world.id) { $0.result = silent }
        world.summarizer.transcribed(world.id)
        await settle(world)
        #expect(world.asked.urls.isEmpty)
        #expect(!waiting(world))
    }

    @Test func whenReadyWaitsForTheTitleAndTheNames() async throws {
        let world = try make()
        world.summarizer.defaultRule = { SummaryRule(auto: .whenReady) }
        world.summarizer.transcribed(world.id)
        #expect(waiting(world))
        #expect(world.summarizer.needs(of: try #require(world.library.recording(world.id))) == [.title, .names(1)])

        try world.queue.rename(world.id, to: "주간 데이터 회의", languageName: "한국어")
        await settle(world)
        #expect(world.asked.urls.isEmpty)
        #expect(waiting(world))

        let minho = Person(name: "민호", colorIndex: 2)
        try world.library.save(minho)
        try world.queue.relabel(world.id, speaker: 1, as: minho.id, languageName: "한국어")
        await settle(world)
        #expect(world.asked.urls.count == 1)
        #expect(world.library.recording(world.id)?.summary != nil)
        #expect(!waiting(world))
    }

    @Test func aChangedRuleIsLookedAtAgain() async throws {
        var rule = SummaryRule(auto: .whenReady, wait: .titleAndNames)
        var meeting = Meeting(name: "Weekly", colorIndex: 0, mode: .inPerson, language: "ko", folderID: nil, position: 0)
        meeting.summaryRule = rule
        let world = try make(meeting: meeting)
        try world.library.update(world.id) { $0.title = "Weekly" }
        world.summarizer.transcribed(world.id)
        #expect(waiting(world))

        rule.wait = .title
        meeting.summaryRule = rule
        try world.library.update(meeting)
        world.summarizer.checkWaiting()
        await settle(world)
        #expect(world.asked.urls.count == 1)
    }

    @Test func turningARuleBackToByHandEndsTheWait() async throws {
        var meeting = Meeting(name: "Weekly", colorIndex: 0, mode: .inPerson, language: "ko", folderID: nil, position: 0)
        meeting.summaryRule = SummaryRule(auto: .whenReady)
        let world = try make(meeting: meeting)
        world.summarizer.transcribed(world.id)
        #expect(waiting(world))

        meeting.summaryRule = SummaryRule()
        try world.library.update(meeting)
        world.summarizer.checkWaiting()
        #expect(!waiting(world))
        #expect(world.asked.urls.isEmpty)
    }

    @Test func aMeetingsRuleAndPluginWinOverSettings() async throws {
        var meeting = Meeting(name: "Weekly", colorIndex: 0, mode: .inPerson, language: "ko", folderID: nil, position: 0)
        let world = try make()
        let other = try ready("Other", in: world.library)
        meeting.summaryRule = SummaryRule(auto: .immediately, pluginID: other.id)
        try world.library.save(meeting)
        try world.library.update(world.id) { $0.meetingID = meeting.id }
        world.summarizer.transcribed(world.id)
        await settle(world)
        #expect(world.asked.urls == ["https://other.example.com/run"])
    }

    @Test func aMeetingsPluginThatIsOffIsNotReplacedByAnother() async throws {
        var meeting = Meeting(name: "Weekly", colorIndex: 0, mode: .inPerson, language: "ko", folderID: nil, position: 0)
        let world = try make()
        let off = try ready("Private", in: world.library, isOn: false)
        meeting.summaryRule = SummaryRule(auto: .immediately, pluginID: off.id)
        try world.library.save(meeting)
        try world.library.update(world.id) { $0.meetingID = meeting.id }
        world.summarizer.transcribed(world.id)
        await settle(world)
        #expect(world.asked.urls.isEmpty)
        #expect(!waiting(world))
        #expect(world.summarizer.plugin(for: try #require(world.library.recording(world.id))) == nil)
    }

    @Test func withPluginsOffNothingStartsToWait() async throws {
        let world = try make()
        world.summarizer.defaultRule = { SummaryRule(auto: .immediately) }
        world.summarizer.isEnabled = { false }
        world.summarizer.transcribed(world.id)
        await settle(world)
        #expect(world.asked.urls.isEmpty)
        #expect(!waiting(world))
    }

    @Test func switchingPluginsOffEndsEveryWait() throws {
        let world = try make()
        world.summarizer.defaultRule = { SummaryRule(auto: .whenReady) }
        world.summarizer.transcribed(world.id)
        #expect(waiting(world))
        world.summarizer.stopAllWaiting()
        #expect(!waiting(world))
    }

    @Test func askingByHandEndsTheWait() async throws {
        let world = try make()
        world.summarizer.defaultRule = { SummaryRule(auto: .whenReady) }
        world.summarizer.transcribed(world.id)
        #expect(waiting(world))
        world.summarizer.summarize(world.id, with: try #require(world.library.plugins.first), languageName: "한국어")
        #expect(!waiting(world))
        await settle(world)
        #expect(world.asked.urls.count == 1)
    }

    @Test func aFailureIsNotAskedAgainByItself() async throws {
        let world = try make()
        world.asked.answer = .failure(.refused)
        world.summarizer.defaultRule = { SummaryRule(auto: .immediately) }
        world.summarizer.transcribed(world.id)
        await settle(world)
        #expect(world.asked.urls.count == 1)
        #expect(!waiting(world))
        world.summarizer.checkWaiting()
        await settle(world)
        #expect(world.asked.urls.count == 1)
    }

    @Test func whatTheRuleAskedForWaitsUntilItIsAnswered() async throws {
        let world = try make()
        world.summarizer.defaultRule = { SummaryRule(auto: .immediately) }
        world.summarizer.transcribed(world.id)
        #expect(world.summarizer.states[world.id] == .making("Alli"))
        #expect(waiting(world))

        // Looked at again meanwhile, also for a new meeting, it isn't sent a second time.
        world.summarizer.checkWaiting()
        world.summarizer.moved(world.id, languageName: "한국어")
        await settle(world)
        #expect(world.asked.urls.count == 1)
        #expect(world.library.recording(world.id)?.summary != nil)
        #expect(!waiting(world))
    }

    @Test func aSummaryLostByQuittingIsAskedForAgainAtLaunch() async throws {
        let world = try make()
        // Tact as it was before it quit: its plugin never got to answer.
        let before = Summarizer(library: world.library, secrets: MemoryPluginSecrets(), send: { _, _, _, _ in
            try? await Task.sleep(for: .seconds(60))
            return .failure(.refused)
        })
        before.defaultRule = { SummaryRule(auto: .immediately) }
        before.transcribed(world.id)
        #expect(before.states[world.id] == .making("Alli"))

        world.summarizer.defaultRule = { SummaryRule(auto: .immediately) }
        world.summarizer.checkWaiting()
        await settle(world)
        #expect(world.asked.urls.count == 1)
        #expect(world.library.recording(world.id)?.summary != nil)
        #expect(!waiting(world))
        before.cancel(world.id)
    }

    @Test func cancellingEndsTheWait() throws {
        let world = try make()
        world.summarizer.defaultRule = { SummaryRule(auto: .immediately) }
        world.summarizer.transcribed(world.id)
        #expect(waiting(world))
        world.summarizer.cancel(world.id)
        #expect(!waiting(world))
        world.summarizer.checkWaiting()
        #expect(world.summarizer.states[world.id] == nil)
    }

    @Test func aFailureEndsTheWaitBeforeItIsTold() async throws {
        let world = try make()
        world.asked.answer = .failure(.refused)
        world.summarizer.defaultRule = { SummaryRule(auto: .immediately) }
        world.summarizer.onFailure = { [library = world.library] id, _, _ in
            #expect(library.recording(id)?.summaryWaiting == nil)
        }
        world.summarizer.transcribed(world.id)
        #expect(waiting(world))
        await settle(world)
        let plugin = try #require(world.library.plugins.first)
        #expect(world.summarizer.states[world.id] == .failed(.refused, plugin: plugin.id))
        #expect(!waiting(world))
    }

    @Test func askedForByHandItNeverWaits() async throws {
        let world = try make()
        world.summarizer.summarize(world.id, with: try #require(world.library.plugins.first), languageName: "한국어")
        #expect(world.summarizer.states[world.id] == .making("Alli"))
        #expect(!waiting(world))
        await settle(world)
        #expect(world.library.recording(world.id)?.summary != nil)
        #expect(!waiting(world))
    }

    @Test func theQueueTellsAFirstTranscriptFromAChangedOne() async throws {
        let world = try make()
        var fresh = Recording(title: "New", meetingID: nil, startedAt: Date(timeIntervalSince1970: 1000), mode: .inPerson, language: "ko",
                              folderID: nil, attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: false)
        fresh.status = .queued
        try world.library.save(fresh)
        world.summarizer.defaultRule = { SummaryRule(auto: .whenReady, wait: .names) }
        world.queue.kick()
        for _ in 0..<200 where world.library.recording(fresh.id)?.status != .done {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(world.library.recording(fresh.id)?.summaryWaiting == true)

        // Transcribed again, it is not asked about a second time.
        world.summarizer.stopWaiting(fresh.id)
        try world.queue.transcribeNow(fresh.id)
        for _ in 0..<200 where world.library.recording(fresh.id)?.status != .done {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(world.library.recording(fresh.id)?.summaryWaiting != true)
    }
}
