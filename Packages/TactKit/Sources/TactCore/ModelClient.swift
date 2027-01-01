import Foundation

/// Asks a model for a summary over its service's API, and reads the service's list of models. Claude has
/// its own format (Messages); every other service takes OpenAI's (Chat Completions). It talks to the
/// one service the user chose and no other, with the rules of `PluginClient`.
public enum ModelClient {
    /// How long a summary of a real meeting may take: a model that thinks first needs minutes for a long one.
    public static let summaryTimeout: TimeInterval = 600
    /// For a test, and for the list of models.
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

    /// Makes the request for one meeting and sends it.
    public static func summarize(_ connection: ModelConnection, key: String, values: [PluginValue: String],
                                 timeout: TimeInterval, waitsForNetwork: Bool = false) async -> Result<String, PluginFailure> {
        switch request(connection, key: key, values: values, timeout: timeout) {
        case .success(let request):
            return await exchange(request, waitsForNetwork: waitsForNetwork).flatMap {
                summary(connection.service, status: $0.status, answer: $0.data)
            }.mapError { $0.hiding([key]) }
        case .failure(let failure):
            return .failure(failure)
        }
    }

    private static func exchange(_ request: URLRequest, waitsForNetwork: Bool = false) async
        -> Result<(status: Int, data: Data), PluginFailure> {
        await PluginClient.exchange(request, waitsForNetwork: waitsForNetwork).mapError { timed($0, after: request.timeoutInterval) }
    }

    /// A model's timeout says how long Tact waited.
    static func timed(_ failure: PluginFailure, after timeout: TimeInterval) -> PluginFailure {
        failure == .timedOut ? .model(.timedOut(seconds: Int(timeout))) : failure
    }

    // MARK: - Requests

    /// The request for one meeting, or why it can't be made.
    static func request(_ connection: ModelConnection, key: String, values: [PluginValue: String],
                        timeout: TimeInterval) -> Result<URLRequest, PluginFailure> {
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
        var body: [String: Any] = ["model": connection.modelID, "messages": [["role": "user", "content": text]]]
        let url: URL
        // No temperature or the like: Claude refuses them, and so do models that think. For the others
        // no length limit either, which some models refuse and some spend on thinking.
        if connection.service == .claude {
            url = base.appendingPathComponent("messages")
            body["max_tokens"] = claudeMaxTokens
        } else {
            url = base.appendingPathComponent("chat").appendingPathComponent("completions")
            body["stream"] = false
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

    /// What an answer means: the summary, or why there is none.
    static func summary(_ service: ModelService, status: Int, answer: Data) -> Result<String, PluginFailure> {
        guard (200..<300).contains(status) else {
            return .failure(failure(status: status, error: ServiceError(answer: answer)))
        }
        guard let json = try? JSONSerialization.jsonObject(with: answer) as? [String: Any] else {
            return .failure(.noSummary(start(of: answer)))
        }
        let choice = (json["choices"] as? [[String: Any]])?.first
        // OpenRouter can say 200 and then that the model's own service failed, sometimes after part of the text.
        if let error = json["error"] as? [String: Any] ?? choice?["error"] as? [String: Any], !error.isEmpty {
            let error = ServiceError(error, otherwise: start(of: answer))
            return .failure(failure(status: error.code ?? status, error: error))
        }
        // How it ended comes first: a text that was cut off must not pass for a summary.
        let ended = service == .claude ? claudeEnding(json) : chatEnding(choice)
        if let ended {
            return .failure(.model(ended))
        }
        let found = service == .claude ? claudeText(json) : chatText(choice)
        guard let text = found?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return .failure(.noSummary(start(of: answer)))
        }
        return .success(text)
    }

    private static func claudeEnding(_ json: [String: Any]) -> ModelFailure? {
        switch json["stop_reason"] as? String ?? "" {
        case "max_tokens": return .cutOff
        case "refusal": return .declined
        case "model_context_window_exceeded": return .tooLong
        default: return nil
        }
    }

    /// Every text block. Thinking comes in blocks of its own, before the text.
    private static func claudeText(_ json: [String: Any]) -> String? {
        (json["content"] as? [[String: Any]])?
            .filter { $0["type"] as? String == "text" }
            .compactMap { $0["text"] as? String }
            .joined()
    }

    private static func chatEnding(_ choice: [String: Any]?) -> ModelFailure? {
        switch choice?["finish_reason"] as? String ?? "" {
        case "length": return .cutOff
        case "content_filter": return .declined
        default: return nil
        }
    }

    /// The message's content: a string, or parts with a text each.
    private static func chatText(_ choice: [String: Any]?) -> String? {
        let content = (choice?["message"] as? [String: Any])?["content"]
        if let text = content as? String {
            return withoutThinking(text)
        }
        let parts = (content as? [[String: Any]])?.compactMap { $0["text"] as? String }
        return parts.map { withoutThinking($0.joined()) }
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
            return .failure(.noSummary(start(of: answer)))
        }
        if let error = json["error"] as? [String: Any], !error.isEmpty {
            let error = ServiceError(error, otherwise: start(of: answer))
            return .failure(failure(status: error.code ?? status, error: error, listing: true))
        }
        guard var list = json["data"] as? [[String: Any]] else {
            return .failure(.noSummary(start(of: answer)))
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

    private static func start(of answer: Data) -> String {
        String(String(data: answer, encoding: .utf8)?.prefix(2000) ?? "")
    }

    /// What a service said went wrong: {"error": {"message": …, "type": …, "code": …}}. Gemini puts that
    /// in a list, and some servers give only a string.
    private struct ServiceError {
        /// The status OpenRouter puts in the error. Other services have a word there, or nothing.
        let code: Int?
        /// The start of the message, to show.
        let message: String
        /// Everything it said, in small letters, to look for what it means.
        private let words: String

        init(_ error: [String: Any], otherwise: String) {
            let word = error["code"] as? String
            code = error["code"] as? Int ?? word.flatMap { Int($0) }
            let said = error["message"] as? String ?? otherwise
            message = String(said.prefix(2000))
            // OpenRouter passes on what the model's own service said as "raw".
            let raw = (error["metadata"] as? [String: Any])?["raw"] as? String
            words = [word, error["type"] as? String, said, raw].compactMap { $0 }.joined(separator: "\n").lowercased()
        }

        init(answer: Data) {
            let json = try? JSONSerialization.jsonObject(with: answer)
            let said = json as? [String: Any] ?? (json as? [[String: Any]])?.first ?? [:]
            let error = said["error"] as? [String: Any] ?? (said["error"] as? String).map { ["message": $0] as [String: Any] } ?? said
            self.init(error, otherwise: ModelClient.start(of: answer))
        }

        func says(_ phrases: String...) -> Bool {
            phrases.contains { words.contains($0) }
        }

        /// The failure with the message, to show. What is said of a wrong key can have a part of it, so that is left out.
        func about(_ failure: PluginFailure) -> PluginFailure {
            message.isEmpty || failure == .refused ? failure : .said(failure, message)
        }

        /// What a refused request was about, for the services that say it only in words.
        var meaning: PluginFailure? {
            if says("api key not valid") {
                return .refused
            }
            if says("credit balance is too low", "insufficient_quota") {
                return .model(.noCredit)
            }
            if says("context_length_exceeded", "prompt is too long", "context length", "context window", "context size", "input token count") {
                return .model(.tooLong)
            }
            if says("model_not_found") || says("model") && says("not exist", "not found", "not a valid model", "invalid model") {
                return .model(.modelMissing)
            }
            return nil
        }
    }
}
