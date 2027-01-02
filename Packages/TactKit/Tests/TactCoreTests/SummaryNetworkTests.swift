import Foundation
import Testing
import TactEngineKit
@testable import TactCore

/// A Mac whose network comes and goes, and a plugin that gives the next of these answers each time.
@MainActor
private final class Away {
    var isOnline = true
    var losses = 0
    /// Happens while the plugin is asked, each time, before it answers.
    var meanwhile: () -> Void = {}
    var answers: [Result<String, PluginFailure>] = []
    private(set) var asked = 0
    /// What the user was told went wrong.
    var told: [PluginFailure] = []

    var send: Summarizer.Send {
        { [self] _, _, _, _ in await reply() }
    }

    private func reply() -> Result<String, PluginFailure> {
        asked += 1
        meanwhile()
        return answers.isEmpty ? .success("- Ship.") : answers.removeFirst()
    }
}

/// The connection broke, or there was none.
private let lost = PluginFailure.offline("The network connection was lost.")

/// What a rule asks for while the Mac has no network or loses it, or while something else is in the way that passes.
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
            summarizer.lookAgain()
        }

        func goOffline() {
            mac.isOnline = false
            mac.losses += 1
        }

        func hasFailed(_ failure: PluginFailure) -> Bool { summarizer.states[id] == .failed(failure, plugin: plugin.id) }
    }

    private func make(_ plugin: Plugin = Plugin(name: "Alli", kind: .api, position: 0,
                                                connection: APIConnection(url: "https://example.com/run"))) throws -> World {
        let library = Library(db: try AppDatabase.inMemory())
        var recording = Recording(title: "Standup", meetingID: nil, startedAt: Date(timeIntervalSince1970: 0), mode: .inPerson,
                                  language: "en", folderID: nil, attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: false)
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
        summarizer.networkLosses = { mac.losses }
        summarizer.onFailure = { _, _, failure in mac.told.append(failure) }
        return World(library: library, summarizer: summarizer, mac: mac, plugin: plugin, id: recording.id)
    }

    /// Until nothing is being made any more, a second ask included.
    private func settle(_ world: World) async {
        while let making = world.summarizer.running[world.id] {
            await making.value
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
        world.goOffline()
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

    /// The Mac has a way to the network all along, but not to a server behind a VPN. Then the VPN comes up.
    @Test func aConnectionThatBreaksTwiceIsHeldUntilTheNetworkChanges() async throws {
        let world = try make()
        world.mac.answers = [.failure(lost), .failure(lost)]
        world.summarizer.transcribed(world.id)
        await settle(world)
        #expect(world.mac.asked == 2)
        #expect(world.hasFailed(lost))
        #expect(world.isWaiting)
        #expect(world.mac.told == [lost])

        // Nothing happened that could have changed it.
        world.summarizer.check(world.id)
        world.summarizer.checkWaiting()
        #expect(!world.isMaking)
        #expect(world.hasFailed(lost))

        world.summarizer.lookAgain()
        await settle(world)
        #expect(world.mac.asked == 3)
        #expect(world.summary == "- Ship.")
        #expect(world.summarizer.states[world.id] == nil)
        #expect(!world.isWaiting)
        #expect(world.mac.told == [lost])
    }

    @Test func eachChangeAsksOnceAndNothingMoreIsTold() async throws {
        let world = try make()
        world.mac.answers = [.failure(lost), .failure(lost), .failure(lost), .failure(lost)]
        world.summarizer.transcribed(world.id)
        await settle(world)
        for asked in [3, 4] {
            world.summarizer.lookAgain()
            await settle(world)
            #expect(world.mac.asked == asked)
            #expect(world.hasFailed(lost))
            #expect(world.isWaiting)
        }
        #expect(world.mac.told == [lost])
    }

    /// The network is back by the time Codex, Claude Code or a server that fell silent is given up.
    @Test(arguments: [PluginFailure.timedOut, .network("Reset"), .cli(.codex, .failed("stream disconnected"))])
    func aNetworkThatWentAwayAndCameBackMeanwhileIsWhatWentWrong(_ failure: PluginFailure) async throws {
        let world = try make()
        world.mac.answers = [.failure(failure)]
        world.mac.meanwhile = { [mac = world.mac] in
            mac.meanwhile = {}
            world.goOffline()
            world.goOnline()
        }
        world.summarizer.transcribed(world.id)
        await settle(world)
        #expect(world.mac.asked == 2)
        #expect(world.summary == "- Ship.")
        #expect(world.mac.told.isEmpty)
    }

    /// Without a loss of the network, they say nothing about it.
    @Test(arguments: [PluginFailure.timedOut, .network("Refused"), .cli(.codex, .failed("Bad flag"))])
    func onASteadyNetworkTheyEndIt(_ failure: PluginFailure) async throws {
        let world = try make()
        world.mac.answers = [.failure(failure)]
        world.summarizer.transcribed(world.id)
        await settle(world)
        #expect(world.hasFailed(failure))
        #expect(!world.isWaiting)
        #expect(world.mac.told == [failure])
        world.summarizer.lookAgain()
        #expect(!world.isMaking)
    }

    // MARK: This Mac

    @Test(arguments: [PluginFailure.keysUnreadable, .cli(.codex, .shellSilent)])
    func whatPassesOnThisMacIsHeldUntilSomethingHappens(_ failure: PluginFailure) async throws {
        let world = try make()
        world.mac.answers = [.failure(failure)]
        world.summarizer.transcribed(world.id)
        await settle(world)
        #expect(world.mac.asked == 1)
        #expect(world.hasFailed(failure))
        #expect(world.isWaiting)
        #expect(world.mac.told == [failure])
        world.summarizer.check(world.id)
        world.summarizer.checkWaiting()
        #expect(!world.isMaking)

        world.summarizer.lookAgain()
        await settle(world)
        #expect(world.mac.asked == 2)
        #expect(world.summary == "- Ship.")
        #expect(world.summarizer.states[world.id] == nil)
        #expect(world.mac.told == [failure])
    }

    /// What happened while it was asked may be all there is: nothing else comes that would free it.
    @Test func whatHappensWhileItIsAskedCounts() async throws {
        let world = try make()
        world.mac.answers = [.failure(.keysUnreadable)]
        world.mac.meanwhile = { [mac = world.mac] in
            mac.meanwhile = {}
            world.summarizer.lookAgain()
        }
        world.summarizer.transcribed(world.id)
        await settle(world)
        #expect(world.mac.asked == 2)
        #expect(world.summary == "- Ship.")
        #expect(world.mac.told.isEmpty)
    }

    @Test func aPluginThatPassesAnotherTestIsAskedAgain() async throws {
        let world = try make()
        world.mac.answers = [.failure(.cli(.codex, .shellSilent))]
        world.summarizer.transcribed(world.id)
        await settle(world)
        var renamed = world.plugin
        renamed.name = "Minutes"
        try world.library.update(renamed)
        world.summarizer.pluginChanged(from: world.plugin)
        #expect(!world.isMaking)

        var tested = renamed
        tested.testedAt = Date(timeIntervalSince1970: 60)
        try world.library.update(tested)
        world.summarizer.pluginChanged(from: renamed)
        await settle(world)
        #expect(world.mac.asked == 2)
        #expect(world.summary == "- Ship.")
    }

    @Test func anotherPluginThatTheRuleNamesIsAskedAtOnce() async throws {
        let world = try make()
        world.mac.answers = [.failure(.keysUnreadable)]
        world.summarizer.transcribed(world.id)
        await settle(world)
        var other = Plugin(name: "Other", kind: .api, position: 1, connection: APIConnection(url: "https://example.org/run"))
        other.isOn = true
        other.testedAt = Date(timeIntervalSince1970: 50)
        try world.library.save(other)
        let rule = SummaryRule(auto: .immediately, pluginID: other.id)
        world.summarizer.defaultRule = { rule }
        world.summarizer.checkWaiting()
        await settle(world)
        #expect(world.mac.asked == 2)
        #expect(world.library.recording(world.id)?.summary?.pluginName == "Other")
    }

    @Test func tryingAgainByHandEndsTheWait() async throws {
        let world = try make()
        world.mac.answers = [.failure(.keysUnreadable), .failure(.keysUnreadable)]
        world.summarizer.transcribed(world.id)
        await settle(world)
        world.summarizer.summarize(world.id, with: world.plugin, languageName: "English")
        await settle(world)
        #expect(world.mac.asked == 2)
        #expect(world.hasFailed(.keysUnreadable))
        #expect(!world.isWaiting)
        #expect(world.mac.told == [.keysUnreadable, .keysUnreadable])
        world.summarizer.lookAgain()
        #expect(!world.isMaking)
    }

    // MARK: Neither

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
