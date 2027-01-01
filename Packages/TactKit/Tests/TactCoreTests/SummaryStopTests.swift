import Foundation
import GRDB
import Testing
import TactEngineKit
@testable import TactCore

/// Plugins that answer once the test lets them.
@MainActor
private final class HeldPlugins {
    var answer: Result<String, PluginFailure>?
    var asked: [Plugin.ID] = []
    var runs: [SummaryRun] = []
    /// What the app was told went wrong.
    var failures: [PluginFailure] = []

    var send: Summarizer.Send {
        { [self] plugin, _, _, run in await reply(plugin.id, run) }
    }

    private func reply(_ plugin: Plugin.ID, _ run: SummaryRun) async -> Result<String, PluginFailure> {
        asked.append(plugin)
        runs.append(run)
        while answer == nil, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(5))
        }
        return answer ?? .failure(.network(""))
    }
}

/// What becomes of summaries that were asked for when something else changes, or the disk is full.
@MainActor
@Suite struct SummaryStopTests {
    @MainActor
    private struct World {
        let db: DatabaseQueue
        let library: Library
        let summarizer: Summarizer
        let plugins: HeldPlugins
        let id: Recording.ID

        var isMaking: Bool { states(.making("Alli")) }
        var isWaiting: Bool { library.recording(id)?.summaryWaiting == true }
        var isAwake: Bool { summarizer.activity != nil }

        func states(_ state: Summarizer.State?) -> Bool { summarizer.states[id] == state }
    }

    /// A finished recording that Tact titled itself, and a library with no plugin yet.
    private func make(_ rule: SummaryRule = SummaryRule()) throws -> World {
        let db = try AppDatabase.inMemory()
        let library = Library(db: db)
        let id = try addRecording(to: library)
        let plugins = HeldPlugins()
        let summarizer = Summarizer(library: library, secrets: MemoryPluginSecrets(), send: plugins.send)
        summarizer.defaultRule = { rule }
        summarizer.onFailure = { _, _, failure in plugins.failures.append(failure) }
        return World(db: db, library: library, summarizer: summarizer, plugins: plugins, id: id)
    }

    private func addRecording(to library: Library) throws -> Recording.ID {
        var recording = Recording(title: "12월 11일 오전 회의", meetingID: nil, startedAt: Date(timeIntervalSince1970: 0), mode: .inPerson,
                                  language: "ko", folderID: nil, attendeeIDs: [], audioDirectory: "/tmp", hasSystemTrack: false)
        recording.status = .done
        recording.result = MeetingResult(
            segments: [Segment(start: 4, end: 6, text: "다들 들어오셨죠?", speaker: 0, track: .mic)],
            speakers: [Speaker(index: 0, personID: nil, unknownNumber: 1, embedding: [], talkTime: 2)],
            modelID: "fake",
            embeddingModelID: "fake"
        )
        try library.save(recording)
        return recording.id
    }

    private func addPlugin(_ name: String = "Alli", to library: Library) throws -> Plugin {
        var plugin = Plugin(name: name, kind: .api, position: library.plugins.count, connection: APIConnection(url: "https://example.com/run"))
        plugin.isOn = true
        plugin.testedAt = Date(timeIntervalSince1970: 50)
        try library.save(plugin)
        return plugin
    }

    /// Changes a plugin and tells the summarizer, as the Plugins page does.
    @discardableResult
    private func change(_ plugin: Plugin, in world: World, _ edit: (inout Plugin) -> Void) throws -> Plugin {
        var changed = plugin
        edit(&changed)
        try world.library.update(changed)
        world.summarizer.pluginChanged(from: plugin)
        return changed
    }

    private func wait(until isTrue: () -> Bool) async {
        for _ in 0..<400 where !isTrue() {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    // MARK: No network

    @Test func onlyASummaryNobodyIsInFrontOfWaitsForTheNetwork() async throws {
        let world = try make(SummaryRule(auto: .immediately))
        let plugin = try addPlugin(to: world.library)
        world.summarizer.transcribed(world.id)
        await wait { world.plugins.runs.count == 1 }
        #expect(world.plugins.runs.last?.waitsForNetwork == true)
        world.summarizer.cancel(world.id)
        world.summarizer.summarize(world.id, with: plugin, languageName: "Korean")
        await wait { world.plugins.runs.count == 2 }
        #expect(world.plugins.runs.last?.waitsForNetwork == false)
        world.summarizer.cancel(world.id)
    }

    // MARK: The disk is full, or the note is gone

    @Test func aSummaryThatCannotBeSavedIsAFailureAndStillWanted() async throws {
        let world = try make(SummaryRule(auto: .immediately))
        let plugin = try addPlugin(to: world.library)
        world.summarizer.transcribed(world.id)
        await wait { world.plugins.asked.count == 1 }
        try await world.db.write { db in
            try db.execute(sql: """
                CREATE TRIGGER noRoom BEFORE UPDATE ON recording BEGIN SELECT RAISE(ABORT, 'database or disk is full'); END
                """)
        }
        world.plugins.answer = .success("- Ship on Friday.")
        await wait { !world.isMaking }
        #expect(world.states(.failed(.notSaved, plugin: plugin.id)))
        #expect(world.plugins.failures == [.notSaved])
        #expect(world.library.recording(world.id)?.summary == nil)
        #expect(world.isWaiting)

        try await world.db.write { try $0.execute(sql: "DROP TRIGGER noRoom") }
        world.summarizer.checkWaiting()
        await wait { world.library.recording(world.id)?.summary != nil }
        #expect(world.library.recording(world.id)?.summary?.text == "- Ship on Friday.")
        #expect(world.states(nil))
        #expect(!world.isWaiting)
    }

    @Test(arguments: [.success("- Ship."), .failure(.refused)] as [Result<String, PluginFailure>])
    func nothingIsSaidAboutANoteThatIsGone(_ answer: Result<String, PluginFailure>) async throws {
        let world = try make()
        let plugin = try addPlugin(to: world.library)
        world.summarizer.summarize(world.id, with: plugin, languageName: "한국어")
        try world.library.delete(try #require(world.library.recording(world.id)))
        world.plugins.answer = answer
        await wait { !world.isMaking }
        #expect(world.states(nil))
        #expect(world.plugins.failures.isEmpty)
    }

    // MARK: A plugin is changed

    @Test func switchingAPluginOffStopsWhatWasAskedOfItAndNothingElse() async throws {
        let world = try make(SummaryRule(auto: .immediately))
        let alli = try addPlugin(to: world.library)
        let other = try addPlugin("Other", to: world.library)
        let second = try addRecording(to: world.library)
        world.summarizer.transcribed(world.id)
        world.summarizer.summarize(second, with: other, languageName: "한국어")
        #expect(world.isMaking)
        #expect(world.isWaiting)

        try change(alli, in: world) { $0.isOn = false }
        #expect(world.states(nil))
        #expect(!world.isWaiting)
        #expect(world.summarizer.states[second] == .making("Other"))
        world.summarizer.cancel(second)
    }

    @Test func aPluginThatHasToPassItsTestAgainStopsWhatWasAskedOfIt() throws {
        let world = try make()
        let plugin = try addPlugin(to: world.library)
        world.summarizer.summarize(world.id, with: plugin, languageName: "한국어")
        try change(plugin, in: world) { $0.testedAt = nil }
        #expect(world.states(nil))
    }

    @Test func deletingAPluginStopsWhatWasAskedOfIt() throws {
        let world = try make()
        let plugin = try addPlugin(to: world.library)
        world.summarizer.summarize(world.id, with: plugin, languageName: "한국어")
        try world.library.delete(plugin)
        world.summarizer.pluginChanged(from: plugin)
        #expect(world.states(nil))
    }

    @Test func aNewNameOrTextStopsNothing() async throws {
        let world = try make()
        let plugin = try addPlugin(to: world.library)
        world.summarizer.summarize(world.id, with: plugin, languageName: "한국어")
        try change(plugin, in: world) {
            $0.name = "Minutes"
            $0.text = "{{transcript}}"
        }
        #expect(world.isMaking)
        world.plugins.answer = .success("- Ship.")
        await wait { !world.isMaking }
        #expect(world.library.recording(world.id)?.summary?.text == "- Ship.")
    }

    @Test func switchingPluginsOffStopsWhatWasAskedFor() throws {
        let world = try make(SummaryRule(auto: .immediately))
        _ = try addPlugin(to: world.library)
        world.summarizer.transcribed(world.id)
        #expect(world.isMaking)
        world.summarizer.stopAllWaiting()
        #expect(world.states(nil))
        #expect(!world.isWaiting)
    }

    // MARK: What waits for a title

    @Test func aPluginSwitchedOnAgainGetsNoOldMeetings() throws {
        let world = try make(SummaryRule(auto: .whenReady, wait: .title))
        let plugin = try addPlugin(to: world.library)
        world.summarizer.transcribed(world.id)
        #expect(world.isWaiting)
        let off = try change(plugin, in: world) { $0.isOn = false }
        #expect(!world.isWaiting)

        try world.library.update(world.id) { $0.title = "주간 데이터 회의" }
        try change(off, in: world) { $0.isOn = true }
        #expect(world.states(nil))
    }

    @Test func aPluginThatPassesItsTestAgainIsAskedForWhatWaits() async throws {
        let world = try make(SummaryRule(auto: .whenReady, wait: .title))
        let plugin = try addPlugin(to: world.library)
        world.summarizer.transcribed(world.id)
        let untested = try change(plugin, in: world) { $0.testedAt = nil }
        try world.library.update(world.id) { $0.title = "주간 데이터 회의" }
        world.summarizer.check(world.id)
        #expect(world.isWaiting)
        #expect(world.states(nil))

        world.plugins.answer = .success("- Ship.")
        try change(untested, in: world) { $0.testedAt = Date() }
        #expect(world.isMaking)
        await wait { !world.isMaking }
        #expect(world.library.recording(world.id)?.summary?.text == "- Ship.")
    }

    @Test func deletingAMeetingsOwnPluginNeverSendsItToAnother() throws {
        let world = try make()
        _ = try addPlugin(to: world.library)
        let own = try addPlugin("Private", to: world.library)
        var meeting = Meeting(name: "1:1", colorIndex: 0, mode: .inPerson, language: "ko", folderID: nil, position: 0)
        meeting.summaryRule = SummaryRule(auto: .whenReady, wait: .title, pluginID: own.id)
        try world.library.save(meeting)
        try world.library.update(world.id) { $0.meetingID = meeting.id }
        world.summarizer.transcribed(world.id)
        let untested = try change(own, in: world) { $0.testedAt = nil }
        try world.library.update(world.id) { $0.title = "면담" }
        #expect(world.isWaiting)

        try world.library.delete(untested)
        world.summarizer.pluginChanged(from: untested)
        #expect(!world.isWaiting)
        #expect(world.states(nil))
    }

    // MARK: Sleep

    @Test func theMacStaysAwakeWhileASummaryIsMadeNotWhileItWaits() async throws {
        let world = try make()
        let plugin = try addPlugin(to: world.library)
        #expect(!world.isAwake)
        world.summarizer.summarize(world.id, with: plugin, languageName: "한국어")
        #expect(world.isAwake)
        await wait { !world.plugins.runs.isEmpty }
        let run = try #require(world.plugins.runs.first)

        run.progress(.waiting)
        await wait { !world.isAwake }
        #expect(!world.isAwake)
        run.progress(.notes(1, total: 2))
        await wait { world.isAwake }
        #expect(world.isAwake)
        world.plugins.answer = .success("- Ship.")
        await wait { !world.isMaking }
        #expect(!world.isAwake)
    }
}
