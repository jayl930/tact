import Foundation

/// How Tact asks a model in the user's own Ollama for a summary. It runs on this Mac and has no key, so
/// nothing here is a secret.
public struct OllamaConnection: Codable, Sendable, Hashable {
    /// The model, as Ollama names it: "gemma4:12b". Empty until the user chooses one.
    public var model: String
    /// Whether a long meeting is summarized in parts, which a small model does better than in one go.
    public var splits: Bool
    /// What the user asks for besides the standard request, usually nothing. Tact keeps the request
    /// itself: a small model needs one made for it.
    public var text: String

    public init(model: String = "", splits: Bool = true, text: String = "") {
        self.model = model
        self.splits = splits
        self.text = text
    }

    /// A part that is missing is the one a new connection has.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        model = try values.decodeIfPresent(String.self, forKey: .model) ?? ""
        splits = try values.decodeIfPresent(Bool.self, forKey: .splits) ?? true
        text = try values.decodeIfPresent(String.self, forKey: .text) ?? ""
    }

    /// Whether a change from `old` means it has to pass its test again: another model may not answer.
    public func needsTest(after old: OllamaConnection) -> Bool {
        model != old.model
    }
}
