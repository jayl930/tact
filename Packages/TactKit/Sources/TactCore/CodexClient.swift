import Foundation

/// One line of `codex exec --json`, as far as a summary needs it.
public enum CodexEvent: Equatable, Sendable {
    /// What it wrote: the last of these is the answer.
    case message(String)
    /// The turn failed, with Codex's reason. Only `turn.failed` ends a run: an `error` line can be a
    /// warning or a retry.
    case failed(String)
    /// An `error` line: kept in case the run ends without a `turn.failed`.
    case error(String)
    case finished
    case other

    public init(line: String) {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
              let type = object["type"] as? String else {
            self = .other
            return
        }
        switch type {
        case "turn.completed":
            self = .finished
        case "turn.failed":
            self = .failed(((object["error"] as? [String: Any])?["message"] as? String) ?? "")
        case "error":
            self = .error(object["message"] as? String ?? "")
        case "item.completed":
            let item = object["item"] as? [String: Any]
            if item?["type"] as? String == "agent_message", let text = item?["text"] as? String {
                self = .message(text)
            } else {
                // An item of type "error" is a warning, such as a model without its own metadata.
                self = .other
            }
        default:
            self = .other
        }
    }
}

/// Asks the user's own Codex for a summary: one `codex exec` that ends with the answer. Codex keeps
/// no session of it, reads none of the user's Codex settings, may not change any file, and starts in
/// an empty folder of its own.
public enum CodexClient {
    /// What Codex is started with. Settings that are left out are Codex's own defaults.
    public static func arguments(_ connection: CLIConnection, folder: URL, answer: URL) -> [String] {
        var arguments = [
            "exec", "--json", "--ephemeral", "--skip-git-repo-check",
            // The user's config.toml can name MCP servers, hooks, a faster tier that uses more of the plan:
            // none of that is for a summary. Their sign-in is kept elsewhere and still counts.
            "--ignore-user-config",
            "--sandbox", "read-only", "--color", "never",
            "-C", folder.path,
            "-c", "approval_policy=\"never\"",
            "-c", "web_search=\"disabled\"",
            "-c", "developer_instructions=\(toml(CLIClient.instructions))",
            "-o", answer.path,
        ]
        if let model = connection.model?.trimmingCharacters(in: .whitespaces), !model.isEmpty {
            arguments += ["-m", model]
        }
        if let effort = connection.effort?.trimmingCharacters(in: .whitespaces), !effort.isEmpty {
            arguments += ["-c", "model_reasoning_effort=\(toml(effort))"]
        }
        // The text comes on standard input, where no other program on the Mac can read it.
        arguments.append("-")
        return arguments
    }

    /// A TOML string: Codex reads `-c` values as TOML.
    static func toml(_ text: String) -> String {
        let escaped = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        return "\"\(escaped)\""
    }

    /// What Codex's reason for a failure means for the user.
    static func failure(_ said: CLISaid) -> PluginFailure {
        let said = serverMessage(in: said.text).map(CLISaid.message) ?? said
        return .cli(.codex, said.failure { judge($0, shown: said.shown) })
    }

    /// The failure these words stand for; nil for words Tact doesn't know.
    private static func judge(_ lower: String, shown message: String) -> CLIFailure? {
        func has(_ words: String...) -> Bool { words.contains { lower.contains($0) } }
        if has("usage limit", "rate limit", "quota", "usagelimitexceeded") {
            return .limit
        }
        if has("context window", "context_length", "contextwindowexceeded", "maximum context", "too many tokens") {
            return .tooLong
        }
        if has("reasoning.effort", "reasoning effort", "model_reasoning_effort")
            || (lower.contains("model") && has("not supported", "not found", "does not exist", "unknown model")) {
            return .settings(message)
        }
        if has("unexpected argument", "unknown configuration field", "unrecognized", "unknown variant") {
            return .outdated(message)
        }
        if has("env: node", "no such file or directory", "bad cpu type", "exec format error") {
            return .missing
        }
        if has("unauthorized", "not logged in", "codex login", "sign in", "log in", "401") {
            return .signedOut
        }
        return nil
    }

    /// Codex sometimes passes on the server's whole JSON answer as its message: its own message is in it.
    /// Nil for anything else.
    private static func serverMessage(in said: String) -> String? {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(said.utf8))) as? [String: Any] else {
            return nil
        }
        let inner = (object["error"] as? [String: Any])?["message"] as? String ?? object["message"] as? String
        return inner.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Runs Codex once on `text`. A cancelled task stops it; what it got can't be taken back.
    public static func run(_ install: CLIInstall, connection: CLIConnection, text: String,
                           timeout: TimeInterval) async -> Result<String, PluginFailure> {
        let fileManager = FileManager.default
        let scratch = fileManager.temporaryDirectory.appendingPathComponent("Tact-Codex-\(UUID().uuidString)", isDirectory: true)
        // Codex starts in an empty folder; its answer is written beside it, not inside.
        let folder = scratch.appendingPathComponent("work", isDirectory: true)
        let answer = scratch.appendingPathComponent("answer.md")
        defer { try? fileManager.removeItem(at: scratch) }
        let ran: CLIRun
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            // Its whole time is bounded, not its silence: between "turn.started" and the whole answer it says nothing, so
            // one that works and one that hangs look the same.
            ran = try await CLIRun.run(install, arguments: arguments(connection, folder: folder, answer: answer), folder: folder,
                                       text: text, limit: CLILimit(total: timeout))
        } catch {
            return .failure(.cli(.codex, .missing))
        }
        if let minutes = ran.timedOut {
            return .failure(.cli(.codex, .timedOut(minutes)))
        }
        let written = (try? String(contentsOf: answer, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        return outcome(events: ran.lines.map(CodexEvent.init(line:)), written: written, exit: ran.exit, errorText: ran.errorText)
    }

    /// The summary, or why there is none, from what a finished run left.
    static func outcome(events: [CodexEvent], written: String?, exit: ChildProcess.Exit, errorText: String) -> Result<String, PluginFailure> {
        var message: String?
        var failed: String?
        var error: String?
        var finished = false
        for event in events {
            switch event {
            case .message(let text): message = text
            case .failed(let reason): failed = failed ?? reason
            case .error(let reason): error = error ?? reason
            case .finished: finished = true
            case .other: break
            }
        }
        if exit.succeeded, failed == nil {
            // A message counts once the turn is over: until then it can be one on the way to the answer.
            let last = finished ? message?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
            if let answer = written.flatMap({ $0.isEmpty ? nil : $0 }) ?? last, !answer.isEmpty {
                return .success(answer)
            }
            return .failure(.noSummary(""))
        }
        // A setting Codex doesn't know stops it before any JSON: then only standard error says why.
        if let reason = (failed ?? error)?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty {
            return .failure(failure(.message(reason)))
        }
        let said = errorText.trimmingCharacters(in: .whitespacesAndNewlines)
        return .failure(said.isEmpty ? .cli(.codex, .failed("\(exit)")) : failure(.errorText(said)))
    }
}
