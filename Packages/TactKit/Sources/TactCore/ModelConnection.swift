import Foundation

/// Whose models Tact asks.
public enum ModelService: String, Codable, Sendable, CaseIterable, Hashable {
    case claude
    case openai
    case gemini
    case deepseek
    case openrouter
    /// The user's own server, such as LM Studio, that takes the same requests as OpenAI.
    case custom

    /// The service's own name, the same in every language. Empty for the user's own server, which the app names.
    public var name: String {
        switch self {
        case .claude: "Claude"
        case .openai: "OpenAI"
        case .gemini: "Gemini"
        case .deepseek: "DeepSeek"
        case .openrouter: "OpenRouter"
        case .custom: ""
        }
    }

    /// Where its API is. Fixed here, so a service's key can't be sent anywhere else. Nil for the user's own server.
    var address: String? {
        switch self {
        case .claude: "https://api.anthropic.com/v1"
        case .openai: "https://api.openai.com/v1"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta/openai"
        case .deepseek: "https://api.deepseek.com"
        case .openrouter: "https://openrouter.ai/api/v1"
        case .custom: nil
        }
    }
}

/// How Tact asks a model for a summary over its service's API. The key is a secret: it is in the
/// Keychain (`PluginSecrets`, under `keyName`), never here, so this can be saved, shown and shared as it is.
public struct ModelConnection: Codable, Sendable, Hashable {
    public var service: ModelService
    /// The server's base address, such as "http://localhost:1234/v1". Only used for `.custom`.
    public var server: String
    /// The model's id, as it is sent. Empty until one is chosen.
    public var model: String
    /// What the model is called, to show which one this is. Not sent.
    public var modelName: String
    /// The text to send, with `{{title}}` for values. See `PluginTemplate`.
    public var text: String

    public init(service: ModelService = .claude, server: String = "", model: String = "", modelName: String = "", text: String = "") {
        self.service = service
        self.server = server
        self.model = model
        self.modelName = modelName
        self.text = text
    }

    /// A part that is missing, as in a plugin's file written by hand, is the one a new connection has.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        service = try values.decodeIfPresent(ModelService.self, forKey: .service) ?? .claude
        server = try values.decodeIfPresent(String.self, forKey: .server) ?? ""
        model = try values.decodeIfPresent(String.self, forKey: .model) ?? ""
        modelName = try values.decodeIfPresent(String.self, forKey: .modelName) ?? ""
        text = try values.decodeIfPresent(String.self, forKey: .text) ?? ""
    }

    /// The server it sends to: "api.anthropic.com".
    public var host: String? {
        (try? base().get())?.host?.lowercased()
    }

    /// Why Tact doesn't send to the address of the user's own server; nil when it does, or while none is typed.
    public var addressFailure: PluginFailure? {
        guard service == .custom, !server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, case .failure(let failure) = base() else {
            return nil
        }
        return failure
    }

    /// The name of its key in `PluginSecrets`. Each service has its own, and so has each server of the
    /// user's own ("custom localhost:1234"), so changing the service or the address never sends one's key
    /// to another. Just "custom" while the address can't be read: nothing is sent then.
    public var keyName: String {
        guard service == .custom, let url = try? base().get(), let host = url.host?.lowercased() else {
            return service.rawValue
        }
        return "\(service.rawValue) \(host)" + (url.port.map { ":\($0)" } ?? "")
    }

    /// Whether a change from `old` means it has to pass its test again: another service, server or model
    /// may not answer. The text and the model's shown name can change freely.
    public func needsTest(after old: ModelConnection) -> Bool {
        service != old.service
            || server.trimmingCharacters(in: .whitespacesAndNewlines) != old.server.trimmingCharacters(in: .whitespacesAndNewlines)
            || modelID != old.modelID
    }

    /// What a new model plugin sends: the standard request for minutes, then the meeting.
    public static func standardText(_ language: AppLanguage) -> String {
        SummaryPrompt.instructions + "\n\n" + SummaryPrompt.meeting(language)
    }

    /// The model's id without the spaces a typed or pasted one can have.
    var modelID: String {
        model.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The API's address, checked: https, or plain http to this Mac, and not this Mac's Ollama; no user, password,
    /// query or fragment, which would let what Tact adds be read as something else.
    func base() -> Result<URL, PluginFailure> {
        let address = (service.address ?? server).trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: address), let scheme = parts.scheme?.lowercased(),
              let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else {
            return .failure(.invalidAddress)
        }
        guard scheme == "https" || scheme == "http" && PluginClient.isThisMac(host) else {
            return .failure(scheme == "http" ? .insecureAddress : .invalidAddress)
        }
        guard parts.port != OllamaClient.port || !PluginClient.isThisMac(host) else {
            return .failure(.model(.ollamaServer))
        }
        var path = Self.withoutLastSlashes(parts.path)
        // Servers often show the whole address of a request; Tact adds this part itself.
        let request = "/chat/completions"
        if path.hasSuffix(request) {
            path = Self.withoutLastSlashes(String(path.dropLast(request.count)))
        }
        parts.path = path
        guard let url = parts.url else {
            return .failure(.invalidAddress)
        }
        return .success(url)
    }

    private static func withoutLastSlashes(_ path: String) -> String {
        var path = path
        while path.hasSuffix("/") {
            path.removeLast()
        }
        return path
    }
}

/// A model that can be chosen, as a service or Ollama lists it.
public struct ModelChoice: Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}
