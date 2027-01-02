import Foundation
import Synchronization
import Testing
@testable import TactCore

/// Answers that come piece by piece, as server-sent events.
@Suite struct ModelStreamTests {
    private func read(_ service: ModelService, _ pieces: String...) -> Result<String, PluginFailure> {
        let events = pieces.map { "data: \($0)\n\n" }.joined()
        return ModelClient.summary(service, status: 200, answer: Data(events.utf8))
    }

    /// Some of the text, in the format every service but Claude has.
    private func wrote(_ text: String) -> String {
        #"{"choices":[{"index":0,"delta":{"content":"\#(text)"},"finish_reason":null}]}"#
    }

    private func ended(_ word: String) -> String {
        #"{"choices":[{"index":0,"delta":{},"finish_reason":"\#(word)"}]}"#
    }

    private func claudeWrote(_ text: String) -> String {
        #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"\#(text)"}}"#
    }

    private func claudeEnded(_ word: String) -> String {
        #"{"type":"message_delta","delta":{"stop_reason":"\#(word)","stop_sequence":null},"usage":{"output_tokens":15}}"#
    }

    @Test func putsClaudesPiecesTogetherWithoutItsThinking() {
        let answer = """
        event: message_start
        data: {"type":"message_start","message":{"type":"message","role":"assistant","content":[],"stop_reason":null}}

        event: content_block_start
        data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}}

        event: ping
        data: {"type":"ping"}

        event: content_block_delta
        data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"Well."}}

        event: content_block_start
        data: {"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}

        event: content_block_delta
        data: \(claudeWrote("## 요"))

        event: content_block_delta
        data: \(claudeWrote("약\\n- 결제 오류 수정"))

        event: message_delta
        data: \(claudeEnded("end_turn"))

        event: message_stop
        data: {"type":"message_stop"}

        """
        #expect(ModelClient.summary(.claude, status: 200, answer: Data(answer.utf8)) == .success("## 요약\n- 결제 오류 수정"))
    }

    @Test func putsTheOthersPiecesTogether() {
        let role = #"{"choices":[{"index":0,"delta":{"role":"assistant","content":""},"finish_reason":null}]}"#
        let usage = #"{"choices":[],"usage":{"total_tokens":20}}"#
        for service in ModelService.allCases where service != .claude {
            #expect(read(service, role, wrote("요"), wrote("약"), ended("stop"), usage, "[DONE]") == .success("요약"))
        }
        // The last piece can have some of the text too, and a local model's thinking is cut out as before.
        let last = #"{"choices":[{"delta":{"content":"약"},"finish_reason":"stop"}]}"#
        #expect(read(.custom, wrote("<think>음"), wrote("</think>요"), last) == .success("요약"))
    }

    @Test func linesThatHoldNothingAreLeftOut() {
        let answer = ": OPENROUTER PROCESSING\r\n\r\nid: 1\r\ndata: \(wrote("요"))\r\n\r\n: keep-alive\r\n\r\n"
            + "data:\(wrote("약"))\r\n\r\ndata: \(ended("stop"))\r\n\r\ndata: [DONE]"
        #expect(ModelClient.summary(.openrouter, status: 200, answer: Data(answer.utf8)) == .success("요약"))
        // In a text this ends a line for some readers, but not in what the services send.
        #expect(read(.openai, wrote("a\u{2028}b"), ended("stop")) == .success("a\u{2028}b"))
    }

    @Test func aTextThatBrokeOffIsNoSummary() {
        #expect(read(.claude, claudeWrote("반쪽")) == .failure(.interrupted("")))
        #expect(read(.openai, wrote("반쪽")) == .failure(.interrupted("")))
        #expect(read(.custom, wrote("반쪽")) == .failure(.interrupted("")))
        guard case .failure(.noSummary) = read(.openai, #"{"choices":[]}"#) else {
            Issue.record("Nothing was written")
            return
        }
    }

    @Test func onlyAnEndTactKnowsIsAnEnd() {
        let endings: [String: PluginFailure] = [
            "length": .model(.cutOff), "max_tokens": .model(.cutOff), "content_filter": .model(.declined), "refusal": .model(.declined),
            "model_context_window_exceeded": .model(.tooLong), "pause_turn": .interrupted("pause_turn"), "aborted": .interrupted("aborted"),
            "insufficient_system_resource": .said(.model(.busy), "insufficient_system_resource"),
        ]
        for (word, failure) in endings {
            #expect(read(.deepseek, wrote("반쪽"), ended(word), "[DONE]") == .failure(failure))
            #expect(read(.claude, claudeWrote("반쪽"), claudeEnded(word)) == .failure(failure))
        }
        #expect(read(.claude, claudeWrote("요약"), claudeEnded("stop_sequence")) == .success("요약"))
    }

    /// Some servers of the user's own only say that it is over, not how.
    @Test func doneIsAnEndWhereNoOtherCame() {
        #expect(read(.custom, wrote("요약"), "[DONE]") == .success("요약"))
        #expect(read(.custom, wrote("반쪽"), ended("length"), "[DONE]") == .failure(.model(.cutOff)))
        // The services always say how.
        for service in [ModelService.openai, .gemini, .deepseek, .openrouter] {
            #expect(read(service, wrote("반쪽"), "[DONE]") == .failure(.interrupted("")))
        }
    }

    /// An answer that came whole without a word on its end: a service is expected to say one.
    @Test func aWholeAnswerWithoutAnEndIsOnlyTakenFromTheUsersOwnServer() {
        let whole = Data(#"{"choices":[{"message":{"content":"요약"}}]}"#.utf8)
        #expect(ModelClient.summary(.custom, status: 200, answer: whole) == .success("요약"))
        #expect(ModelClient.summary(.openai, status: 200, answer: whole) == .failure(.interrupted("")))
    }

    @Test func anErrorHalfwayIsReadAsTheStatusItWouldHaveHad() {
        func claude(_ type: String) -> Result<String, PluginFailure> {
            read(.claude, claudeWrote("반쪽"), #"{"type":"error","error":{"type":"\#(type)","message":"Sorry"}}"#)
        }
        #expect(claude("overloaded_error") == .failure(.said(.model(.busy), "Sorry")))
        #expect(claude("rate_limit_error") == .failure(.said(.model(.busy), "Sorry")))
        #expect(claude("api_error") == .failure(.status(500, "Sorry")))
        let gone = #"{"error":{"code":502,"message":"Gone"},"choices":[{"delta":{"content":""},"finish_reason":"error"}]}"#
        #expect(read(.openrouter, wrote("반쪽"), gone) == .failure(.status(502, "Gone")))
        let server = #"{"error":{"type":"server_error","message":"Sorry","code":null}}"#
        #expect(read(.openai, wrote("반쪽"), server) == .failure(.status(500, "Sorry")))
    }

    /// A custom server's own words, before the end that it says all the same.
    @Test func anErrorInWordsOnlyIsOneToo() {
        let words = #"{"error":"out of memory"}"#
        #expect(read(.custom, wrote("반쪽"), words, "[DONE]") == .failure(.status(200, "out of memory")))
        #expect(read(.custom, wrote("요약"), #"{"error":"","choices":[]}"#, "[DONE]") == .success("요약"))
    }

    private func line(_ line: String, _ service: ModelService) -> AnswerLine {
        ModelAnswer.line(Data((line + "\n").utf8), from: service)
    }

    @Test func aLineWithSomeOfTheSummaryIsText() {
        #expect(line("data: " + claudeWrote("요"), .claude) == .text)
        #expect(line("data:" + wrote("요") + "\r", .gemini) == .text)
    }

    /// A model that thinks is at work, however its service calls that.
    @Test func aThoughtIsNoTextButAStep() {
        for thought in [#""reasoning_content":"음""#, #""reasoning":"음""#, #""content":"","reasoning_details":[{"type":"reasoning.encrypted"}]"#] {
            #expect(line(#"data: {"choices":[{"delta":{\#(thought)}}]}"#, .openrouter) == .thought)
        }
        #expect(line("data: " + ended("stop"), .openai) == .thought)
        #expect(line(#"data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"음"}}"#, .claude) == .thought)
        #expect(line("data: " + claudeEnded("end_turn"), .claude) == .thought)
    }

    @Test func aSignOfLifeIsNothing() {
        for service in ModelService.allCases {
            for sign in ["", ": keep-alive", "event: ping", #"data: {"type":"ping"}"#, #"data: {"choices":[]}"#] {
                #expect(line(sign, service) == .nothing)
            }
        }
        #expect(line(#"data: {"choices":[{"delta":{"role":"assistant","content":"","reasoning":null}}]}"#, .openai) == .nothing)
        // What is no event is the answer of a server that gives it whole.
        #expect(line(#"{"choices":[{"message":{"content":"요약"}}]}"#, .custom) == .nothing)
    }

    @Test func everyServiceHasALastEvent() {
        #expect(line("data: [DONE]", .openai) == .end)
        #expect(line("data: [DONE]\r", .custom) == .end)
        #expect(line(#"data: {"type":"message_stop"}"#, .claude) == .end)
        // Nothing comes after an error either.
        #expect(line(#"data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#, .claude) == .end)
        #expect(line(#"data: {"error":"out of memory"}"#, .custom) == .end)
    }
}

/// A service that isn't there. It answers one request after the other and remembers how each was asked.
private final class FakeService: Sendable {
    private struct State: Sendable {
        var answers: [(status: Int, data: Data)]
        var streamed: [Bool] = []
    }

    private let state: Mutex<State>

    init(_ answers: [(status: Int, body: String)]) {
        state = Mutex(State(answers: answers.map { (status: $0.status, data: Data($0.body.utf8)) }))
    }

    /// For each request, whether it asked for an answer that comes while it is written.
    var streamed: [Bool] { state.withLock { $0.streamed } }

    func answer(_ request: URLRequest) -> Result<(status: Int, data: Data), PluginFailure> {
        let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any]
        let streams = body?["stream"] as? Bool == true
        return state.withLock { state in
            state.streamed.append(streams)
            return state.answers.isEmpty ? .failure(.network("Asked too often")) : .success(state.answers.removeFirst())
        }
    }
}

@Suite struct ModelStreamRefusalTests {
    private let whole = #"{"choices":[{"message":{"content":"요약"},"finish_reason":"stop"}]}"#

    private func summarize(_ service: FakeService) async -> Result<String, PluginFailure> {
        await ModelClient.summarize(ModelConnection(service: .openai, model: "m1", text: "{{transcript}}"), key: "secret",
                                    values: [.transcript: "민지: 안녕하세요"], timeout: 60) { request, _ in service.answer(request) }
    }

    private func refusal(param: String) -> String {
        #"{"error":{"message":"Your organization must be verified to stream this model.","type":"invalid_request_error","#
            + #""param":"\#(param)","code":"unsupported_value"}}"#
    }

    @Test func anAnswerIsReadWhileItIsWritten() async {
        let pieces = "data: {\"choices\":[{\"delta\":{\"content\":\"요약\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n"
        let service = FakeService([(status: 200, body: pieces)])
        #expect(await summarize(service) == .success("요약"))
        #expect(service.streamed == [true])
    }

    /// OpenAI doesn't stream its newer models to every account.
    @Test func anAccountThatGetsNoStreamIsAskedForTheWhole() async {
        let service = FakeService([(status: 400, body: refusal(param: "stream")), (status: 200, body: whole)])
        #expect(await summarize(service) == .success("요약"))
        #expect(service.streamed == [true, false])
    }

    @Test func noOtherRefusalIsAskedAgain() async {
        let service = FakeService([(status: 400, body: refusal(param: "model")), (status: 200, body: whole)])
        #expect(await summarize(service) == .failure(.status(400, "Your organization must be verified to stream this model.")))
        #expect(service.streamed == [true])
        // Refused once more, it isn't asked a third time.
        let stubborn = FakeService([(status: 400, body: refusal(param: "stream")), (status: 400, body: refusal(param: "stream")),
                                    (status: 200, body: whole)])
        #expect(await summarize(stubborn) == .failure(.status(400, "Your organization must be verified to stream this model.")))
        #expect(stubborn.streamed == [true, false])
    }

    @Test func aWholeAnswerInsteadOfAStreamIsReadToo() async {
        let service = FakeService([(status: 200, body: whole)])
        #expect(await summarize(service) == .success("요약"))
        #expect(service.streamed == [true])
    }
}
