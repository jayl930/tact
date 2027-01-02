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
        var summary: String? { library.recording(id)?.summary?.text }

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
                                  language: "ko", folderID: nil, attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: false)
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
        // Still no room: it is kept, and nothing more is told.
        world.summarizer.checkWaiting()
        #expect(world.states(.failed(.notSaved, plugin: plugin.id)))
        #expect(world.plugins.failures.count == 1)

        try await world.db.write { try $0.execute(sql: "DROP TRIGGER noRoom") }
        world.summarizer.checkWaiting()
        #expect(world.summary == "- Ship on Friday.")
        #expect(world.states(nil))
        #expect(!world.isWaiting)
        #expect(world.summarizer.unsaved.isEmpty)
        // It was made once, and is paid for once.
        #expect(world.plugins.asked.count == 1)
    }

    /// A summary asked for by hand that came while the disk was full, and is kept.
    private func makeUnsaved() async throws -> (world: World, plugin: Plugin) {
        let world = try make()
        let plugin = try addPlugin(to: world.library)
        world.summarizer.summarize(world.id, with: plugin, languageName: "한국어")
        await wait { world.plugins.asked.count == 1 }
        try await world.db.write { db in
            try db.execute(sql: """
                CREATE TRIGGER noRoom BEFORE UPDATE ON recording BEGIN SELECT RAISE(ABORT, 'database or disk is full'); END
                """)
        }
        world.plugins.answer = .success("- Ship.")
        await wait { !world.isMaking }
        #expect(world.states(.failed(.notSaved, plugin: plugin.id)))
        return (world, plugin)
    }

    private func makeRoom(in world: World) async throws {
        try await world.db.write { try $0.execute(sql: "DROP TRIGGER noRoom") }
    }

    @Test func tryingAgainSavesTheAnswerThatIsThere() async throws {
        let (world, plugin) = try await makeUnsaved()
        world.summarizer.summarize(world.id, with: plugin, languageName: "한국어")
        #expect(world.states(.failed(.notSaved, plugin: plugin.id)))
        try await makeRoom(in: world)
        world.summarizer.summarize(world.id, with: plugin, languageName: "한국어")
        #expect(world.summary == "- Ship.")
        #expect(world.states(nil))
        #expect(world.plugins.asked.count == 1)

        // That one is saved, so asking again is asking for another.
        world.summarizer.summarize(world.id, with: plugin, languageName: "한국어")
        await wait { world.plugins.asked.count == 2 }
        #expect(world.plugins.asked.count == 2)
    }

    /// It was changed for another summary than the one that is kept.
    @Test func tryingAgainAfterAChangeAsksThePluginAsItIsNow() async throws {
        let edits: [(inout Plugin) -> Void] = [{ $0.text = "In one line: {{transcript}}" }, { $0.connection.url = "https://example.org/run" }]
        for edit in edits {
            let (world, plugin) = try await makeUnsaved()
            try await makeRoom(in: world)
            let changed = try change(plugin, in: world, edit)
            world.plugins.answer = .success("- Anew.")
            world.summarizer.summarize(world.id, with: changed, languageName: "한국어")
            await world.summarizer.running[world.id]?.value
            #expect(world.plugins.asked.count == 2)
            #expect(world.summary == "- Anew.")
        }
    }

    @Test func aNewNameOfThePluginKeepsTheAnswer() async throws {
        let (world, plugin) = try await makeUnsaved()
        try await makeRoom(in: world)
        var renamed = plugin
        renamed.name = "Minutes"
        try world.library.update(renamed)
        world.summarizer.summarize(world.id, with: renamed, languageName: "한국어")
        #expect(world.summary == "- Ship.")
        #expect(world.plugins.asked.count == 1)
    }

    /// Nothing that is left for later gets its turn when Tact quits, so its file is there at once too.
    @Test func quittingSavesWhatIsKept() async throws {
        let (world, _) = try await makeUnsaved()
        world.summarizer.saveBeforeQuitting()
        #expect(world.summarizer.unsaved.count == 1)
        try await makeRoom(in: world)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let saved = Folder(name: "Notes", path: folder.path, position: 0)
        try world.library.save(saved)
        world.summarizer.defaultRule = { SummaryRule(folderID: saved.id) }
        world.summarizer.saveBeforeQuitting()
        #expect(world.summary == "- Ship.")
        #expect(world.summarizer.unsaved.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 1)
    }

    @Test func aChangeToAnyRecordingSavesWhatIsKept() async throws {
        let (world, _) = try await makeUnsaved()
        try await makeRoom(in: world)
        let other = try addRecording(to: world.library)
        world.summarizer.check(other)
        #expect(world.summary == "- Ship.")
        #expect(world.states(nil))
    }

    @Test func anotherPluginIsAskedThoughAnAnswerIsKept() async throws {
        let (world, _) = try await makeUnsaved()
        let other = try addPlugin("Other", to: world.library)
        try await makeRoom(in: world)
        world.plugins.answer = .success("- From the other.")
        world.summarizer.summarize(world.id, with: other, languageName: "한국어")
        await wait { world.summary != nil }
        #expect(world.summary == "- From the other.")
        #expect(world.summarizer.unsaved.isEmpty)
    }

    @Test func aNewTranscriptOrCancellingForgetsTheAnswer() async throws {
        for isCancelled in [true, false] {
            let (world, _) = try await makeUnsaved()
            try await makeRoom(in: world)
            if isCancelled {
                world.summarizer.cancel(world.id)
            } else {
                world.summarizer.isTranscribing = { _ in true }
                world.summarizer.check(world.id)
                world.summarizer.isTranscribing = { _ in false }
            }
            world.summarizer.checkWaiting()
            #expect(world.summarizer.unsaved.isEmpty)
            #expect(world.summary == nil)
            // Nothing is left that couldn't be saved.
            #expect(world.states(nil))
        }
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
        #expect(!world.isWaiting)
    }

    /// Another model was picked while it was being made: the rule still wants a summary, by the plugin as it is then.
    @Test func whatARuleAskedForIsAskedAgainOnceItsPluginPassedItsTest() async throws {
        let world = try make(SummaryRule(auto: .immediately))
        let plugin = try addPlugin(to: world.library)
        world.summarizer.transcribed(world.id)
        await wait { world.plugins.asked.count == 1 }
        let untested = try change(plugin, in: world) { $0.testedAt = nil }
        #expect(world.states(nil))
        #expect(world.isWaiting)

        world.plugins.answer = .success("- Ship.")
        try change(untested, in: world) { $0.testedAt = Date() }
        #expect(world.isMaking)
        await wait { !world.isMaking }
        #expect(world.summary == "- Ship.")
        #expect(!world.isWaiting)
        #expect(world.plugins.asked.count == 2)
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
