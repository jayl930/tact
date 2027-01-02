import Foundation

/// The line that ends a run of `claude -p --output-format stream-json`, as far as a summary needs it. Its type tells it from
/// the lines before it, which say what happens while it works.
struct ClaudeResult: Equatable, Sendable {
    /// The answer, or why there is none if `isError`.
    var text: String
    var isError: Bool
    /// The server's status for a request that failed, if there was one.
    var status: Int?

    /// Nil for any other line.
    init?(line: String) {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
              object["type"] as? String == "result" else {
            return nil
        }
        text = (object["result"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // A failed sign-in or a limit still has the subtype "success": only `is_error` tells.
        isError = object["is_error"] as? Bool ?? false
        status = object["api_error_status"] as? Int
        if text.isEmpty, let errors = object["errors"] as? [String] {
            text = errors.joined(separator: "\n")
        }
    }
}

/// All the text a run wrote, over more than one answer when one had no room left: Claude Code then tells the model to go on
/// where it stopped, and the result has only the last part.
struct ClaudeText: Equatable, Sendable {
    /// Of the answers that ended, in their order.
    private(set) var text = ""
    /// An answer stopped at the most a model may write at once.
    private(set) var wasCut = false
    /// Nothing ended the text after that.
    private(set) var isCut = false
    /// Of the answer being written. One whose connection broke is asked for anew, and starts over.
    private var current = ""
    private var isWriting = false

    init(lines: [String]) {
        for line in lines {
            read(line)
        }
        keep()
    }

    private mutating func keep() {
        text += current
        current = ""
        isWriting = false
    }

    private mutating func read(_ line: String) {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else {
            return
        }
        switch object["type"] as? String {
        case "assistant":
            // Each block of an answer comes once in a line of its own when it is whole; its parts come as events before that.
            let message = object["message"] as? [String: Any]
            let blocks = message?["content"] as? [[String: Any]] ?? []
            for block in blocks where block["type"] as? String == "text" {
                current += block["text"] as? String ?? ""
            }
        case "stream_event":
            read(event: object["event"] as? [String: Any] ?? [:])
        default:
            break
        }
    }

    private mutating func read(event: [String: Any]) {
        switch event["type"] as? String {
        case "message_start":
            if isWriting {
                current = ""
            }
            keep()
            isWriting = true
        case "message_delta":
            guard let reason = (event["delta"] as? [String: Any])?["stop_reason"] as? String else {
                return
            }
            keep()
            isCut = reason == "max_tokens"
            wasCut = wasCut || isCut
        default:
            break
        }
    }
}

/// Asks the user's own Claude Code for a summary: one `claude -p` that ends with the answer. It keeps
/// no session of it, has no tools, runs none of the user's hooks, plugins or MCP servers, and starts in
/// an empty folder of its own.
public enum ClaudeClient {
    /// What Claude Code is started with. An effort that is left out is Claude Code's own default.
    public static func arguments(_ connection: CLIConnection) -> [String] {
        var arguments = [
            // Each part of the answer comes as it is written, so one that still writes can be told from one that hangs.
            "-p", "--output-format", "stream-json", "--verbose", "--include-partial-messages", "--no-session-persistence",
            // CLAUDE.md, skills, hooks, plugins and MCP servers are for the user's own work, not for a
            // summary. Their settings still count for how they sign in, such as through a cloud provider.
            "--safe-mode", "--strict-mcp-config", "--disable-slash-commands",
            // No tools at all, and nobody to ask.
            "--tools", "", "--permission-mode", "dontAsk",
            "--system-prompt", CLIClient.instructions,
        ]
        // Named also when it is the default: a model in the user's settings would be used otherwise.
        let model = connection.model?.trimmingCharacters(in: .whitespaces) ?? ""
        arguments += ["--model", model.isEmpty ? "default" : model]
        if let effort = connection.effort?.trimmingCharacters(in: .whitespaces), !effort.isEmpty {
            arguments += ["--effort", effort]
        }
        return arguments
    }

    /// It must not replace itself with a new version while Tact waits for it.
    static func environment(_ install: CLIInstall) -> CLIInstall {
        var install = install
        install.environment["DISABLE_AUTOUPDATER"] = "1"
        return install
    }

    /// Runs Claude Code once on `text`. A cancelled task stops it; what it got can't be taken back.
    public static func run(_ install: CLIInstall, connection: CLIConnection, text: String,
                           timeout: TimeInterval) async -> Result<String, PluginFailure> {
        let fileManager = FileManager.default
        let folder = fileManager.temporaryDirectory.appendingPathComponent("Tact-Claude-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: folder) }
        let ran: CLIRun
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            ran = try await CLIRun.run(environment(install), arguments: arguments(connection), folder: folder, text: text,
                                       limit: CLILimit(total: timeout, silence: CLIClient.silenceTimeout))
        } catch {
            return .failure(.cli(.claude, .missing))
        }
        if let minutes = ran.timedOut {
            return .failure(.cli(.claude, .timedOut(minutes)))
        }
        return outcome(lines: ran.lines, exit: ran.exit, errorText: ran.errorText)
    }

    static func outcome(lines: [String], exit: ChildProcess.Exit, errorText: String) -> Result<String, PluginFailure> {
        let result = lines.reversed().lazy.compactMap(ClaudeResult.init(line:)).first
        let written = ClaudeText(lines: lines)
        guard let result, !result.isError, exit.succeeded, written.wasCut else {
            return outcome(result: result, exit: exit, errorText: errorText)
        }
        let text = written.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return written.isCut || text.isEmpty ? .failure(.interrupted("max_tokens")) : .success(text)
    }

    /// The summary, or why there is none, from what a finished run left.
    static func outcome(result: ClaudeResult?, exit: ChildProcess.Exit, errorText: String) -> Result<String, PluginFailure> {
        if let result, !result.isError, exit.succeeded {
            return result.text.isEmpty ? .failure(.noSummary("")) : .success(result.text)
        }
        // An option it doesn't know stops it before any JSON: then only standard error says why.
        let said = errorText.trimmingCharacters(in: .whitespacesAndNewlines)
        let reason: CLISaid = if let result, !result.text.isEmpty {
            .message(result.text)
        } else if said.isEmpty {
            .message("\(exit)")
        } else {
            .errorText(said)
        }
        return .failure(failure(reason, status: result?.status))
    }

    /// What Claude Code's reason for a failure means for the user.
    static func failure(_ said: CLISaid, status: Int? = nil) -> PluginFailure {
        .cli(.claude, said.failure { judge($0, status: status, shown: said.shown) })
    }

    /// The failure these words, or the server's status, stand for; nil for ones Tact doesn't know.
    private static func judge(_ lower: String, status: Int?, shown message: String) -> CLIFailure? {
        func has(_ words: String...) -> Bool { words.contains { lower.contains($0) } }
        if has("unknown option", "unknown argument") {
            return .outdated(message)
        }
        if has("env: node", "no such file or directory", "bad cpu type", "exec format error") {
            return .missing
        }
        if has("not logged in", "/login", "login expired", "sign in again", "authentication", "invalid api key") || status == 401 {
            return .signedOut
        }
        if has("prompt is too long", "input is too long", "context limit", "request too large") || status == 413 {
            return .tooLong
        }
        if has("you've hit your", "usage limit", "credit balance", "usage credits") || status == 429 {
            return .limit
        }
        if has("selected model", "effort level", "effort '")
            || (lower.contains("model") && has("not available", "not found", "not a recognized", "restricted")) {
            return .settings(message)
        }
        return nil
    }
}
