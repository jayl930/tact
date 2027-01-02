import Foundation

/// Asks a model for a summary over its service's API, and reads the service's list of models. Claude has
/// its own format (Messages); every other service takes OpenAI's (Chat Completions). It talks to the
/// one service the user chose and no other, with the rules of `PluginClient`.
public enum ModelClient {
    /// How long nothing may come before the first of a real meeting's summary: a model that thinks first needs minutes for
    /// a long one. From then on it is `AnswerStream.longestPause`, and a summary that keeps coming has no limit.
    public static let summaryTimeout: TimeInterval = 600
    /// The same for a test. The whole list of models has this long.
    public static let testTimeout: TimeInterval = 60

    /// A server of the user's own may have to load the model first, as Ollama does.
    static func testTimeout(of service: ModelService) -> TimeInterval {
        service == .custom ? OllamaClient.testTimeout : testTimeout
    }

    /// The version of Claude's API that the requests and answers here are written for.
    static let claudeVersion = "2026-10-21"
    /// The most Claude may write, its thinking included. Its API asks for a limit.
    static let claudeMaxTokens = 32000

    /// Reads the models the key can use.
    public static func models(_ connection: ModelConnection, key: String) async -> Result<[ModelChoice], PluginFailure> {
        switch modelsRequest(connection, key: key) {
        case .success(let request):
            return await exchange(request).flatMap { models(connection.service, status: $0.status, answer: $0.data) }
                .mapError { $0.hiding([key]) }
        case .failure(let failure):
            return .failure(failure)
        }
    }

    /// Sends a request and hands back its answer, read while it is written if it `streams`.
    typealias Send = @Sendable (_ request: URLRequest, _ streams: Bool) async -> Result<(status: Int, data: Data), PluginFailure>

    /// Makes the request for one meeting and sends it.
    public static func summarize(_ connection: ModelConnection, key: String, values: [PluginValue: String],
                                 timeout: TimeInterval) async -> Result<String, PluginFailure> {
        let service = connection.service
        return await summarize(connection, key: key, values: values, timeout: timeout) { request, streams in
            guard streams else {
                return await exchange(request)
            }
            return await PluginClient.stream(request) { isText($0, from: service) }.mapError { timed($0, after: request.timeoutInterval) }
        }
    }

    static func summarize(_ connection: ModelConnection, key: String, values: [PluginValue: String], timeout: TimeInterval,
                          send: Send) async -> Result<String, PluginFailure> {
        func ask(streams: Bool) async -> Result<(status: Int, data: Data), PluginFailure> {
            switch request(connection, key: key, values: values, timeout: timeout, streams: streams) {
            case .success(let request): await send(request, streams)
            case .failure(let failure): .failure(failure)
            }
        }
        var answer = await ask(streams: true)
        if case .success(let said) = answer, refusesToStream(status: said.status, answer: said.data) {
            answer = await ask(streams: false)
        }
        return answer.flatMap { summary(connection.service, status: $0.status, answer: $0.data) }.mapError { $0.hiding([key]) }
    }

    /// Whether a request was turned down only because the answer was to come while it is written. OpenAI does that for
    /// its newer models until an account has proved who it is, and gives the same account the same answer whole.
    static func refusesToStream(status: Int, answer: Data) -> Bool {
        status == 400 && ServiceError(answer: answer).param == "stream"
    }

    /// For an answer that comes whole.
    private static func exchange(_ request: URLRequest) async -> Result<(status: Int, data: Data), PluginFailure> {
        await PluginClient.exchange(request).mapError { timed($0, after: request.timeoutInterval) }
    }

    /// A model's timeout says how long Tact waited.
    static func timed(_ failure: PluginFailure, after timeout: TimeInterval) -> PluginFailure {
        failure == .timedOut ? .model(.timedOut(seconds: Int(timeout))) : failure
    }

    // MARK: - Requests

    /// The request for one meeting, or why it can't be made. With `streams` the answer comes while it is written.
    static func request(_ connection: ModelConnection, key: String, values: [PluginValue: String], timeout: TimeInterval,
                        streams: Bool = true) -> Result<URLRequest, PluginFailure> {
        // The address first: without a good one there is no list to choose a model from.
        let base: URL
        switch connection.base() {
        case .success(let found): base = found
        case .failure(let failure): return .failure(failure)
        }
        guard !connection.modelID.isEmpty else {
            return .failure(.model(.noModel))
        }
        let text = PluginTemplate.fill(connection.text, with: values)
        var body: [String: Any] = ["model": connection.modelID, "messages": [["role": "user", "content": text]], "stream": streams]
        let url: URL
        // No temperature or the like: Claude refuses them, and so do models that think. For the others
        // no length limit either, which some models refuse and some spend on thinking.
        if connection.service == .claude {
            url = base.appendingPathComponent("messages")
            body["max_tokens"] = claudeMaxTokens
        } else {
            url = base.appendingPathComponent("chat").appendingPathComponent("completions")
            if connection.service == .openai {
                // OpenAI keeps no copy of the meeting to show in the account.
                body["store"] = false
            }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            return .failure(.invalidBody)
        }
        var request = signed(url, for: connection.service, key: key, timeout: timeout)
        request.httpMethod = "POST"
        request.httpBody = data
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return .success(request)
    }

    /// The request for the list of models. Only the key is sent.
    static func modelsRequest(_ connection: ModelConnection, key: String) -> Result<URLRequest, PluginFailure> {
        connection.base().flatMap { base in
            let list = base.appendingPathComponent("models")
            guard var parts = URLComponents(url: list, resolvingAgainstBaseURL: false) else {
                return .failure(.invalidAddress)
            }
            if connection.service == .claude {
                // Claude gives 20 at a time unless asked for more.
                parts.queryItems = [URLQueryItem(name: "limit", value: "1000")]
            }
            guard let url = parts.url else {
                return .failure(.invalidAddress)
            }
            return .success(signed(url, for: connection.service, key: key, timeout: testTimeout))
        }
    }

    /// A request with the key in its service's header, never in the address. With no key there is no
    /// header: a server on this Mac often has none.
    private static func signed(_ url: URL, for service: ModelService, key: String, timeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: timeout)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // A pasted key can end in a new line, which a header can't carry.
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if service == .claude {
            request.setValue(claudeVersion, forHTTPHeaderField: "anthropic-version")
        }
        if !key.isEmpty {
            if service == .claude {
                request.setValue(key, forHTTPHeaderField: "x-api-key")
            } else {
                request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
            }
        }
        return request
    }

    // MARK: - Reading answers

    /// Whether a line of an answer that comes while it is written has some of the summary.
    static func isText(_ line: Data, from service: ModelService) -> Bool {
        ModelAnswer(line, from: service)?.text.isEmpty == false
    }

    /// What an answer means, whole or in pieces: the summary, or why there is none.
    static func summary(_ service: ModelService, status: Int, answer: Data) -> Result<String, PluginFailure> {
        guard (200..<300).contains(status) else {
            return .failure(failure(status: status, error: ServiceError(answer: answer)))
        }
        guard let said = ModelAnswer(answer, from: service) else {
            return .failure(.noSummary(PluginClient.start(of: answer)))
        }
        // It can start well and then say that something went wrong, sometimes after part of the text.
        if let error = said.error {
            return .failure(failure(status: error.code ?? status, error: error))
        }
        let text = (service == .claude ? said.text : withoutThinking(said.text)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !said.ending.isEmpty else {
            return .failure(.noSummary(PluginClient.start(of: answer)))
        }
        // How it ended comes first: a text that was cut off must not pass for a summary.
        if let failure = failure(ending: said.ending) {
            return .failure(failure)
        }
        return text.isEmpty ? .failure(.noSummary(PluginClient.start(of: answer))) : .success(text)
    }

    /// Why an answer that ended with this word is no summary; nil when the model came to its own end. Only the words for
    /// that count as one: services have more and more of them for an answer that broke off.
    private static func failure(ending: String) -> PluginFailure? {
        switch ending {
        case "stop", "end_turn", "stop_sequence": nil
        case "length", "max_tokens": .model(.cutOff)
        case "content_filter", "refusal": .model(.declined)
        case "model_context_window_exceeded": .model(.tooLong)
        // DeepSeek had no room to write on.
        case "insufficient_system_resource": .said(.model(.busy), ending)
        default: .interrupted(ending)
        }
    }

    /// The text without the `<think>` block that some models on the user's own server start with. One that
    /// never closes is all thinking, so nothing is left. Some servers leave out where it opens.
    static func withoutThinking(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let opens = text.hasPrefix("<think>")
        guard let end = text.range(of: "</think>"), opens || !text[..<end.lowerBound].contains("<think>") else {
            return opens ? "" : text
        }
        return String(text[end.upperBound...])
    }

    // MARK: - Reading the list of models

    /// The models in an answer to the list request that can write a summary.
    static func models(_ service: ModelService, status: Int, answer: Data) -> Result<[ModelChoice], PluginFailure> {
        guard (200..<300).contains(status) else {
            return .failure(failure(status: status, error: ServiceError(answer: answer), listing: true))
        }
        guard let json = try? JSONSerialization.jsonObject(with: answer) as? [String: Any] else {
            return .failure(.noSummary(PluginClient.start(of: answer)))
        }
        if let error = json["error"] as? [String: Any], !error.isEmpty {
            let error = ServiceError(error, otherwise: PluginClient.start(of: answer))
            return .failure(failure(status: error.code ?? status, error: error, listing: true))
        }
        guard var list = json["data"] as? [[String: Any]] else {
            return .failure(.noSummary(PluginClient.start(of: answer)))
        }
        if service == .openai {
            // OpenAI's list has no order of its own: the newest first.
            list.sort { ($0["created"] as? Double ?? 0) > ($1["created"] as? Double ?? 0) }
        }
        let nameKey = service == .claude ? "display_name" : "name"
        return .success(list.compactMap { item -> ModelChoice? in
            guard var id = item["id"] as? String, !id.isEmpty else {
                return nil
            }
            if service == .gemini, id.hasPrefix("models/") {
                id = String(id.dropFirst("models/".count))
            }
            guard writesText(id, of: service) else {
                return nil
            }
            let name = item[nameKey] as? String ?? ""
            return ModelChoice(id: id, name: name.isEmpty ? id : name)
        })
    }

    /// Whether a model can write a summary, going by its id: OpenAI and Gemini list the ones for
    /// pictures, speech and search along with the rest, and nothing else in the list tells them apart. OpenAI's
    /// "pro", "codex" and "deep-research" models write, but not over Chat Completions.
    static func writesText(_ id: String, of service: ModelService) -> Bool {
        let id = id.lowercased()
        switch service {
        case .openai:
            let others = ["audio", "realtime", "transcribe", "tts", "image", "search", "instruct", "embedding", "moderation",
                          "codex", "deep-research"]
            let isChat = id.hasPrefix("gpt-") || id.hasPrefix("chatgpt-")
                || id.range(of: "^o[0-9]", options: .regularExpression) != nil
            // A word of its own, also before a date: "gpt-5-pro-2025-10-06".
            return isChat && !others.contains { id.contains($0) } && !id.split(separator: "-").contains("pro")
        case .gemini:
            return id.contains("gemini") && !["embedding", "image", "tts", "live", "audio"].contains { id.contains($0) }
        case .claude, .deepseek, .openrouter, .custom:
            return true
        }
    }

    // MARK: - Errors

    /// Why an answer that isn't a success has no summary, with what the service said. `listing` is for the list
    /// of models, where 404 is about the address and not about a model.
    private static func failure(status: Int, error: ServiceError, listing: Bool = false) -> PluginFailure {
        switch status {
        case 300..<400: return .redirected
        case 401: return .refused
        case 402: return error.about(.model(.noCredit))
        case 403: return error.about(.forbidden)
        case 404: return error.about(listing ? .notFound : .model(.modelMissing))
        case 429: return error.about(.model(error.says("insufficient_quota") ? .noCredit : .busy))
        case 503, 529: return error.about(.model(.busy))
        // 200 is an error that came without a number of its own.
        case 200..<300, 400, 413: return error.meaning.map(error.about) ?? .status(status, error.message)
        default: return .status(status, error.message)
        }
    }
}
