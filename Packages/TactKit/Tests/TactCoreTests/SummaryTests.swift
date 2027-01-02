import Foundation
import Testing
import TactEngineKit
@testable import TactCore

private struct NoEngine: Engine {
    func run(_ job: EngineJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult {
        throw EngineError.crashed
    }
}

/// What a plugin was sent, and what it answers.
private final class FakePlugin: @unchecked Sendable {
    var answer: Result<String, PluginFailure> = .success("## Decisions\n- Ship on Friday.")
    var sent: [[PluginValue: String]] = []
    var keys: [[String: String]] = []

    var send: Summarizer.Send {
        { [self] _, keys, values, _ in
            sent.append(values)
            self.keys.append(keys)
            return answer
        }
    }
}

/// A plugin that tells steps when the test says so, and answers when the test lets it.
private final class SteppingPlugin: @unchecked Sendable {
    var runs: [SummaryRun] = []
    var isDone = false

    var send: Summarizer.Send {
        { [self] _, _, _, run in
            runs.append(run)
            while !isDone, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(5))
            }
            return .success("- Ship.")
        }
    }
}

@MainActor
@Suite struct SummaryTests {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    /// A library with one folder, a finished recording of two speakers, and its transcript file.
    private struct World {
        let library: Library
        let folder: URL
        let recording: Recording
        let queue: ProcessingQueue
        let summarizer: Summarizer
        var id: Recording.ID { recording.id }
    }

    private func make(plugin fake: FakePlugin = FakePlugin()) throws -> World {
        try make(send: fake.send)
    }

    private func make(send: @escaping Summarizer.Send) throws -> World {
        let library = try Library(db: AppDatabase.inMemory())
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try library.seedIfEmpty()
        try library.save(Folder(name: "Transcripts", path: folder.path, position: 0))
        let jisoo = Person(name: "지수", colorIndex: 1)
        try library.save(jisoo)
        var recording = Recording(title: "Standup", meetingID: nil, startedAt: Date(timeIntervalSince1970: 0), mode: .hybrid,
                                  language: "ko", folderID: library.folders.first?.id, attendeeIDs: [], audioDirectory: "/nowhere",
                                  hasSystemTrack: false)
        recording.duration = 18 * 60
        recording.status = .done
        recording.result = MeetingResult(
            segments: [
                Segment(start: 4, end: 6, text: "다들 들어오셨죠?", speaker: 0, track: .mic),
                Segment(start: 12, end: 14, text: "네.", speaker: 1, track: .system),
            ],
            speakers: [
                Speaker(index: 0, personID: jisoo.id, unknownNumber: nil, embedding: [], talkTime: 2),
                Speaker(index: 1, personID: nil, unknownNumber: 1, embedding: [], talkTime: 2),
            ],
            modelID: "fake",
            embeddingModelID: "fake"
        )
        try library.save(recording)
        let queue = ProcessingQueue(library: library, engine: NoEngine(), removeFile: { try FileManager.default.removeItem(at: $0); return nil },
                                    context: { nil })
        queue.export(recording.id, languageName: "한국어")
        let summarizer = Summarizer(library: library, secrets: MemoryPluginSecrets(), now: { Date(timeIntervalSince1970: 100) },
                                    removeFile: { try FileManager.default.removeItem(at: $0); return nil }, send: send)
        let first = library.folders.first?.id
        summarizer.defaultRule = { SummaryRule(folderID: first) }
        queue.onExport = { [weak summarizer] id, languageName in
            summarizer?.follow(id, languageName: languageName)
        }
        return World(library: library, folder: folder, recording: try #require(library.recording(recording.id)), queue: queue,
                     summarizer: summarizer)
    }

    private func readyPlugin(in library: Library) throws -> Plugin {
        var plugin = Plugin(name: "Alli", kind: .api, position: 0, connection: APIConnection(url: "https://backend.example.com/run"))
        plugin.isOn = true
        plugin.testedAt = Date(timeIntervalSince1970: 50)
        try library.save(plugin)
        return plugin
    }

    private func wait(until isTrue: () -> Bool) async {
        for _ in 0..<400 where !isTrue() {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    /// The file is written a moment after the summary is saved: first its files are looked for.
    private func summaryPath(of world: World, after old: String? = nil) async -> String? {
        var path: String? { world.library.recording(world.id)?.summaryPath }
        await wait { path != nil && path != old }
        return path
    }

    private func waitUntilDone(_ summarizer: Summarizer, _ id: Recording.ID) async {
        for _ in 0..<200 {
            if case .making = summarizer.states[id] {
                try? await Task.sleep(for: .milliseconds(10))
            } else {
                return
            }
        }
    }

    @Test func valuesDescribeTheMeeting() throws {
        let world = try make()
        let library = world.library, recording = world.recording
        let result = try #require(recording.result)
        let values = SummaryRenderer.values(for: recording, result: result, names: library.names, languageName: "한국어",
                                            meetingName: "Daily", terms: ["올거나이즈", "RAG"], language: .english, calendar: utc)
        #expect(values[.transcript] == "지수: 다들 들어오셨죠?\nSpeaker 1: 네.")
        #expect(values[.timedTranscript] == "[00:00:04] 지수: 다들 들어오셨죠?\n[00:00:12] Speaker 1: 네.")
        #expect(values[.title] == "Standup")
        #expect(values[.date] == "1970-01-01")
        #expect(values[.time] == "00:00~00:18")
        #expect(values[.attendees] == "지수, Speaker 1")
        #expect(values[.language] == "한국어")
        #expect(values[.meeting] == "Daily")
        #expect(values[.terms] == "올거나이즈, RAG")
        #expect(Set(values.keys) == Set(PluginValue.allCases))
    }

    @Test func fileStartsLikeTheTranscriptAndNamesNoOtherFile() throws {
        let world = try make()
        let library = world.library, recording = world.recording
        let summary = MeetingSummary(text: "\n## Decisions\n- Ship on Friday.\n\n", pluginID: nil, pluginName: "Alli",
                                     createdAt: Date(timeIntervalSince1970: 100))
        let markdown = SummaryRenderer.markdown(for: recording, summary: summary, names: library.names, languageName: "한국어",
                                                language: .korean, calendar: utc)
        #expect(markdown == """
        # Standup 요약

        1970-01-01 00:00~00:18 · 18분 · 하이브리드 · 한국어
        참여자: 지수, 참여자 1
        요약: Alli

        ## Decisions
        - Ship on Friday.

        """)
        #expect(SummaryRenderer.fileName(forTranscript: "1970-01-01 Standup.md", language: .korean) == "1970-01-01 Standup 요약.md")
        #expect(SummaryRenderer.fileName(forTranscript: "1970-01-01 Standup.md", language: .english) == "1970-01-01 Standup summary.md")
    }

    @Test func makesKeepsAndWritesASummary() async throws {
        let fake = FakePlugin()
        let world = try make(plugin: fake)
        let library = world.library, folder = world.folder, recording = world.recording, summarizer = world.summarizer
        let plugin = try readyPlugin(in: library)
        summarizer.summarize(recording.id, with: plugin, languageName: "한국어")
        #expect(summarizer.states[recording.id] == .making("Alli"))
        await waitUntilDone(summarizer, recording.id)

        #expect(summarizer.states[recording.id] == nil)
        let path = try #require(await summaryPath(of: world))
        #expect(fake.sent.count == 1)
        #expect(fake.sent.first?[.title] == "Standup")
        let done = try #require(library.recording(recording.id))
        #expect(done.summary == MeetingSummary(text: "## Decisions\n- Ship on Friday.", pluginID: plugin.id, pluginName: "Alli",
                                               createdAt: Date(timeIntervalSince1970: 100)))
        let transcript = try #require(done.exportPath)
        #expect(path == (transcript as NSString).deletingPathExtension + " summary.md")
        #expect(path.hasPrefix(folder.path))
        let file = try String(contentsOfFile: path, encoding: .utf8)
        #expect(file.hasPrefix("# Standup summary\n"))
        #expect(file.contains("Summary: Alli\n\n## Decisions\n- Ship on Friday.\n"))
        #expect(!file.contains(folder.path))
    }

    /// Looking for a file that is gone can mean reading every folder. Quitting Tact meanwhile loses no summary.
    @Test func aSummaryIsSavedBeforeItsFilesAreLookedFor() async throws {
        let world = try make()
        let library = world.library, summarizer = world.summarizer
        try FileManager.default.removeItem(atPath: try #require(world.recording.exportPath))
        let (reading, end) = AsyncStream.makeStream(of: Void.self)
        library.fileScan = FileScan(folders: Set(library.folders.map(\.url.standardizedFileURL.path)), date: Date(), files: Task {
            for await _ in reading {}
            return [:]
        })
        summarizer.summarize(world.id, with: try readyPlugin(in: library), languageName: "한국어")
        await waitUntilDone(summarizer, world.id)
        try await Task.sleep(for: .milliseconds(100))
        #expect(summarizer.states[world.id] == nil)
        #expect(library.recording(world.id)?.summary?.text == "## Decisions\n- Ship on Friday.")
        #expect(library.recording(world.id)?.summaryPath == nil)

        end.finish()
        #expect(await summaryPath(of: world) != nil)
    }

    @Test func aPluginThatIsNotReadyGetsNothing() async throws {
        let fake = FakePlugin()
        let world = try make(plugin: fake)
        let library = world.library, recording = world.recording, summarizer = world.summarizer
        var plugin = try readyPlugin(in: library)
        plugin.testedAt = nil
        summarizer.summarize(recording.id, with: plugin, languageName: "한국어")
        plugin.testedAt = Date()
        plugin.isOn = false
        summarizer.summarize(recording.id, with: plugin, languageName: "한국어")
        await waitUntilDone(summarizer, recording.id)
        #expect(fake.sent.isEmpty)
        #expect(summarizer.states[recording.id] == nil)
    }

    @Test func aFailureIsShownAndKeepsTheOldSummary() async throws {
        let fake = FakePlugin()
        let world = try make(plugin: fake)
        let library = world.library, recording = world.recording, summarizer = world.summarizer
        let plugin = try readyPlugin(in: library)
        summarizer.summarize(recording.id, with: plugin, languageName: "한국어")
        await waitUntilDone(summarizer, recording.id)
        fake.answer = .failure(.refused)
        summarizer.summarize(recording.id, with: plugin, languageName: "한국어")
        await waitUntilDone(summarizer, recording.id)
        #expect(summarizer.states[recording.id] == .failed(.refused, plugin: plugin.id))
        #expect(library.recording(recording.id)?.summary?.text == "## Decisions\n- Ship on Friday.")
        summarizer.dismiss(recording.id)
        #expect(summarizer.states[recording.id] == nil)
    }

    @Test func aSummaryShowsItsStepsUntilItIsDone() async throws {
        let plugin = SteppingPlugin()
        let world = try make(send: plugin.send)
        let id = world.id, summarizer = world.summarizer
        summarizer.summarize(id, with: try readyPlugin(in: world.library), languageName: "한국어")
        await wait { !plugin.runs.isEmpty }
        #expect(summarizer.steps.isEmpty)
        let run = try #require(plugin.runs.first)
        #expect(!run.isTest)

        // The last one told is the one shown.
        run.progress(.waiting)
        run.progress(.notes(1, total: 3))
        run.progress(.notes(2, total: 3))
        await wait { summarizer.steps[id] == .notes(2, total: 3) }
        #expect(summarizer.steps[id] == .notes(2, total: 3))
        run.progress(nil)
        await wait { summarizer.steps[id] == nil }
        #expect(summarizer.steps[id] == nil)

        run.progress(.opening)
        await wait { summarizer.steps[id] != nil }
        plugin.isDone = true
        await waitUntilDone(summarizer, id)
        #expect(summarizer.steps.isEmpty)
        run.progress(.outline)
        try await Task.sleep(for: .milliseconds(50))
        #expect(summarizer.steps.isEmpty)
    }

    @Test func aCancelledSummaryTellsNoMoreSteps() async throws {
        let plugin = SteppingPlugin()
        let world = try make(send: plugin.send)
        let id = world.id, summarizer = world.summarizer
        let ready = try readyPlugin(in: world.library)
        summarizer.summarize(id, with: ready, languageName: "한국어")
        await wait { plugin.runs.count == 1 }
        plugin.runs[0].progress(.outline)
        await wait { summarizer.steps[id] == .outline }
        #expect(summarizer.steps[id] == .outline)
        // Told, but not shown yet when it is cancelled.
        plugin.runs[0].progress(.opening)
        summarizer.cancel(id)
        #expect(summarizer.steps.isEmpty)

        summarizer.summarize(id, with: ready, languageName: "한국어")
        await wait { plugin.runs.count == 2 }
        plugin.runs[0].progress(.writing(1, total: 2))
        try await Task.sleep(for: .milliseconds(50))
        #expect(summarizer.steps.isEmpty)
        plugin.runs[1].progress(.waiting)
        await wait { summarizer.steps[id] == .waiting }
        #expect(summarizer.steps[id] == .waiting)
        plugin.isDone = true
        await waitUntilDone(summarizer, id)
        #expect(summarizer.steps.isEmpty)
    }

    @Test func aRunAsksWhetherTheMacIsFree() async throws {
        let plugin = SteppingPlugin()
        plugin.isDone = true
        let world = try make(send: plugin.send)
        world.summarizer.macIsFree = { false }
        world.summarizer.summarize(world.id, with: try readyPlugin(in: world.library), languageName: "한국어")
        await waitUntilDone(world.summarizer, world.id)
        let run = try #require(plugin.runs.first)
        #expect(await !run.macIsFree())
        world.summarizer.macIsFree = { true }
        #expect(await run.macIsFree())
    }

    @Test func madeAgainOverAnEditedFileGetsItsOwnFile() async throws {
        let fake = FakePlugin()
        let world = try make(plugin: fake)
        let library = world.library, recording = world.recording, summarizer = world.summarizer
        let plugin = try readyPlugin(in: library)
        summarizer.summarize(recording.id, with: plugin, languageName: "한국어")
        await waitUntilDone(summarizer, recording.id)
        let first = try #require(await summaryPath(of: world))
        try "my own notes".write(toFile: first, atomically: true, encoding: .utf8)

        fake.answer = .success("Second.")
        summarizer.summarize(recording.id, with: plugin, languageName: "한국어")
        await waitUntilDone(summarizer, recording.id)
        let second = try #require(await summaryPath(of: world, after: first))
        #expect(second != first)
        #expect(second.hasSuffix(" summary 2.md"))
        #expect(try String(contentsOfFile: first, encoding: .utf8) == "my own notes")
        #expect(try String(contentsOfFile: second, encoding: .utf8).contains("Second."))
    }

    @Test func summariesCanGoToAFolderOfTheirOwn() async throws {
        let world = try make()
        let library = world.library, folder = world.folder, recording = world.recording, summarizer = world.summarizer
        let shared = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let sharedFolder = Folder(name: "Shared", path: shared.path, position: 1)
        try library.save(sharedFolder)
        summarizer.defaultRule = { SummaryRule(folderID: sharedFolder.id) }
        summarizer.summarize(recording.id, with: try readyPlugin(in: library), languageName: "한국어")
        await waitUntilDone(summarizer, recording.id)
        let path = try #require(await summaryPath(of: world))
        #expect(path.hasPrefix(shared.path))
        #expect(library.recording(recording.id)?.exportPath?.hasPrefix(folder.path) == true)
    }

    @Test func aChosenFolderThatWasRemovedMeansOnlyInTact() async throws {
        let world = try make()
        let library = world.library, recording = world.recording, summarizer = world.summarizer
        summarizer.defaultRule = { SummaryRule(folderID: UUID()) }
        summarizer.summarize(recording.id, with: try readyPlugin(in: library), languageName: "한국어")
        await waitUntilDone(summarizer, recording.id)
        // Long enough for a file that shouldn't come.
        try await Task.sleep(for: .milliseconds(100))
        let done = try #require(library.recording(recording.id))
        #expect(done.summary != nil && done.summaryPath == nil && done.summaryFolderID == nil)
        #expect(summarizer.fileErrors.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: world.folder.path).count == 1)
    }

    @Test func aFolderThatIsAwayKeepsTheSummaryInTact() async throws {
        let world = try make()
        let library = world.library, recording = world.recording, summarizer = world.summarizer
        let away = Folder(name: "Away", path: "/nowhere/\(UUID().uuidString)", position: 1)
        try library.save(away)
        summarizer.defaultRule = { SummaryRule(folderID: away.id) }
        summarizer.summarize(recording.id, with: try readyPlugin(in: library), languageName: "한국어")
        await waitUntilDone(summarizer, recording.id)
        await wait { summarizer.fileErrors[recording.id] != nil }
        #expect(library.recording(recording.id)?.summary != nil)
        #expect(library.recording(recording.id)?.summaryPath == nil)
        #expect(summarizer.fileErrors[recording.id] != nil)
    }

    @Test func theFileFollowsANewTitleAndGoesWithTheRecording() async throws {
        let world = try make()
        let library = world.library, recording = world.recording, queue = world.queue, summarizer = world.summarizer
        summarizer.summarize(recording.id, with: try readyPlugin(in: library), languageName: "한국어")
        await waitUntilDone(summarizer, recording.id)
        let old = try #require(await summaryPath(of: world))

        #expect(try queue.rename(recording.id, to: "Design review", languageName: "한국어"))
        let renamed = try #require(library.recording(recording.id))
        let new = try #require(renamed.summaryPath)
        #expect(new == ((renamed.exportPath ?? "") as NSString).deletingPathExtension + " summary.md")
        #expect(new.hasSuffix(" Design review summary.md"))
        #expect(!FileManager.default.fileExists(atPath: old))
        #expect(try String(contentsOfFile: new, encoding: .utf8).hasPrefix("# Design review summary\n"))

        try queue.delete(recording.id)
        #expect(!FileManager.default.fileExists(atPath: new))
    }
}

@Suite struct SummaryBlockTests {
    @Test func readsTitlesListsAndPlainLines() {
        let blocks = SummaryBlock.parse("""

        # 주간 회의
        ## 결정 ##

        ① 일정은 다음 주에 공유한다.
        - **지수** 초안 공유
          * 금요일까지
        1. 첫째
        2) 둘째
        ---
        2026. 12. 11 회의
        -5도였다

        """)
        #expect(blocks == [
            .heading(1, "주간 회의"),
            .heading(2, "결정"),
            .gap,
            .text("① 일정은 다음 주에 공유한다."),
            .item(marker: "•", depth: 0, text: "**지수** 초안 공유"),
            .item(marker: "•", depth: 1, text: "금요일까지"),
            .item(marker: "1.", depth: 0, text: "첫째"),
            .item(marker: "2.", depth: 0, text: "둘째"),
            .gap,
            .text("2026. 12. 11 회의"),
            .text("-5도였다"),
        ])
    }

    @Test func keepsWhatItDoesNotKnow() {
        #expect(SummaryBlock.parse("#해시태그\n```\ncode\n```\n| a | b |") == [.text("#해시태그"), .text("code"), .text("| a | b |")])
        #expect(SummaryBlock.parse("\n\n").isEmpty)
        #expect(SummaryBlock.parse("한 줄") == [.text("한 줄")])
    }
}

@Suite struct SentValuesTests {
    @Test func namesWhatLeavesTheMacAndWhereTo() {
        var connection = APIConnection(url: " https://Backend.Example.com/webapi/apps/x/run ",
                                       text: "{{title}}\n{{attendees}} {{title}}\n{{transcript}} {{nothing}}",
                                       body: "{ \"inputs\": { \"input\": {{text}} }, \"lang\": {{language}} }")
        #expect(connection.sentValues == [.title, .attendees, .transcript, .language])
        #expect(connection.host == "backend.example.com")

        // Values in a text the JSON doesn't use are not sent.
        connection.body = "{ \"when\": {{date}} }"
        #expect(connection.sentValues == [.date])
        connection.url = "not an address"
        #expect(connection.host == nil)
    }

    @Test func koreanObjectMarkerFollowsTheLastSyllable() {
        #expect(AppLanguage.objectMarker(after: "제목, 날짜") == "를")
        #expect(AppLanguage.objectMarker(after: "날짜, 대화 내용") == "을")
        #expect(AppLanguage.objectMarker(after: "대화 내용 (시간 포함)") == "을")
        #expect(AppLanguage.objectMarker(after: "참여자") == "를")
    }

    @Test func theDirectionMarkerFollowsTheLastSound() {
        for name in ["Anthropic", "backend.example.com", "example.net", "example.app", "팀"] {
            #expect(AppLanguage.directionMarker(after: name) == "으로")
        }
        for name in ["OpenAI", "localhost", "example.co.kr", "메일", "회사", "example.ai"] {
            #expect(AppLanguage.directionMarker(after: name) == "로")
        }
    }
}
