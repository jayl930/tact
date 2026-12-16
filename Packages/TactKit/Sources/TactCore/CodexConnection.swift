import Foundation

/// How Tact runs the user's own Codex for a summary. Codex keeps its own sign-in, so nothing here is a
/// secret and nothing of it goes to the Keychain.
public struct CodexConnection: Codable, Sendable, Hashable {
    /// The Codex file the user chose; nil to find it by itself.
    public var executable: String?
    /// The model, as Codex names it; nil for the one Codex's own settings name.
    public var model: String?
    /// How hard it works on the answer ("low", "medium", "high"), as Codex names it; nil for the
    /// model's own default.
    public var effort: String?
    /// The text to send, with `{{title}}` for values. See `PluginTemplate`.
    public var text: String

    public init(executable: String? = nil, model: String? = nil, effort: String? = nil, text: String = "") {
        self.executable = executable
        self.model = model
        self.effort = effort
        self.text = text
    }

    /// A part that is missing, as in a plugin's file written by hand, is the one a new connection has.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        executable = try values.decodeIfPresent(String.self, forKey: .executable)
        model = try values.decodeIfPresent(String.self, forKey: .model)
        effort = try values.decodeIfPresent(String.self, forKey: .effort)
        text = try values.decodeIfPresent(String.self, forKey: .text) ?? ""
    }

    /// Whether a change from `old` means it has to pass its test again: another Codex, model or effort
    /// may not answer. The text can change freely.
    public func needsTest(after old: CodexConnection) -> Bool {
        var same = old
        same.text = text
        return same != self
    }

    /// What a new Codex plugin sends: what to write, then the meeting. It asks for an answer and
    /// nothing else, since Codex can also run commands.
    public static func standardText(_ language: AppLanguage) -> String {
        [
            language.pick("Write a summary of the meeting below in Markdown, in {{language}}.",
                          "아래 회의를 {{language}}로 Markdown 요약해 주세요."),
            language.pick("Keep a short meeting short. Don't open files or run commands: only write the summary.",
                          "짧은 회의는 짧게 써 주세요. 파일을 열거나 명령을 실행하지 말고 요약만 써 주세요."),
            "",
            PluginTemplate.standardText(language),
        ].joined(separator: "\n")
    }
}
