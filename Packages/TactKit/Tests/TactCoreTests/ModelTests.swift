import Foundation
import Testing
@testable import TactCore

@Suite struct ModelConnectionTests {
    @Test func aFileWrittenByHandGetsWhatIsMissing() throws {
        let empty = try JSONDecoder().decode(ModelConnection.self, from: Data("{}".utf8))
        #expect(empty == ModelConnection())
        #expect(empty.service == .claude)
        #expect(empty.model.isEmpty)
        let some = try JSONDecoder().decode(ModelConnection.self, from: Data(#"{"service":"gemini","model":"gemini-x"}"#.utf8))
        #expect(some == ModelConnection(service: .gemini, model: "gemini-x"))
        let saved = try JSONEncoder().encode(some)
        #expect(try JSONDecoder().decode(ModelConnection.self, from: saved) == some)
    }

    @Test func eachServiceHasItsOwnKeyAndHost() {
        let hosts: [ModelService: String] = [
            .claude: "api.anthropic.com", .openai: "api.openai.com", .gemini: "generativelanguage.googleapis.com",
            .deepseek: "api.deepseek.com", .openrouter: "openrouter.ai", .custom: "llm.example.com",
        ]
        for service in ModelService.allCases {
            // The server is only for the user's own: it never moves another service's key.
            let connection = ModelConnection(service: service, server: "https://LLM.example.com/v1")
            #expect(connection.host == hosts[service])
            #expect(connection.keyName == (service == .custom ? "custom llm.example.com" : service.rawValue))
        }
        #expect(Set(ModelService.allCases.map { ModelConnection(service: $0).keyName }).count == ModelService.allCases.count)
        #expect(ModelConnection(service: .custom).host == nil)
        #expect(ModelService.openrouter.name == "OpenRouter")
        #expect(ModelService.custom.name.isEmpty)
    }

    @Test func eachServerOfTheUsersOwnHasItsOwnKey() {
        func name(_ server: String) -> String {
            ModelConnection(service: .custom, server: server).keyName
        }
        #expect(name("http://localhost:1234/v1") == "custom localhost:1234")
        #expect(name(" http://LOCALHOST:1234/other/chat/completions ") == name("http://localhost:1234/v1"))
        #expect(name("http://localhost:4321/v1") != name("http://localhost:1234/v1"))
        #expect(name("https://llm.example.com:8443/v1") != name("https://llm.example.com/v1"))
        #expect(name("https://other.example.com/v1") != name("https://llm.example.com/v1"))
        for server in ["", "https://", "llm.example.com", "http://llm.example.com/v1"] {
            #expect(name(server) == "custom")
        }
    }

    @Test func testAgainOnlyWhenServiceServerOrModelChanges() {
        let old = ModelConnection(service: .custom, server: "http://localhost:1234/v1", model: "m1", modelName: "One", text: "a")
        var new = old
        new.text = "b"
        new.modelName = "Uno"
        new.model = " m1 "
        #expect(!new.needsTest(after: old))
        new.model = "m2"
        #expect(new.needsTest(after: old))
        new = old
        new.server = "http://localhost:4321/v1"
        #expect(new.needsTest(after: old))
        new = old
        new.service = .openai
        #expect(new.needsTest(after: old))
    }

    @Test func checksTheUsersOwnAddress() {
        func base(_ server: String) -> Result<String, PluginFailure> {
            ModelConnection(service: .custom, server: server).base().map(\.absoluteString)
        }
        #expect(base(" http://localhost:1234/v1/ ") == .success("http://localhost:1234/v1"))
        #expect(base("http://127.0.0.1:1234/v1//") == .success("http://127.0.0.1:1234/v1"))
        #expect(base("https://llm.example.com") == .success("https://llm.example.com"))
        #expect(base("https://llm.example.com/v1/chat/completions") == .success("https://llm.example.com/v1"))
        #expect(base("https://llm.example.com/v1/chat/completions/") == .success("https://llm.example.com/v1"))
        #expect(base("http://llm.example.com/v1") == .failure(.insecureAddress))
        for server in ["", "llm.example.com", "ftp://llm.example.com", "https://user:pw@llm.example.com",
                       "https://llm.example.com/v1?key=1", "https://llm.example.com/#x"] {
            #expect(base(server) == .failure(.invalidAddress))
        }
    }

    @Test func standardTextAsksForMinutesThenGivesTheMeeting() {
        for language in AppLanguage.allCases {
            let text = ModelConnection.standardText(language)
            #expect(text.hasPrefix(SummaryPrompt.instructions))
            #expect(text.hasSuffix("<transcript>\n{{transcript}}\n</transcript>"))
        }
    }
}

@Suite struct ModelRequestTests {
    private let values: [PluginValue: String] = [.title: "주간 회의", .transcript: "민지: 안녕하세요"]

    private func made(_ service: ModelService, key: String = "secret", model: String = "m1") throws -> URLRequest {
        let connection = ModelConnection(service: service, server: "http://localhost:1234/v1", model: model, modelName: "Shown",
                                         text: "{{title}}\n{{transcript}}")
        return try ModelClient.request(connection, key: key, values: values, timeout: 90).get()
    }

    private func body(_ request: URLRequest) throws -> [String: Any] {
        let sent = try #require(request.httpBody)
        return try #require(JSONSerialization.jsonObject(with: sent) as? [String: Any])
    }

    @Test func asksClaudeInItsOwnFormat() throws {
        let request = try made(.claude)
        #expect(request.url?.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(request.httpMethod == "POST")
        #expect(request.timeoutInterval == 90)
        #expect(request.value(forHTTPHeaderField: "x-api-key") == "secret")
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        let json = try body(request)
        // Nothing else: temperature, top_p, top_k and thinking are refused.
        #expect(Set(json.keys) == ["model", "max_tokens", "messages", "stream"])
        #expect(json["stream"] as? Bool == true)
        #expect(json["model"] as? String == "m1")
        #expect(json["max_tokens"] as? Int == 32000)
        #expect(json["messages"] as? [[String: String]] == [["role": "user", "content": "주간 회의\n민지: 안녕하세요"]])
    }

    @Test func asksEveryOtherServiceInOpenAIsFormat() throws {
        let addresses: [ModelService: String] = [
            .openai: "https://api.openai.com/v1/chat/completions",
            .gemini: "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions",
            .deepseek: "https://api.deepseek.com/chat/completions",
            .openrouter: "https://openrouter.ai/api/v1/chat/completions",
            .custom: "http://localhost:1234/v1/chat/completions",
        ]
        for (service, address) in addresses {
            let request = try made(service)
            #expect(request.url?.absoluteString == address)
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
            #expect(request.value(forHTTPHeaderField: "x-api-key") == nil)
            #expect(request.value(forHTTPHeaderField: "anthropic-version") == nil)
            let json = try body(request)
            let common: Set<String> = ["model", "messages", "stream"]
            #expect(Set(json.keys) == (service == .openai ? common.union(["store"]) : common))
            #expect(json["model"] as? String == "m1")
            #expect(json["stream"] as? Bool == true)
            #expect(json["messages"] as? [[String: String]] == [["role": "user", "content": "주간 회의\n민지: 안녕하세요"]])
        }
        #expect(try body(made(.openai))["store"] as? Bool == false)
    }

    @Test func canAskForTheWholeAnswerAtOnce() throws {
        let request = try ModelClient.request(ModelConnection(service: .openai, model: "m1"), key: "k", values: values, timeout: 90,
                                              streams: false).get()
        #expect(try body(request)["stream"] as? Bool == false)
    }

    @Test func leavesTheKeyOutWhenThereIsNone() throws {
        for key in ["", " \n"] {
            #expect(try made(.custom, key: key).value(forHTTPHeaderField: "Authorization") == nil)
            #expect(try made(.claude, key: key).value(forHTTPHeaderField: "x-api-key") == nil)
        }
        #expect(try made(.openai, key: "secret\n").value(forHTTPHeaderField: "Authorization") == "Bearer secret")
    }

    @Test func sendsNothingWithoutAModel() {
        for model in ["", "  "] {
            #expect(throws: PluginFailure.model(.noModel)) { try made(.claude, model: model) }
        }
    }

    @Test func asksForTheListWithTheKeyInTheHeaderOnly() throws {
        let claude = try ModelClient.modelsRequest(ModelConnection(), key: "secret").get()
        #expect(claude.url?.absoluteString == "https://api.anthropic.com/v1/models?limit=1000")
        #expect(claude.httpMethod == "GET")
        #expect(claude.httpBody == nil)
        #expect(claude.value(forHTTPHeaderField: "x-api-key") == "secret")
        #expect(claude.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
        let gemini = try ModelClient.modelsRequest(ModelConnection(service: .gemini), key: "secret").get()
        #expect(gemini.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/openai/models")
        #expect(gemini.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
        #expect(throws: PluginFailure.invalidAddress) {
            try ModelClient.modelsRequest(ModelConnection(service: .custom), key: "secret").get()
        }
    }
}

@Suite struct ModelAnswerTests {
    private func read(_ service: ModelService, _ body: String, status: Int = 200) -> Result<String, PluginFailure> {
        ModelClient.summary(service, status: status, answer: Data(body.utf8))
    }

    private func isNoSummary(_ result: Result<String, PluginFailure>) -> Bool {
        if case .failure(.noSummary) = result {
            return true
        }
        return false
    }

    @Test func readsClaudesTextAfterItsThinking() {
        let answer = ###"{"content":[{"type":"thinking","thinking":"","signature":"x"},{"type":"text","text":"## 요약\n"},"###
            + #"{"type":"text","text":"- 결제 오류 수정 "}],"stop_reason":"end_turn"}"#
        #expect(read(.claude, answer) == .success("## 요약\n- 결제 오류 수정"))
    }

    @Test func neverKeepsAnAnswerClaudeDidNotFinish() {
        func ended(_ reason: String) -> Result<String, PluginFailure> {
            read(.claude, #"{"content":[{"type":"text","text":"반쪽"}],"stop_reason":"\#(reason)"}"#)
        }
        #expect(ended("max_tokens") == .failure(.model(.cutOff)))
        #expect(ended("refusal") == .failure(.model(.declined)))
        #expect(ended("model_context_window_exceeded") == .failure(.model(.tooLong)))
    }

    @Test func readsAStringOrParts() {
        #expect(read(.openai, #"{"choices":[{"message":{"content":" 요약 "},"finish_reason":"stop"}]}"#) == .success("요약"))
        let parts = #"{"choices":[{"message":{"content":[{"type":"text","text":"요"},{"type":"text","text":"약"}]}}]}"#
        #expect(read(.custom, parts) == .success("요약"))
        #expect(read(.openai, #"{"choices":[{"message":{"content":"반쪽"},"finish_reason":"length"}]}"#) == .failure(.model(.cutOff)))
        #expect(read(.gemini, #"{"choices":[{"message":{},"finish_reason":"content_filter"}]}"#) == .failure(.model(.declined)))
    }

    @Test func leavesOutALocalModelsThinking() {
        let answer = #"{"choices":[{"message":{"content":"<think>\n음\n</think>\n\n요약"},"finish_reason":"stop"}]}"#
        #expect(read(.custom, answer) == .success("요약"))
        #expect(ModelClient.withoutThinking("요약 <think>a</think>") == "요약 <think>a</think>")
        // Some servers leave out where the thinking starts.
        #expect(read(.custom, #"{"choices":[{"message":{"content":"음\n</think>\n\n요약"}}]}"#) == .success("요약"))
        #expect(isNoSummary(read(.custom, #"{"choices":[{"message":{"content":"음</think>"}}]}"#)))
        #expect(isNoSummary(read(.custom, #"{"choices":[{"message":{"content":"<think>음"}}]}"#)))
    }

    @Test func anAnswerWithNoTextIsNoSummary() {
        #expect(read(.claude, "hello") == .failure(.noSummary("hello")))
        #expect(read(.claude, String(repeating: "a", count: 3000)) == .failure(.noSummary(String(repeating: "a", count: 2000))))
        for body in ["{}", "[]", #"{"choices":[]}"#, #"{"choices":[{"message":{"content":null}}]}"#,
                     #"{"choices":[{"message":{"content":"  "}}]}"#] {
            #expect(isNoSummary(read(.openai, body)))
        }
        #expect(isNoSummary(read(.claude, #"{"content":[{"type":"thinking","thinking":"음"}],"stop_reason":"end_turn"}"#)))
    }

    @Test func readsWhatAStatusMeans() {
        func failure(_ status: Int, _ body: String = "") -> Result<String, PluginFailure> {
            read(.openai, body, status: status)
        }
        #expect(failure(401) == .failure(.refused))
        #expect(failure(403) == .failure(.forbidden))
        #expect(failure(404) == .failure(.model(.modelMissing)))
        #expect(failure(402) == .failure(.model(.noCredit)))
        #expect(failure(302) == .failure(.redirected))
        for status in [429, 503, 529] {
            #expect(failure(status) == .failure(.model(.busy)))
            #expect(failure(status, #"{"error":{"message":"Slow down"}}"#) == .failure(.said(.model(.busy), "Slow down")))
        }
        let quota = PluginFailure.said(.model(.noCredit), "Quota")
        #expect(failure(429, #"{"error":{"message":"Quota","type":"insufficient_quota"}}"#) == .failure(quota))
        #expect(failure(429, #"{"error":{"message":"Quota","code":"insufficient_quota"}}"#) == .failure(quota))
        #expect(failure(500, #"{"error":{"message":"Oops"}}"#) == .failure(.status(500, "Oops")))
        #expect(failure(500, #"{"error":"Oops"}"#) == .failure(.status(500, "Oops")))
        #expect(failure(502, "<html>") == .failure(.status(502, "<html>")))
        #expect(failure(500, String(repeating: "a", count: 3000)) == .failure(.status(500, String(repeating: "a", count: 2000))))
    }

    @Test func readsWhatABadRequestWasAbout() {
        /// Whether this message is taken for that failure, and kept with it.
        func isAbout(_ failure: ModelFailure, _ message: String, of service: ModelService = .claude, status: Int = 400) -> Bool {
            read(service, #"{"error":{"type":"invalid_request_error","message":"\#(message)"}}"#, status: status)
                == .failure(.said(.model(failure), message))
        }
        #expect(isAbout(.noCredit, "Your credit balance is too low to access the Anthropic API."))
        #expect(isAbout(.tooLong, "prompt is too long: 1200000 tokens > 1000000 maximum"))
        #expect(isAbout(.tooLong, "prompt is too long", status: 413))
        #expect(isAbout(.tooLong, "This model's maximum context length is 131072 tokens.", of: .deepseek))
        #expect(isAbout(.modelMissing, "Model Not Exist", of: .deepseek))
        #expect(isAbout(.modelMissing, "a/b is not a valid model ID", of: .openrouter))
        #expect(read(.claude, #"{"error":{"message":"messages: required"}}"#, status: 400) == .failure(.status(400, "messages: required")))
        let long = #"{"error":{"message":"Too many tokens","code":"context_length_exceeded"}}"#
        #expect(read(.openai, long, status: 400) == .failure(.said(.model(.tooLong), "Too many tokens")))
        // Gemini puts its errors in a list.
        let key = #"[{"error":{"code":400,"message":"API key not valid. Please pass a valid API key.","status":"INVALID_ARGUMENT"}}]"#
        #expect(read(.gemini, key, status: 400) == .failure(.refused))
    }

    @Test func readsAnErrorOpenRouterSendsAsASuccess() {
        func said(_ error: String) -> Result<String, PluginFailure> {
            read(.openrouter, #"{"error":\#(error)}"#)
        }
        #expect(said(#"{"code":429,"message":"Rate limited"}"#) == .failure(.said(.model(.busy), "Rate limited")))
        #expect(said(#"{"code":402,"message":"Credits"}"#) == .failure(.said(.model(.noCredit), "Credits")))
        #expect(said(#"{"code":502,"message":"Provider error"}"#) == .failure(.status(502, "Provider error")))
        #expect(said(#"{"message":"Odd"}"#) == .failure(.status(200, "Odd")))
        let raw = #"{"code":400,"message":"Provider returned error","metadata":{"raw":"prompt is too long"}}"#
        #expect(said(raw) == .failure(.said(.model(.tooLong), "Provider returned error")))
        let halfway = #"{"choices":[{"message":{"content":"반쪽"},"finish_reason":"error","error":{"code":502,"message":"Gone"}}]}"#
        #expect(read(.openrouter, halfway) == .failure(.status(502, "Gone")))
        #expect(read(.openrouter, #"{"error":null,"choices":[{"message":{"content":"요약"},"finish_reason":"stop"}]}"#) == .success("요약"))
    }

    @Test func saysHowLongItWaited() {
        #expect(ModelClient.timed(.timedOut, after: 600) == .model(.timedOut(seconds: 600)))
        #expect(ModelClient.timed(.timedOut, after: 30) == .model(.timedOut(seconds: 30)))
        #expect(ModelClient.timed(.network("x"), after: 600) == .network("x"))
    }
}

@Suite struct ModelListTests {
    private func list(_ service: ModelService, _ body: String, status: Int = 200) -> Result<[ModelChoice], PluginFailure> {
        ModelClient.models(service, status: status, answer: Data(body.utf8))
    }

    private func ids(_ service: ModelService, _ ids: [String]) throws -> [String] {
        let body = try JSONSerialization.data(withJSONObject: ["data": ids.map { ["id": $0] }])
        return try ModelClient.models(service, status: 200, answer: body).get().map(\.id)
    }

    @Test func keepsClaudesOrderAndNames() {
        let body = #"{"data":[{"id":"claude-z","display_name":"Claude Z"},{"id":"claude-a","display_name":"Claude A"},{"id":""}]}"#
        #expect(list(.claude, body) == .success([ModelChoice(id: "claude-z", name: "Claude Z"), ModelChoice(id: "claude-a", name: "Claude A")]))
    }

    @Test func showsTheIdWhereThereIsNoName() {
        #expect(list(.openrouter, #"{"data":[{"id":"b/two","name":"Two"},{"id":"a/one"}]}"#)
            == .success([ModelChoice(id: "b/two", name: "Two"), ModelChoice(id: "a/one", name: "a/one")]))
        #expect(list(.custom, #"{"data":[]}"#) == .success([]))
    }

    @Test func listsOnlyOpenAIsChatModelsNewestFirst() throws {
        let body = #"{"data":[{"id":"gpt-old","created":100},{"id":"o3","created":300},{"id":"gpt-new","created":1700000000},"#
            + #"{"id":"whisper-1","created":500}]}"#
        #expect(try list(.openai, body).get().map(\.id) == ["gpt-new", "o3", "gpt-old"])
        let mixed = ["chatgpt-4o-latest", "gpt-4o-audio-preview", "gpt-realtime", "gpt-4o-transcribe", "gpt-4o-mini-tts", "gpt-image-1",
                     "gpt-4o-search-preview", "gpt-3.5-turbo-instruct", "text-embedding-3-small", "omni-moderation-latest", "o4-mini", "dall-e-3"]
        #expect(try Set(ids(.openai, mixed)) == ["chatgpt-4o-latest", "o4-mini"])
    }

    /// OpenAI has models that write but don't answer a chat. Others with "pro" in their name do.
    @Test func leavesOutOnlyOpenAIsModelsThatDontChat() throws {
        let others = ["gpt-5-pro", "gpt-5-pro-2025-10-06", "o1-pro", "gpt-5-codex", "gpt-5.1-codex-mini", "o3-deep-research"]
        let chats = ["gpt-5", "gpt-5-mini", "o3", "gpt-4o-prototype"]
        #expect(try Set(ids(.openai, others + chats)) == Set(chats))
        #expect(try ids(.gemini, ["models/gemini-2.5-pro"]) == ["gemini-2.5-pro"])
        #expect(try Set(ids(.openrouter, ["openai/gpt-5-pro", "openai/gpt-5-codex"])) == ["openai/gpt-5-pro", "openai/gpt-5-codex"])
        #expect(try ids(.custom, ["deepseek-pro"]) == ["deepseek-pro"])
    }

    @Test func listsOnlyGeminisTextModels() throws {
        let mixed = ["models/gemini-pro", "models/gemini-embedding-001", "models/gemini-flash-image", "models/gemini-flash-tts",
                     "models/gemini-flash-live", "models/gemini-native-audio", "models/imagen-4", "gemini-flash"]
        #expect(try ids(.gemini, mixed) == ["gemini-pro", "gemini-flash"])
    }

    @Test func saysWhyThereIsNoList() {
        #expect(list(.custom, "", status: 404) == .failure(.notFound))
        #expect(list(.claude, "", status: 401) == .failure(.refused))
        #expect(list(.claude, #"{"error":{"message":"No access"}}"#, status: 403) == .failure(.said(.forbidden, "No access")))
        #expect(list(.openrouter, #"{"error":{"code":401,"message":"No key"}}"#) == .failure(.refused))
        #expect(list(.custom, "hello") == .failure(.noSummary("hello")))
        #expect(list(.custom, "{}") == .failure(.noSummary("{}")))
    }
}
