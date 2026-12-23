import Foundation

/// How Tact runs the user's own Codex or Claude Code for a summary. The tool keeps its own sign-in, so
/// nothing here is a secret and nothing of it goes to the Keychain.
public struct CLIConnection: Codable, Sendable, Hashable {
    /// The program's file the user chose; nil to find it by itself.
    public var executable: String?
    /// The model, as the tool names it; nil for the tool's own default.
    public var model: String?
    /// How hard it works on the answer ("low", "medium", "high"), as the tool names it; nil for the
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

    /// Whether a change from `old` means it has to pass its test again: another program, model or effort
    /// may not answer. The text can change freely.
    public func needsTest(after old: CLIConnection) -> Bool {
        var same = old
        same.text = text
        return same != self
    }

    /// What a new Codex or Claude Code plugin sends: the standard request for minutes, then the
    /// meeting. It asks for an answer and nothing else, since these can also run commands.
    public static func standardText(_ language: AppLanguage) -> String {
        [
            SummaryPrompt.instructions,
            "Don't open files or run commands: only write the minutes.",
            "",
            SummaryPrompt.meeting(language),
        ].joined(separator: "\n")
    }
}
