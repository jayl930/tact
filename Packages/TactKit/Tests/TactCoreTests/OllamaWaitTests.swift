import Foundation
import Observation
import Synchronization
import TactEngineKit
import Testing
@testable import TactCore

/// What happens around a summary, in its order. A test reads on as it happens, so it knows where the summary is without
/// looking again and again.
private final class Story: Sendable {
    enum Event: Equatable, Sendable {
        case told(SummaryStep?)
        case asked(String)
        /// The model was cut off while it wrote.
        case brokenOff
    }

    private let events = AsyncStream.makeStream(of: Event.self)

    func add(_ event: Event) {
        events.continuation.yield(event)
    }

    /// The next ones, fewer only when the test's time is up.
    func next(_ count: Int) async -> [Event] {
        var iterator = events.stream.makeAsyncIterator()
        var found: [Event] = []
        while found.count < count, let event = await iterator.next() {
            found.append(event)
        }
        return found
    }
}

/// An Ollama that writes the same to every question, once the test lets it.
private final class WritingOllama: Sendable {
    private struct State: Sendable {
        var chats: [Data] = []
        var answered = 0
        var brokenOff = 0
    }

    /// Off while the model is at its answer and gets to no end.
    let writes: LiveFlag
    private let text: String
    private let story: Story
    private let state = Mutex(State())

    init(_ story: Story, text: String = "- Ship.", writes: Bool = true) {
        self.story = story
        self.text = text
        self.writes = LiveFlag(writes)
    }

    var chats: [Data] { state.withLock { $0.chats } }
    var answered: Int { state.withLock { $0.answered } }
    /// The questions that are neither answered nor cut off.
    var running: Int { state.withLock { $0.chats.count - $0.answered - $0.brokenOff } }
    var server: OllamaServer {
        OllamaServer(fetch: { await self.answer($0) })
    }

    private func answer(_ request: URLRequest) async -> Result<(status: Int, data: Data), PluginFailure> {
        let path = request.url?.path ?? ""
        guard path == "/api/chat" else {
            story.add(.asked(path))
            return .success((status: 200, data: Data(#"{"version":"0.12.6"}"#.utf8)))
        }
        state.withLock { $0.chats.append(request.httpBody ?? Data()) }
        story.add(.asked(path))
        await writes.wait(for: true)
        guard !Task.isCancelled else {
            state.withLock { $0.brokenOff += 1 }
            story.add(.brokenOff)
            return .failure(.network("cancelled"))
        }
        state.withLock { $0.answered += 1 }
        let answer = ["message": ["content": text], "done_reason": "stop"] as [String: Any]
        return .success((status: 200, data: (try? JSONSerialization.data(withJSONObject: answer)) ?? Data()))
    }
}

/// What the recorder and the queue are to the app.
@MainActor
@Observable
private final class BusyMac {
    var isRecording = false
    var transcribes: String?
    /// How often someone asked whether it is free.
    @ObservationIgnored var looks = 0

    var isFree: Bool {
        looks += 1
        return !isRecording && transcribes == nil
    }
}

@Suite(.timeLimit(.minutes(1))) struct OllamaWaitTests {
    private let story = Story()
    private let turns = CLITurns()
    private let memory = OllamaMemory()
    private let isFree = LiveFlag(true)

    private func summary(_ ollama: WritingOllama, values: [PluginValue: String] = PluginSample.values(.english),
                         onStep: @escaping @Sendable (SummaryStep?) -> Void = { _ in }) -> OllamaSummary {
        summary(ollama, values: values, run: SummaryRun(progress: { [story] step in
            story.add(.told(step))
            onStep(step)
        }, macIsFree: isFree))
    }

    private func summary(_ ollama: WritingOllama, values: [PluginValue: String], run: SummaryRun) -> OllamaSummary {
        var summary = OllamaSummary(connection: OllamaConnection(model: "gemma4:12b"), values: values, run: run)
        summary.server = ollama.server
        summary.turns = turns
        summary.memory = memory
        return summary
    }

    /// 40 minutes, so there are two parts to take notes of.
    private var longMeeting: [PluginValue: String] {
        var values = PluginSample.values(.english)
        values[.timedTranscript] = stride(from: 0, to: 40 * 60, by: 30).map { second in
            "[\(TranscriptRenderer.timestamp(Double(second)))] Mina: We talked about the hall."
        }
        .joined(separator: "\n")
        return values
    }

    private static let start: [Story.Event] = [.told(nil), .asked("/api/version"), .asked("/api/show"), .asked("/api/chat")]
    /// The question ends before the model is freed, and the model is freed once.
    private static let givesWay: [Story.Event] = [.brokenOff, .told(.waiting), .asked("/api/generate")]

    @Test func aRecordingThatStartsDuringAnAnswerBreaksItOffAndItIsAskedForAgain() async throws {
        let ollama = WritingOllama(story, writes: false)
        let writing = Task { await summary(ollama).make() }
        try #require(await story.next(4) == Self.start)
        isFree.set(false)
        try #require(await story.next(3) == Self.givesWay)
        #expect(ollama.running == 0)

        ollama.writes.set(true)
        isFree.set(true)
        #expect(await writing.value == .success("- Ship."))
        // Nothing was asked while it waited, or it would come before the step that is told again.
        #expect(await story.next(3) == [.told(nil), .asked("/api/chat"), .asked("/api/generate")])
        #expect(ollama.chats.count == 2)
        #expect(ollama.chats.first == ollama.chats.last)
    }

    @Test func onlyTheQuestionThatWasBrokenOffIsAskedAgain() async throws {
        let ollama = WritingOllama(story, text: "## Venue\n- The hall is free.")
        let writing = Task {
            await summary(ollama, values: longMeeting, onStep: { step in
                // The first answer is here and the second question comes next.
                if step == .notes(2, total: 2), ollama.chats.count == 1 {
                    ollama.writes.set(false)
                }
            }).make()
        }
        let start = Self.start.dropLast() + [.told(.notes(1, total: 2)), .asked("/api/chat"), .told(.notes(2, total: 2)), .asked("/api/chat")]
        try #require(await story.next(7) == Array(start))
        isFree.set(false)
        try #require(await story.next(3) == Self.givesWay)
        ollama.writes.set(true)
        isFree.set(true)
        #expect(try await writing.value.get().contains("## 1. Venue\n"))
        #expect(await story.next(2) == [.told(.notes(2, total: 2)), .asked("/api/chat")])
        let chats = ollama.chats
        #expect(chats.filter { $0 == chats[0] }.count == 1)
        #expect(chats.filter { $0 == chats[1] }.count == 2)
        #expect(chats[1] == chats[2])
    }

    @Test func aRecordingBetweenTwoQuestionsFreesTheModelAndTheSummaryGoesOnAfterIt() async throws {
        let ollama = WritingOllama(story, text: "## Venue\n- The hall is free.")
        let hasRecorded = LiveFlag(false)
        let writing = Task {
            await summary(ollama, values: longMeeting, onStep: { [isFree] step in
                if step == .notes(2, total: 2), !hasRecorded.isOn {
                    hasRecorded.set(true)
                    isFree.set(false)
                }
            }).make()
        }
        let start = Self.start.dropLast() + [.told(.notes(1, total: 2)), .asked("/api/chat"), .told(.notes(2, total: 2))]
        try #require(await story.next(6) == Array(start))
        try #require(await story.next(2) == [.told(.waiting), .asked("/api/generate")])
        #expect(ollama.chats.count == 1)
        isFree.set(true)
        #expect(try await writing.value.get().contains("## 1. Venue\n"))
        #expect(await story.next(2) == [.told(.notes(2, total: 2)), .asked("/api/chat")])
        #expect(Set(ollama.chats).count == ollama.chats.count)
    }

    @Test func nothingIsAskedOfABusyMacUntilItIsFree() async throws {
        isFree.set(false)
        let ollama = WritingOllama(story)
        let writing = Task { await summary(ollama).make() }
        try #require(await story.next(2) == [.told(nil), .told(.waiting)])
        isFree.set(true)
        #expect(await writing.value == .success("- Ship."))
        #expect(await story.next(5) == Self.start + [.asked("/api/generate")])
    }

    /// The Mac stays busy: nothing but the cancelling ends the wait.
    @Test func aSummaryCancelledWhileItWaitsEndsWithTheModelFreed() async throws {
        let ollama = WritingOllama(story, writes: false)
        let writing = Task { await summary(ollama).make() }
        try #require(await story.next(4) == Self.start)
        isFree.set(false)
        try #require(await story.next(3) == Self.givesWay)
        writing.cancel()
        _ = await writing.value
        #expect(ollama.chats.count == 1)
        #expect(ollama.running == 0)
        #expect(await memory.takeLoaded().isEmpty)
        #expect(await !turns.isBusy)
    }

    /// The model's last word and the start of a recording come together: the answer isn't thrown away.
    @Test func anAnswerThatIsWholeByTheTimeItIsBrokenOffIsKept() async {
        let ollama = WritingOllama(story)
        var summary = summary(ollama)
        summary.server = OllamaServer(fetch: { [isFree] request in
            if request.url?.path == "/api/chat" {
                isFree.set(false)
                // Only the breaking off ends this.
                await LiveFlag(false).wait(for: true)
                return await Task { await ollama.server.fetch(request) }.value
            }
            return await ollama.server.fetch(request)
        })
        #expect(await summary.make() == .success("- Ship."))
        #expect(ollama.chats.count == 1)
    }

    @Test func aMacThatIsFreeAndBusyInTurnsGetsOneAnswerAndNoQuestionGoesOn() async throws {
        let ollama = WritingOllama(story, writes: false)
        let writing = Task { await summary(ollama).make() }
        try #require(await story.next(4) == Self.start)
        for _ in 0..<3 {
            isFree.set(false)
            try #require(await story.next(3) == Self.givesWay)
            isFree.set(true)
            try #require(await story.next(2) == [.told(nil), .asked("/api/chat")])
        }
        #expect(ollama.chats.count == 4)
        // Faster than the summary can follow.
        for _ in 0..<50 {
            isFree.set(false)
            isFree.set(true)
        }
        ollama.writes.set(true)
        #expect(await writing.value == .success("- Ship."))
        #expect(ollama.answered == 1)
        #expect(ollama.running == 0)
        #expect(Set(ollama.chats).count == 1)
        #expect(await memory.takeLoaded().isEmpty)
    }

    @MainActor
    @Test func aSummaryFollowsWhatTheAppSaysOfTheMac() async throws {
        let library = try Library(db: AppDatabase.inMemory())
        var recording = Recording(title: "Standup", meetingID: nil, startedAt: Date(timeIntervalSince1970: 0), mode: .hybrid,
                                  language: "en", folderID: nil, attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: false)
        recording.status = .done
        recording.result = MeetingResult(segments: [], speakers: [], modelID: "fake", embeddingModelID: "fake")
        try library.save(recording)
        var plugin = Plugin(name: "Ollama", kind: .ollama, position: 0)
        plugin.isOn = true
        plugin.testedAt = Date(timeIntervalSince1970: 50)
        try library.save(plugin)
        let ollama = WritingOllama(story, writes: false)
        let summarizer = Summarizer(library: library, secrets: MemoryPluginSecrets(), send: { _, _, values, run in
            var heard = run
            heard.progress = { step in
                story.add(.told(step))
                run.progress(step)
            }
            return await summary(ollama, values: values, run: heard).make()
        })
        let mac = BusyMac()
        summarizer.macIsFree = { [weak mac] in mac?.isFree ?? true }
        #expect(mac.looks == 0)
        summarizer.summarize(recording.id, with: plugin, languageName: "English")
        try #require(await story.next(4) == Self.start)
        mac.isRecording = true
        try #require(await story.next(3) == Self.givesWay)
        // The recording is over, and its transcription begins.
        mac.transcribes = "Standup"
        mac.isRecording = false
        mac.transcribes = nil
        try #require(await story.next(2) == [.told(nil), .asked("/api/chat")])
        mac.transcribes = "Another"
        try #require(await story.next(3) == Self.givesWay)
        ollama.writes.set(true)
        mac.transcribes = nil
        await summarizer.running[recording.id]?.value
        #expect(library.recording(recording.id)?.summary?.text == "- Ship.")
    }

    @Test func seesWhetherOllamaRuns() async {
        func runs(_ answer: Result<(status: Int, data: Data), PluginFailure>) async -> Bool {
            await OllamaClient.isRunning(OllamaServer(fetch: { _ in answer }))
        }
        #expect(await runs(.success((status: 200, data: Data(#"{"version":"0.12.6"}"#.utf8)))))
        // Too old, which is said when it is asked for a summary.
        #expect(await runs(.success((status: 200, data: Data(#"{"version":"0.11.0"}"#.utf8)))))
        #expect(await !runs(.success((status: 200, data: Data("hello".utf8)))))
        #expect(await !runs(.failure(.network("Could not connect to the server."))))
        #expect(await !runs(.failure(.timedOut)))
    }

    @Test func aShortQuestionSaysItsOwnLimit() async {
        let slow = OllamaServer(fetch: { _ in .failure(.timedOut) })
        #expect(await slow.problem() == .model(.timedOut(seconds: 30)))
    }
}

@Suite(.timeLimit(.minutes(1))) struct LiveFlagTests {
    @Test func whatItIsAlreadyIsNotWaitedFor() async {
        let flag = LiveFlag(true)
        await flag.wait(for: true)
        flag.set(false)
        await flag.wait(for: false)
        #expect(!flag.isOn)
    }

    @Test func aCancelledWaitEnds() async {
        let flag = LiveFlag(false)
        let waiting = Task { await flag.wait(for: true) }
        waiting.cancel()
        await waiting.value
        #expect(!flag.isOn)
    }

    @MainActor
    @Test func followsEveryChangeOfWhatItReads() async {
        let mac = BusyMac()
        let flag = LiveFlag(following: { mac.isFree })
        #expect(flag.isOn)
        for _ in 0..<3 {
            mac.isRecording = true
            await flag.wait(for: false)
            mac.isRecording = false
            await flag.wait(for: true)
        }
        mac.transcribes = "Standup"
        await flag.wait(for: false)
        #expect(!flag.isOn)
    }

    /// The second flag is told of two changes: by the second one, the first flag would have looked at the first.
    @MainActor
    @Test func aFlagNobodyHoldsFollowsNothing() async {
        let mac = BusyMac(), other = BusyMac()
        var flag: LiveFlag? = LiveFlag(following: { other.isFree && mac.isFree })
        weak var held: LiveFlag?
        held = flag
        #expect(mac.looks == 1)
        flag = nil
        #expect(held == nil)
        let second = LiveFlag(following: { !mac.isRecording })
        mac.isRecording = true
        await second.wait(for: false)
        mac.isRecording = false
        await second.wait(for: true)
        #expect(mac.looks == 1)
    }
}
