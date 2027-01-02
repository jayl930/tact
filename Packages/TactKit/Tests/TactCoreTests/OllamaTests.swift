import Foundation
import os
import Testing
@testable import TactCore

private func data(_ json: String) -> Data {
    Data(json.utf8)
}

private func body(_ request: URLRequest) throws -> [String: Any] {
    let sent = try #require(request.httpBody)
    return try #require(JSONSerialization.jsonObject(with: sent) as? [String: Any])
}

@Suite struct OllamaConnectionTests {
    @Test func missingPartsAreANewConnections() throws {
        let empty = try JSONDecoder().decode(OllamaConnection.self, from: data("{}"))
        #expect(empty == OllamaConnection())
        #expect(empty.splits)
        #expect(empty.model.isEmpty && empty.text.isEmpty)
        let some = try JSONDecoder().decode(OllamaConnection.self, from: data(#"{"model":"gemma4:12b","splits":false,"later":1}"#))
        #expect(some == OllamaConnection(model: "gemma4:12b", splits: false))
    }

    @Test func onlyAnotherModelNeedsATest() {
        let old = OllamaConnection(model: "a")
        #expect(!OllamaConnection(model: "a", splits: false, text: "Shorter").needsTest(after: old))
        #expect(OllamaConnection(model: "b").needsTest(after: old))
    }
}

@Suite struct OllamaRequestTests {
    private let chat = OllamaClient.Chat(model: "gemma4:12b", context: 16_384, thinks: false, isTest: false)

    @Test func asksOnlyThisMac() throws {
        let request = try OllamaClient.request("/api/tags").get()
        #expect(request.url?.absoluteString == "http://127.0.0.1:11434/api/tags")
        #expect(request.httpMethod == "GET")
        #expect(request.httpBody == nil)
    }

    @Test func aChatNeverCutsTheMeeting() throws {
        let request = try OllamaClient.chatRequest(chat, ModelPrompt(system: "Rules", user: "Meeting", maxTokens: 900)).get()
        #expect(request.url?.path == "/api/chat")
        #expect(request.httpMethod == "POST")
        #expect(request.timeoutInterval == 900)
        let sent = try body(request)
        #expect(sent["model"] as? String == "gemma4:12b")
        #expect(sent["messages"] as? [[String: String]]
            == [["role": "system", "content": "Rules"], ["role": "user", "content": "Meeting"]])
        // A model that is slow but goes on writing is never given up.
        #expect(sent["stream"] as? Bool == true)
        #expect(sent["truncate"] as? Bool == false)
        #expect(sent["shift"] as? Bool == false)
        #expect(sent["keep_alive"] as? String == "5m")
        #expect(sent["think"] == nil)
        let options = try #require(sent["options"] as? [String: Any])
        #expect(options["num_ctx"] as? Int == 16_384)
        #expect(options["num_predict"] as? Int == 900)
        #expect(options["temperature"] as? Double == 0.2)
    }

    @Test func aTestAndAThinkingModelAreAskedDifferently() throws {
        var chat = chat
        chat.thinks = true
        chat.isTest = true
        let request = try OllamaClient.chatRequest(chat, ModelPrompt(system: "", user: "Meeting", maxTokens: 900)).get()
        #expect(request.timeoutInterval == 180)
        let sent = try body(request)
        #expect(sent["think"] as? Bool == false)
        #expect(sent["keep_alive"] as? String == "5m")
        #expect((sent["messages"] as? [[String: String]])?.map { $0["role"] } == ["user"])
    }

    @Test func freesAModelsMemory() throws {
        let request = try OllamaClient.unloadRequest("gemma4:12b").get()
        #expect(request.url?.path == "/api/generate")
        let sent = try body(request)
        #expect(sent["model"] as? String == "gemma4:12b")
        #expect(sent["keep_alive"] as? Int == 0)
        #expect(sent.count == 2)
    }

    @Test func onePassSendsTheStandardRequestAndTheUsersOwn() {
        let values = PluginSample.values(.korean)
        let plain = OllamaClient.prompt(OllamaConnection(model: "a", text: " \n"), values: values)
        #expect(plain.system == PluginTemplate.fill(SummaryPrompt.instructions, with: values))
        #expect(plain.system.contains("in 한국어"))
        #expect(plain.user.hasPrefix("제목: 주간 회의 (샘플)"))
        #expect(plain.maxTokens == 4_000)
        let asked = OllamaClient.prompt(OllamaConnection(model: "a", text: "List the tasks last."), values: values)
        #expect(asked.system.hasPrefix(plain.system))
        #expect(asked.system.contains("The user's own requests"))
        #expect(asked.system.hasSuffix("List the tasks last."))
        #expect(asked.user == plain.user)
        #expect(OllamaClient.prompt(OllamaConnection(), values: PluginSample.values(.english)).user.hasPrefix("Title: "))
    }

    @Test func theRoomFitsTheMeetingInSteps() {
        func room(_ bytes: Int, _ limit: Int?) -> Int? {
            OllamaClient.context(for: ModelPrompt(system: "", user: String(repeating: "a", count: bytes), maxTokens: 4_000), limit: limit)
        }
        #expect(room(300, 131_072) == 16_384)
        #expect(room(30_000, nil) == 16_384)
        // 15,000 + 4,000 tokens.
        #expect(room(45_000, 131_072) == 24_576)
        #expect(room(45_000, 20_000) == 20_000)
        #expect(room(45_000, 18_000) == nil)
        #expect(room(300, 8_192) == 8_192)
    }
}

@Suite struct OllamaAnswerTests {
    @Test func versionsAreComparedByNumber() {
        for version in ["0.12.6", "0.12.10", "0.13", "1.0.0", "0.12.6-rc1", "0.12.7+build"] {
            #expect(OllamaClient.isCurrent(version), "\(version)")
        }
        for version in ["0.12.5", "0.9.12", "0.12", "0.12.5-rc9", ""] {
            #expect(!OllamaClient.isCurrent(version), "\(version)")
        }
        #expect(OllamaClient.versionFailure(status: 200, answer: data(#"{"version":"0.12.6"}"#)) == nil)
        #expect(OllamaClient.versionFailure(status: 200, answer: data(#"{"version":"0.11.0"}"#)) == .model(.ollamaOutdated("0.11.0")))
        #expect(OllamaClient.versionFailure(status: 200, answer: data("hello")) == .model(.ollamaNotRunning))
    }

    @Test func cloudModelsAndOnesThatCannotWriteAreHidden() {
        let answer = data("""
        {"models": [
            {"name": "qwen4:8b", "model": "qwen4:8b", "remote_host": "", "capabilities": ["completion", "thinking"]},
            {"name": "gemma4:12b", "model": "gemma4:12b"},
            {"name": "big:cloud", "model": "big:cloud", "remote_host": "https://ollama.com:443"},
            {"name": "mine", "model": "mine", "remote_model": "big"},
            {"name": "embed", "model": "embed", "capabilities": ["embedding"]}
        ]}
        """)
        #expect(OllamaClient.models(status: 200, answer: answer)
            == .success([ModelChoice(id: "gemma4:12b", name: "gemma4:12b"), ModelChoice(id: "qwen4:8b", name: "qwen4:8b")]))
        #expect(OllamaClient.models(status: 200, answer: data(#"{"models":[]}"#)) == .success([]))
    }

    @Test func readsWhatAModelCanDo() {
        let thinking = data("""
        {"capabilities": ["completion", "thinking"],
         "model_info": {"general.architecture": "qwen4", "qwen4.context_length": 40960, "other.context_length": 5}}
        """)
        #expect(OllamaClient.model(status: 200, answer: thinking) == .success(.init(context: 40_960, thinks: true)))
        #expect(OllamaClient.model(status: 200, answer: data("{}")) == .success(.init(context: nil, thinks: false)))
        #expect(OllamaClient.model(status: 200, answer: data(#"{"remote_host":"https://ollama.com"}"#)) == .failure(.model(.modelMissing)))
        #expect(OllamaClient.model(status: 200, answer: data(#"{"remote_model":"big"}"#)) == .failure(.model(.modelMissing)))
        #expect(OllamaClient.model(status: 404, answer: data(#"{"error":"model 'x' not found"}"#)) == .failure(.model(.modelMissing)))
    }

    @Test func readsWhatAChatWrote() {
        func read(_ content: String, reason: String = "stop") -> Result<String, PluginFailure> {
            let answer = ["message": ["role": "assistant", "content": content], "done_reason": reason] as [String: Any]
            return OllamaClient.summary(status: 200, answer: (try? JSONSerialization.data(withJSONObject: answer)) ?? Data())
        }
        #expect(read("\n## Minutes\n") == .success("## Minutes"))
        #expect(read("<think>\nWell.\n</think>\n\n## Minutes") == .success("## Minutes"))
        #expect(read("## Minutes on <think>") == .success("## Minutes on <think>"))
        #expect(read("## Half", reason: "length") == .failure(.model(.cutOff)))
        for nothing in [" ", "<think>Well.</think>", "<think>Well."] {
            guard case .failure(.noSummary) = read(nothing) else {
                Issue.record("\(nothing) is no summary")
                continue
            }
        }
    }

    /// What Ollama sends while the model writes: a line for each bit, and the last one says how it ended.
    private func lines(_ bits: [String], then last: String) -> Data {
        data(bits.map { #"{"message":{"role":"assistant","content":"\#($0)"},"done":false}"# + "\n" }.joined() + last + "\n")
    }

    @Test func putsTheLinesOfAChatTogether() {
        let end = #"{"message":{"role":"assistant","content":""},"done":true,"done_reason":"stop","eval_count":12}"#
        #expect(OllamaClient.summary(status: 200, answer: lines(["## Min", "utes\\n- Sh", "ip."], then: end)) == .success("## Minutes\n- Ship."))
        #expect(OllamaClient.summary(status: 200, answer: lines(["<think>We", "ll.</think>", "- Ship."], then: end)) == .success("- Ship."))
        let cut = #"{"message":{"content":""},"done":true,"done_reason":"length"}"#
        #expect(OllamaClient.summary(status: 200, answer: lines(["## Half"], then: cut)) == .failure(.model(.cutOff)))
    }

    /// Half a summary reads like a whole one.
    @Test func aChatThatBrokeOffIsNoSummary() {
        #expect(OllamaClient.summary(status: 200, answer: lines(["## Half"], then: "")) == .failure(.interrupted("")))
        let odd = #"{"message":{"content":""},"done":true,"done_reason":"unload"}"#
        #expect(OllamaClient.summary(status: 200, answer: lines(["## Half"], then: odd)) == .failure(.interrupted("unload")))
        let crash = #"{"error":"llama runner process no longer running"}"#
        #expect(OllamaClient.summary(status: 200, answer: lines(["## Half"], then: crash))
            == .failure(.status(500, "llama runner process no longer running")))
        guard case .failure(.noSummary) = OllamaClient.summary(status: 200, answer: data("{}")) else {
            Issue.record("Nothing was written")
            return
        }
    }

    @Test func aLineSaysHowFarTheModelIs() {
        #expect(OllamaClient.line(data(#"{"message":{"content":"- Ship."},"done":false}"#)) == .text)
        #expect(OllamaClient.line(data(#"{"message":{"content":"","thinking":"Well."},"done":false}"#)) == .thought)
        #expect(OllamaClient.line(data(#"{"message":{"content":""},"done":false}"#)) == .nothing)
        #expect(OllamaClient.line(data(#"{"models":[]}"#)) == .nothing)
        #expect(OllamaClient.line(data(#"{"message":{"content":"."},"done":true,"done_reason":"stop"}"#)) == .end)
        #expect(OllamaClient.line(data(#"{"error":"llama runner process no longer running"}"#)) == .end)
    }

    @Test func saysWhyThereIsNone() {
        func why(_ status: Int, _ error: String) -> PluginFailure {
            OllamaClient.failure(status: status, answer: data("{\"error\":\"\(error)\"}"))
        }
        #expect(why(400, "the input length exceeds the context length") == .model(.tooLong))
        #expect(why(400, "prompt too long") == .model(.tooLong))
        #expect(why(400, "x does not support chat") == .status(400, "x does not support chat"))
        #expect(why(404, "model not found") == .model(.modelMissing))
        #expect(why(503, "server busy") == .model(.busy))
        #expect(why(500, "out of memory") == .status(500, "out of memory"))
    }
}

/// An Ollama that isn't there: it answers as the real one does and remembers what it was asked.
private actor FakeOllama {
    private let version: String
    private let show: String
    /// Only the first question to a model gets an answer; every other one fails.
    private let answersOnce: Bool
    /// Whether a chat waits for `answerChats()`, so a test decides when a summary goes on, not the clock.
    private var holdsChats: Bool
    private var held: [UUID: CheckedContinuation<Bool, Never>] = [:]
    private(set) var paths: [String] = []
    private(set) var chats: [Data] = []

    init(version: String = "0.12.6", show: String = "{}", answersOnce: Bool = false, holdsChats: Bool = false) {
        self.version = version
        self.show = show
        self.answersOnce = answersOnce
        self.holdsChats = holdsChats
    }

    nonisolated var server: OllamaServer {
        OllamaServer(fetch: { await self.answer($0) })
    }

    /// Answers the chats that wait, and every later one at once.
    func answerChats() {
        holdsChats = false
        let waiting = held.values
        held = [:]
        waiting.forEach { $0.resume(returning: true) }
    }

    /// Waits while chats are held. False when the chat was cancelled.
    private func mayAnswer() async -> Bool {
        guard holdsChats else {
            return !Task.isCancelled
        }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                // Cancelled before it was held: `cancelChat` may have come and gone.
                if Task.isCancelled {
                    continuation.resume(returning: false)
                } else {
                    held[id] = continuation
                }
            }
        } onCancel: {
            Task { await self.cancelChat(id) }
        }
    }

    private func cancelChat(_ id: UUID) {
        held.removeValue(forKey: id)?.resume(returning: false)
    }

    private func answer(_ request: URLRequest) async -> Result<(status: Int, data: Data), PluginFailure> {
        let path = request.url?.path ?? ""
        paths.append(path)
        switch path {
        case "/api/version": return .success((status: 200, data: data("{\"version\":\"\(version)\"}")))
        case "/api/show": return .success((status: 200, data: data(show)))
        case "/api/chat":
            let asked = request.httpBody ?? Data()
            chats.append(asked)
            guard !answersOnce || asked == chats.first else {
                return .success((status: 500, data: data(#"{"error":"out of memory"}"#)))
            }
            guard await mayAnswer() else {
                return .failure(.network("cancelled"))
            }
            return .success((status: 200, data: data(#"{"message":{"content":"- Ship."},"done_reason":"stop"}"#)))
        default: return .success((status: 200, data: data("{}")))
        }
    }
}

private final class Steps: Sendable {
    private let told = OSAllocatedUnfairLock(initialState: [SummaryStep?]())
    private let free: OSAllocatedUnfairLock<Bool>

    init(isFree: Bool = true) {
        free = OSAllocatedUnfairLock(initialState: isFree)
    }

    var all: [SummaryStep?] { told.withLock { $0 } }
    var run: SummaryRun {
        SummaryRun(progress: { step in self.told.withLock { $0.append(step) } }, macIsFree: { self.free.withLock { $0 } })
    }

    func freeTheMac() {
        free.withLock { $0 = true }
    }
}

@Suite struct OllamaSummaryTests {
    private let turns = CLITurns()
    private let memory = OllamaMemory()

    private func summary(_ ollama: FakeOllama, run: SummaryRun, values: [PluginValue: String] = PluginSample.values(.english)) -> OllamaSummary {
        var summary = OllamaSummary(connection: OllamaConnection(model: "gemma4:12b"), values: values, run: run)
        summary.server = ollama.server
        summary.turns = turns
        summary.memory = memory
        summary.pause = .milliseconds(5)
        return summary
    }

    /// The minute is only for a test that would never end: a busy Mac can take many seconds for a step.
    private func wait(until isTrue: @Sendable () async -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
        let end = ContinuousClock.now + .seconds(60)
        while await !isTrue() {
            guard ContinuousClock.now < end else {
                Issue.record("Waited a minute for nothing", sourceLocation: sourceLocation)
                return
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func writesAShortMeetingInOnePassAndFreesTheMemory() async {
        let ollama = FakeOllama()
        #expect(await summary(ollama, run: SummaryRun()).make() == .success("- Ship."))
        #expect(await ollama.paths == ["/api/version", "/api/show", "/api/chat", "/api/generate"])
        #expect(await !turns.isBusy)
    }

    @Test func aTestWaitsForNothingAndKeepsTheModelLoaded() async {
        let ollama = FakeOllama()
        #expect(await turns.takeUnlessCancelled())
        let run = SummaryRun(isTest: true, macIsFree: { false })
        #expect(await summary(ollama, run: run).make() == .success("- Ship."))
        #expect(await ollama.paths == ["/api/version", "/api/show", "/api/chat"])
    }

    @Test func aMeetingNeverGoesToTheCloudOrToAnOldOllama() async {
        let cloud = FakeOllama(show: #"{"remote_host":"https://ollama.com:443","remote_model":"big"}"#)
        #expect(await summary(cloud, run: SummaryRun()).make() == .failure(.model(.modelMissing)))
        #expect(await cloud.chats.isEmpty)
        let old = FakeOllama(version: "0.12.5")
        #expect(await summary(old, run: SummaryRun()).make() == .failure(.model(.ollamaOutdated("0.12.5"))))
        #expect(await old.paths == ["/api/version"])
        let small = FakeOllama(show: #"{"model_info":{"general.architecture":"a","a.context_length":2048}}"#)
        #expect(await summary(small, run: SummaryRun()).make() == .failure(.model(.tooLong)))
        #expect(await small.chats.isEmpty)
    }

    @Test func noModelAsksNothing() async {
        #expect(await OllamaClient.summarize(OllamaConnection(), values: [:], run: SummaryRun()) == .failure(.model(.noModel)))
    }

    @Test func anOllamaThatIsNotThereOrTooSlowIsSaidSo() async {
        let gone = OllamaServer(fetch: { _ in .failure(.network("Could not connect to the server.")) })
        #expect(await gone.problem() == .model(.ollamaNotRunning))
        let slow = OllamaServer(fetch: { _ in .failure(.timedOut) })
        let answer = await slow.ask(OllamaClient.request("/api/chat", timeout: OllamaClient.summaryTimeout))
        guard case .failure(let failure) = answer else {
            Issue.record("No answer came")
            return
        }
        #expect(failure == .model(.timedOut(seconds: 900)))
    }

    @Test func waitsWhileTheMacIsBusy() async {
        let ollama = FakeOllama()
        let steps = Steps(isFree: false)
        let writing = Task { await summary(ollama, run: steps.run).make() }
        await wait { steps.all.contains(.waiting) }
        #expect(await ollama.chats.isEmpty)
        steps.freeTheMac()
        #expect(await writing.value == .success("- Ship."))
        #expect(steps.all == [nil, .waiting, nil])
    }

    @Test func oneSummaryAtATimeAndTheLastOneFreesTheMemory() async {
        let ollama = FakeOllama(holdsChats: true)
        let steps = Steps()
        let first = Task { await summary(ollama, run: SummaryRun()).make() }
        await wait { await ollama.chats.count == 1 }
        let second = Task { await summary(ollama, run: steps.run).make() }
        await wait { await turns.hasWaiting }
        #expect(steps.all == [.waiting])
        #expect(await ollama.chats.count == 1)
        await ollama.answerChats()
        #expect(await first.value == .success("- Ship."))
        #expect(await second.value == .success("- Ship."))
        #expect(await ollama.paths.filter { $0 == "/api/generate" }.count == 1)
        #expect(await ollama.paths.last == "/api/generate")
    }

    @Test func aCancelledSummaryStopsAndFreesTheMemory() async {
        let ollama = FakeOllama(holdsChats: true)
        let writing = Task { await summary(ollama, run: SummaryRun()).make() }
        await wait { await ollama.chats.count == 1 }
        writing.cancel()
        _ = await writing.value
        #expect(await ollama.paths.last == "/api/generate")
        #expect(await !turns.isBusy)
    }

    @Test func aCancelledSummaryLeavesTheLine() async {
        let ollama = FakeOllama()
        #expect(await turns.takeUnlessCancelled())
        let writing = Task { await summary(ollama, run: SummaryRun()).make() }
        await wait { await turns.hasWaiting }
        writing.cancel()
        _ = await writing.value
        #expect(await !turns.hasWaiting)
        #expect(await ollama.paths.isEmpty)
        // The turn is still the first one's to give.
        #expect(await turns.isBusy)
        await turns.give()
        #expect(await turns.takeUnlessCancelled())
    }

    /// The one behind left the line while the first was still writing: the first frees the memory.
    @Test func theLastOneLeftFreesTheMemoryWhenTheNextIsCancelled() async {
        let ollama = FakeOllama(holdsChats: true)
        let first = Task { await summary(ollama, run: SummaryRun()).make() }
        await wait { await ollama.chats.count == 1 }
        let second = Task { await summary(ollama, run: SummaryRun()).make() }
        await wait { await turns.hasWaiting }
        second.cancel()
        _ = await second.value
        await ollama.answerChats()
        #expect(await first.value == .success("- Ship."))
        #expect(await ollama.chats.count == 1)
        #expect(await ollama.paths.last == "/api/generate")
        #expect(await !turns.isBusy)
    }

    /// Whoever ends learns in one step whether the turn went on, so nobody can leave the line in between.
    @Test func theTurnGoesToTheNextOrStaysWithTheOneWhoHasIt() async {
        #expect(await turns.takeUnlessCancelled())
        #expect(await !turns.giveToNext())
        #expect(await turns.isBusy)
        let next = Task { await turns.takeUnlessCancelled() }
        await wait { await turns.hasWaiting }
        #expect(await turns.giveToNext())
        #expect(await next.value)
        #expect(await turns.isBusy)
        #expect(await !turns.hasWaiting)
        await turns.give()
        #expect(await !turns.isBusy)
    }

    /// An hour of short lines.
    private var longMeeting: [PluginValue: String] {
        var values = PluginSample.values(.english)
        let lines = (0..<240).map { index in
            let time = String(format: "%02d:%02d:%02d", index / 240, index / 4 % 60, index % 4 * 15)
            return "[\(time)] Mina: We talked about item \(index) and settled what it takes to finish it by Friday."
        }
        values[.timedTranscript] = lines.joined(separator: "\n")
        values[.transcript] = lines.map { String($0.dropFirst(11)) }.joined(separator: "\n")
        return values
    }

    /// A long meeting that failed on the way goes on where it stopped.
    @Test func anAnswerIsNotAskedForAgainAfterAFailure() async throws {
        let ollama = FakeOllama(answersOnce: true)
        let values = longMeeting
        #expect(LongSummary.isLong(values))
        _ = await summary(ollama, run: SummaryRun(), values: values).make()
        let asked = await ollama.chats
        let first = try #require(asked.first)
        #expect(asked.count > 1)
        _ = await summary(ollama, run: SummaryRun(), values: values).make()
        let again = await ollama.chats.dropFirst(asked.count)
        #expect(!again.isEmpty)
        #expect(!again.contains(first))
    }

    /// Notes without a heading can't be read, so they are asked for twice. The next try doesn't go by the
    /// last answer, which was no use either.
    @Test func anAnswerThatWasNoUseIsAskedForAgain() async {
        let ollama = FakeOllama()
        guard case .failure(.noSummary) = await summary(ollama, run: SummaryRun(), values: longMeeting).make() else {
            Issue.record("Those notes can't be read")
            return
        }
        #expect(await ollama.chats.count == 2)
        _ = await summary(ollama, run: SummaryRun(), values: longMeeting).make()
        #expect(await ollama.chats.count == 3)
        // Every part of a summary has the same room, or the model would load again.
        let rooms = await ollama.chats.compactMap { chat in
            ((try? JSONSerialization.jsonObject(with: chat)) as? [String: Any])?["options"] as? [String: Any]
        }
        #expect(rooms.compactMap { $0["num_ctx"] as? Int } == [16_384, 16_384, 16_384])
    }
}

@Suite struct OllamaMemoryTests {
    private func question(_ user: String, context: Int = 16_384) -> OllamaQuestion {
        OllamaQuestion(model: "a", context: context, prompt: ModelPrompt(system: "", user: user, maxTokens: 10))
    }

    @Test func remembersAnswersUntilTheyAreForgotten() async {
        let memory = OllamaMemory()
        await memory.keep("one", for: question("1"))
        await memory.keep("two", for: question("2"))
        #expect(await memory.answer(to: question("1")) == "one")
        #expect(await memory.answer(to: question("1", context: 8_192)) == nil)
        await memory.forget([question("1")])
        #expect(await memory.answer(to: question("1")) == nil)
        #expect(await memory.answer(to: question("2")) == "two")
    }

    @Test func aModelIsFreedBeforeItHoldsMoreThanItsRoom() async {
        let memory = OllamaMemory()
        // The first question always goes, however long.
        #expect(await !memory.isFull("a", asking: 120, room: 100))
        #expect(await memory.isFull("a", asking: 40, room: 100))
        #expect(await !memory.isFull("a", asking: 60, room: 100))
        #expect(await !memory.isFull("b", asking: 60, room: 100))
        #expect(await memory.isFull("a", asking: 1, room: 100))
        #expect(await memory.takeLoaded() == ["a", "b"])
        // Freed at the end of a summary: the next one starts anew.
        #expect(await !memory.isFull("a", asking: 100, room: 100))
    }

    @Test func theOldestAnswerGoesFirst() async {
        let memory = OllamaMemory()
        for index in 0...OllamaMemory.limit {
            await memory.keep("\(index)", for: question("\(index)"))
        }
        #expect(await memory.answer(to: question("0")) == nil)
        #expect(await memory.answer(to: question("1")) == "1")
        #expect(await memory.answer(to: question("\(OllamaMemory.limit)")) == "\(OllamaMemory.limit)")
    }
}
