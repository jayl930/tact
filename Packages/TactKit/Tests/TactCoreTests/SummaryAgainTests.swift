import Foundation
import Testing
import TactEngineKit
@testable import TactCore

/// Transcribes until the test says what it heard, or that it failed.
private actor HeldEngine: Engine {
    private var heard: Result<String, EngineError>?

    func end(_ result: Result<String, EngineError>) {
        heard = result
    }

    func run(_ job: EngineJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult {
        while heard == nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        let text = try heard?.get() ?? ""
        return .meeting(MeetingResult(
            segments: [Segment(start: 0, end: 1, text: text, speaker: 0, track: .mic)],
            speakers: [Speaker(index: 0, personID: nil, unknownNumber: 1, embedding: [], talkTime: 1)],
            modelID: "fake",
            embeddingModelID: "fake"
        ))
    }
}

/// Keeps the transcripts a plugin was sent, and answers once the test lets it.
@MainActor
private final class HeldPlugin {
    var answer: String?
    var sent: [String] = []

    var send: Summarizer.Send {
        { [self] _, _, values, _ in await reply(to: values[.transcript] ?? "") }
    }

    private func reply(to transcript: String) async -> Result<String, PluginFailure> {
        sent.append(transcript)
        while answer == nil, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(5))
        }
        guard let answer else {
            return .failure(.network(""))
        }
        return .success(answer)
    }
}

/// A recording is transcribed again while its summary is being made.
@MainActor
@Suite struct SummaryAgainTests {
    @MainActor
    private struct World {
        let library: Library
        let engine: HeldEngine
        let queue: ProcessingQueue
        let summarizer: Summarizer
        let held: HeldPlugin
        let plugin: Plugin
        let id: Recording.ID

        var isMaking: Bool { summarizer.states[id] == .making("Alli") }
        var isWaiting: Bool { library.recording(id)?.summaryWaiting == true }
        var summary: String? { library.recording(id)?.summary?.text }
    }

    /// A finished recording, its queue and its summaries, connected as the app does.
    private func make() throws -> World {
        let library = Library(db: try AppDatabase.inMemory())
        var recording = Recording(title: "Standup", meetingID: nil, startedAt: Date(timeIntervalSince1970: 0), mode: .inPerson,
                                  language: "en", folderID: nil, attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: false)
        recording.status = .done
        recording.result = MeetingResult(
            segments: [Segment(start: 0, end: 1, text: "The old words.", speaker: 0, track: .mic)],
            speakers: [Speaker(index: 0, personID: nil, unknownNumber: 1, embedding: [], talkTime: 1)],
            modelID: "fake",
            embeddingModelID: "fake"
        )
        try library.save(recording)
        var plugin = Plugin(name: "Alli", kind: .api, position: 0, connection: APIConnection(url: "https://example.com/run"))
        plugin.isOn = true
        plugin.testedAt = Date(timeIntervalSince1970: 50)
        try library.save(plugin)

        let (engine, held) = (HeldEngine(), HeldPlugin())
        let queue = ProcessingQueue(library: library, engine: engine) {
            .init(modelID: "fake", modelDirectory: "/m", languageName: { $0 })
        }
        let summarizer = Summarizer(library: library, secrets: MemoryPluginSecrets(), send: held.send)
        summarizer.defaultRule = { SummaryRule(auto: .immediately) }
        summarizer.isTranscribing = { [weak queue] in queue?.current?.recordingID == $0 }
        queue.onChange = { [weak summarizer] id, first in
            if first {
                summarizer?.transcribed(id)
            } else {
                summarizer?.check(id)
            }
        }
        return World(library: library, engine: engine, queue: queue, summarizer: summarizer, held: held, plugin: plugin, id: recording.id)
    }

    private func ask(_ world: World, byRule: Bool) async {
        if byRule {
            world.summarizer.transcribed(world.id)
        } else {
            world.summarizer.summarize(world.id, with: world.plugin, languageName: "English")
        }
        await wait { world.held.sent.count == 1 }
    }

    private func wait(until isTrue: () -> Bool) async {
        for _ in 0..<2000 where !isTrue() {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test(arguments: [false, true]) func thePluginIsAskedOnceMoreForTheNewTranscript(byRule: Bool) async throws {
        let world = try make()
        await ask(world, byRule: byRule)
        try world.queue.transcribeNow(world.id)
        await world.engine.end(.success("The new words."))
        await wait { world.held.sent.count == 2 }
        #expect(world.isMaking)
        #expect(world.isWaiting == byRule)

        world.held.answer = "- New."
        await wait { world.summary != nil }
        #expect(world.summary == "- New.")
        #expect(world.held.sent.map { $0.contains("The new words.") } == [false, true])
        #expect(world.summarizer.states[world.id] == nil)
        #expect(!world.isWaiting)
    }

    @Test(arguments: [false, true]) func aTranscriptionThatFailsLeavesTheSummaryAlone(byRule: Bool) async throws {
        let world = try make()
        await ask(world, byRule: byRule)
        try world.queue.transcribeNow(world.id)
        await world.engine.end(.failure(.unreadableAudio))
        await wait { world.queue.worker == nil }
        #expect(world.isMaking)

        world.held.answer = "- Old."
        await wait { world.summary != nil }
        #expect(world.summary == "- Old.")
        #expect(world.held.sent.count == 1)
    }

    /// Also while it is being transcribed again: the transcript is still the one that was sent.
    @Test func aNewTitleWhileItIsMadeChangesNothing() async throws {
        let world = try make()
        await ask(world, byRule: false)
        try world.queue.rename(world.id, to: "Weekly", languageName: "English")
        #expect(world.isMaking)
        try world.queue.transcribeNow(world.id)
        await wait { world.queue.current != nil }
        try world.queue.rename(world.id, to: "Monthly", languageName: "English")
        #expect(world.isMaking)

        world.held.answer = "- Old."
        await wait { world.summary != nil }
        #expect(world.summary == "- Old.")
        #expect(world.held.sent.count == 1)
        await world.engine.end(.failure(.unreadableAudio))
        await wait { world.queue.worker == nil }
    }

    @Test(arguments: [false, true]) func aNewTranscriptWithoutAWordIsNotSent(byRule: Bool) async throws {
        let world = try make()
        await ask(world, byRule: byRule)
        try world.queue.transcribeNow(world.id)
        await world.engine.end(.success(" "))
        await wait { world.queue.worker == nil }
        #expect(world.summarizer.states[world.id] == nil)
        #expect(!world.isWaiting)
        #expect(world.held.sent.count == 1)
    }
}
