import Foundation
import Testing
import TactEngineKit
@testable import TactCore

/// An Ollama that the test starts.
@MainActor
private final class LateOllama {
    var isRunning = false
    /// Runs, but goes away at every summary.
    var diesWhenAsked = false
    private(set) var asked = 0
    private(set) var looks = 0
    /// What the user was told went wrong.
    var told: [PluginFailure] = []

    var send: Summarizer.Send {
        { [self] _, _, _, _ in await reply() }
    }

    func look() -> Bool {
        looks += 1
        return isRunning
    }

    private func reply() -> Result<String, PluginFailure> {
        asked += 1
        return isRunning && !diesWhenAsked ? .success("- Ship.") : .failure(.model(.ollamaNotRunning))
    }
}

/// What a rule asks of an Ollama that isn't running yet, as when it opens at login together with Tact.
@MainActor
@Suite struct SummaryOllamaTests {
    @MainActor
    private struct World {
        let library: Library
        let summarizer: Summarizer
        let ollama: LateOllama
        let plugin: Plugin
        let id: Recording.ID

        var isWaiting: Bool { library.recording(id)?.summaryWaiting == true }
        var hasFailed: Bool { summarizer.states[id] == .failed(.model(.ollamaNotRunning), plugin: plugin.id) }
        var isLooking: Bool { summarizer.ollamaLook != nil }
    }

    private func make() throws -> World {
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
        var plugin = Plugin(name: "Ollama", kind: .ollama, position: 0, ollama: OllamaConnection(model: "gemma4:12b"))
        plugin.isOn = true
        plugin.testedAt = Date(timeIntervalSince1970: 50)
        try library.save(plugin)
        let rule = SummaryRule(auto: .immediately, pluginID: plugin.id)

        let ollama = LateOllama()
        let summarizer = Summarizer(library: library, secrets: MemoryPluginSecrets(), send: ollama.send)
        summarizer.defaultRule = { rule }
        summarizer.onFailure = { _, _, failure in ollama.told.append(failure) }
        summarizer.ollamaPause = .milliseconds(5)
        summarizer.ollamaRuns = { await ollama.look() }
        return World(library: library, summarizer: summarizer, ollama: ollama, plugin: plugin, id: recording.id)
    }

    private func wait(until isTrue: () -> Bool) async {
        for _ in 0..<2000 where !isTrue() {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func aSummaryOfTheRuleStartsByItselfOnceOllamaRuns() async throws {
        let world = try make()
        world.summarizer.transcribed(world.id)
        await wait { world.ollama.looks >= 3 }
        #expect(world.hasFailed)
        #expect(world.isWaiting)
        // Looking asks for nothing, and neither does a new title.
        world.summarizer.check(world.id)
        #expect(world.hasFailed)
        #expect(world.ollama.asked == 1)
        #expect(world.ollama.told == [.model(.ollamaNotRunning)])

        world.ollama.isRunning = true
        await wait { world.library.recording(world.id)?.summary != nil }
        #expect(world.library.recording(world.id)?.summary?.text == "- Ship.")
        #expect(world.summarizer.states[world.id] == nil)
        #expect(!world.isWaiting)
        #expect(!world.isLooking)
        #expect(world.ollama.asked == 2)
        #expect(world.ollama.told.count == 1)
    }

    @Test func aSummaryAskedForByHandIsNotWaitedFor() async throws {
        let world = try make()
        world.summarizer.summarize(world.id, with: world.plugin, languageName: "English")
        await wait { world.hasFailed }
        #expect(world.hasFailed)
        #expect(!world.isWaiting)
        #expect(!world.isLooking)
        #expect(world.ollama.told.count == 1)
    }

    private enum End: CaseIterable {
        case cancelled, pluginOff, pluginDeleted, allPluginsOff
    }

    @Test func nobodyLooksOnceNothingWaits() async throws {
        for end in End.allCases {
            try await checkNobodyLooks(after: end)
        }
    }

    private func checkNobodyLooks(after end: End) async throws {
        let world = try make()
        world.summarizer.transcribed(world.id)
        await wait { world.ollama.looks >= 1 }
        #expect(world.isLooking)
        switch end {
        case .cancelled:
            world.summarizer.cancel(world.id)
            #expect(world.summarizer.states[world.id] == nil)
        case .pluginOff:
            var off = world.plugin
            off.isOn = false
            try world.library.update(off)
            world.summarizer.pluginChanged(from: world.plugin)
        case .pluginDeleted:
            try world.library.delete(world.plugin)
            world.summarizer.pluginChanged(from: world.plugin)
        case .allPluginsOff:
            world.summarizer.stopAllWaiting()
        }
        #expect(!world.isWaiting)
        world.ollama.isRunning = true
        await wait { !world.isLooking }
        #expect(!world.isLooking)
        #expect(world.ollama.asked == 1)
    }

    /// Each try loads a model: one that never gets to its end isn't asked forever.
    @Test func anOllamaThatGoesAwayEachTimeIsGivenUp() async throws {
        let world = try make()
        world.ollama.isRunning = true
        world.ollama.diesWhenAsked = true
        world.summarizer.transcribed(world.id)
        await wait { world.ollama.told.count == 2 }
        #expect(world.ollama.asked == Summarizer.mostOllamaTries)
        // At first, and when nobody waits for it any more.
        #expect(world.ollama.told.count == 2)
        #expect(world.hasFailed)
        #expect(!world.isWaiting)
        #expect(!world.isLooking)
    }
}
