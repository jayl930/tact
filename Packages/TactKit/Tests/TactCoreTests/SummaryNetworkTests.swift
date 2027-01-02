import Foundation
import Testing
import TactEngineKit
@testable import TactCore

/// A Mac whose network comes and goes, and a plugin that gives the next of these answers each time.
@MainActor
private final class Away {
    var isOnline = true
    var answers: [Result<String, PluginFailure>] = []
    private(set) var asked = 0
    /// What the user was told went wrong.
    var told: [PluginFailure] = []

    var send: Summarizer.Send {
        { [self] _, _, _, _ in await reply() }
    }

    private func reply() -> Result<String, PluginFailure> {
        asked += 1
        return answers.isEmpty ? .success("- Ship.") : answers.removeFirst()
    }
}

/// The connection broke, or there was none.
private let lost = PluginFailure.offline("The network connection was lost.")

/// What a rule asks for while the Mac has no network, or loses it.
@MainActor
@Suite struct SummaryNetworkTests {
    @MainActor
    private struct World {
        let library: Library
        let summarizer: Summarizer
        let mac: Away
        let plugin: Plugin
        let id: Recording.ID

        var isWaiting: Bool { library.recording(id)?.summaryWaiting == true }
        var isMaking: Bool { summarizer.running[id] != nil }
        var summary: String? { library.recording(id)?.summary?.text }

        /// As the app does, once macOS says so.
        func goOnline() {
            mac.isOnline = true
            summarizer.checkWaiting()
        }
    }

    private func make(_ plugin: Plugin = Plugin(name: "Alli", kind: .api, position: 0,
                                                connection: APIConnection(url: "https://example.com/run"))) throws -> World {
        let library = Library(db: try AppDatabase.inMemory())
        var recording = Recording(title: "Standup", meetingID: nil, startedAt: Date(timeIntervalSince1970: 0), mode: .inPerson,
                                  language: "en", folderID: nil, attendeeIDs: [], audioDirectory: "/tmp", hasSystemTrack: false)
        recording.status = .done
        recording.result = MeetingResult(
            segments: [Segment(start: 0, end: 1, text: "Hello.", speaker: 0, track: .mic)],
            speakers: [Speaker(index: 0, personID: nil, unknownNumber: 1, embedding: [], talkTime: 1)],
            modelID: "fake",
            embeddingModelID: "fake"
        )
        try library.save(recording)
        var plugin = plugin
        plugin.isOn = true
        plugin.testedAt = Date(timeIntervalSince1970: 50)
        try library.save(plugin)
        let mac = Away()
        let summarizer = Summarizer(library: library, secrets: MemoryPluginSecrets(), send: mac.send)
        summarizer.defaultRule = { SummaryRule(auto: .immediately) }
        summarizer.isOnline = { mac.isOnline }
        summarizer.onFailure = { _, _, failure in mac.told.append(failure) }
        return World(library: library, summarizer: summarizer, mac: mac, plugin: plugin, id: recording.id)
    }

    /// Until nothing is being made any more, a second ask included.
    private func settle(_ world: World) async {
        for _ in 0..<400 where world.isMaking {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test(arguments: [Plugin.Kind.api, .codex, .claude]) func withoutANetworkNothingIsAskedUntilThereIsOne(_ kind: Plugin.Kind) async throws {
        let world = try make(Plugin(name: "Alli", kind: kind, position: 0, connection: APIConnection(url: "https://example.com/run")))
        world.mac.isOnline = false
        world.summarizer.transcribed(world.id)
        world.summarizer.checkWaiting()
        #expect(!world.isMaking)
        #expect(world.isWaiting)
        #expect(world.summarizer.states[world.id] == nil)

        world.goOnline()
        await settle(world)
        #expect(world.summary == "- Ship.")
        #expect(!world.isWaiting)
        #expect(world.mac.asked == 1)
        #expect(world.mac.told.isEmpty)
    }

    /// Codex and Claude Code don't say that it was the network.
    @Test(arguments: [lost, PluginFailure.timedOut, .cli(.codex, .failed("stream disconnected"))])
    func aNetworkThatGoesAwayMeanwhileIsWaitedFor(_ failure: PluginFailure) async throws {
        let world = try make()
        world.mac.answers = [.failure(failure)]
        world.summarizer.transcribed(world.id)
        world.mac.isOnline = false
        await settle(world)
        #expect(world.mac.asked == 1)
        #expect(world.isWaiting)
        #expect(world.summarizer.states[world.id] == nil)
        #expect(world.mac.told.isEmpty)

        world.goOnline()
        await settle(world)
        #expect(world.summary == "- Ship.")
        #expect(world.mac.asked == 2)
    }

    @Test func aConnectionThatBreaksIsAskedOnceMore() async throws {
        let world = try make()
        world.mac.answers = [.failure(lost)]
        world.summarizer.transcribed(world.id)
        await settle(world)
        #expect(world.summary == "- Ship.")
        #expect(world.mac.asked == 2)
        #expect(world.mac.told.isEmpty)
    }

    @Test func aConnectionThatBreaksTwiceEndsIt() async throws {
        let world = try make()
        world.mac.answers = [.failure(lost), .failure(lost)]
        world.summarizer.transcribed(world.id)
        await settle(world)
        #expect(world.summarizer.states[world.id] == .failed(lost, plugin: world.plugin.id))
        #expect(!world.isWaiting)
        #expect(world.mac.told == [lost])
        world.goOnline()
        await settle(world)
        #expect(world.mac.asked == 2)
    }

    /// The service answered: that isn't the network's doing, whatever became of it since.
    @Test(arguments: [PluginFailure.refused, .model(.busy), .cli(.claude, .limit)], [true, false])
    func anyOtherFailureEndsIt(_ failure: PluginFailure, isOnline: Bool) async throws {
        let world = try make()
        world.mac.answers = [.failure(failure)]
        world.summarizer.transcribed(world.id)
        world.mac.isOnline = isOnline
        await settle(world)
        #expect(world.summarizer.states[world.id] == .failed(failure, plugin: world.plugin.id))
        #expect(!world.isWaiting)
        #expect(world.mac.told == [failure])
        #expect(world.mac.asked == 1)
    }

    @Test(arguments: [true, false]) func aSummaryAskedForByHandNeverWaits(isOnline: Bool) async throws {
        let world = try make()
        world.mac.isOnline = isOnline
        world.mac.answers = [.failure(lost)]
        world.summarizer.summarize(world.id, with: world.plugin, languageName: "English")
        await settle(world)
        #expect(world.summarizer.states[world.id] == .failed(lost, plugin: world.plugin.id))
        #expect(!world.isWaiting)
        #expect(world.mac.told == [lost])
        world.goOnline()
        #expect(!world.isMaking)
        #expect(world.mac.asked == 1)
    }

    @Test(arguments: [
        Plugin(name: "Ollama", kind: .ollama, position: 0, ollama: OllamaConnection(model: "gemma4:12b")),
        Plugin(name: "Mine", kind: .api, position: 0, connection: APIConnection(url: "http://localhost:1234/run")),
    ])
    func aPluginOnThisMacNeedsNoNetwork(_ plugin: Plugin) async throws {
        let world = try make(plugin)
        world.mac.isOnline = false
        world.summarizer.transcribed(world.id)
        await settle(world)
        #expect(world.summary == "- Ship.")
    }
}
