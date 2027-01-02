import Foundation

/// What a service said went wrong: {"error": {"message": …, "type": …, "code": …}}. Gemini puts that
/// in a list, and some servers give only a string.
struct ServiceError {
    /// The status that belongs to it, for an error that came after an answer had begun: as OpenRouter puts it in the
    /// error, or as Claude and OpenAI send this type of error otherwise.
    let code: Int?
    /// The start of the message, to show.
    let message: String
    /// The part of the request it is about, for the services that name it.
    let param: String?
    /// Everything it said, in small letters, to look for what it means.
    private let words: String

    private static let codes = [
        "invalid_request_error": 400, "authentication_error": 401, "billing_error": 402, "permission_error": 403,
        "not_found_error": 404, "request_too_large": 413, "rate_limit_error": 429, "api_error": 500, "server_error": 500,
        "timeout_error": 504, "overloaded_error": 529,
    ]

    init(_ error: [String: Any], otherwise: String) {
        let word = error["code"] as? String
        let type = error["type"] as? String
        code = error["code"] as? Int ?? word.flatMap { Int($0) } ?? type.flatMap { Self.codes[$0] }
        let said = error["message"] as? String ?? otherwise
        message = String(said.prefix(2000))
        param = error["param"] as? String
        // OpenRouter passes on what the model's own service said as "raw".
        let raw = (error["metadata"] as? [String: Any])?["raw"] as? String
        words = [word, type, said, raw].compactMap { $0 }.joined(separator: "\n").lowercased()
    }

    init(answer: Data) {
        let json = try? JSONSerialization.jsonObject(with: answer)
        let said = json as? [String: Any] ?? (json as? [[String: Any]])?.first ?? [:]
        let error = said["error"] as? [String: Any] ?? (said["error"] as? String).map { ["message": $0] as [String: Any] } ?? said
        self.init(error, otherwise: PluginClient.start(of: answer))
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
