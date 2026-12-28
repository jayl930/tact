import Foundation

/// The last line of `claude -p --output-format json`, as far as a summary needs it. With "verbose" on in
/// the user's settings that line is a list of everything that happened, and the result is its last entry.
struct ClaudeResult: Equatable, Sendable {
    /// The answer, or why there is none if `isError`.
    var text: String
    var isError: Bool
    /// The server's status for a request that failed, if there was one.
    var status: Int?

    /// Nil for any other line.
    init?(line: String) {
        let parsed = try? JSONSerialization.jsonObject(with: Data(line.utf8))
        let events = parsed as? [[String: Any]] ?? (parsed as? [String: Any]).map { [$0] } ?? []
        guard let object = events.last(where: { $0["type"] as? String == "result" }) else {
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

/// Asks the user's own Claude Code for a summary: one `claude -p` that ends with the answer. It keeps
/// no session of it, has no tools, runs none of the user's hooks, plugins or MCP servers, and starts in
/// an empty folder of its own.
public enum ClaudeClient {
    /// What Claude Code is started with: `standard` is the model for a connection that names none. An
    /// effort that is left out is Claude Code's own default.
    public static func arguments(_ connection: CLIConnection, standard: String = "default") -> [String] {
        var arguments = [
            "-p", "--output-format", "json", "--no-session-persistence",
            // CLAUDE.md, skills, hooks, plugins and MCP servers are for the user's own work, not for a
            // summary. Their settings still count for how they sign in, such as through a cloud provider.
            "--safe-mode", "--strict-mcp-config", "--disable-slash-commands",
            // No tools at all, and nobody to ask.
            "--tools", "", "--permission-mode", "dontAsk",
            "--system-prompt", CLIClient.instructions,
        ]
        // Named also when it is the default: a model in the user's settings would be used otherwise.
        let model = connection.model?.trimmingCharacters(in: .whitespaces) ?? ""
        arguments += ["--model", model.isEmpty ? standard : model]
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
        // "default" itself was seen to answer with another model than the list, and so Tact's menu, says.
        var standard = "default"
        if connection.model?.trimmingCharacters(in: .whitespaces).isEmpty ?? true {
            standard = await ClaudeCatalogReader.defaultModel(install) ?? standard
        }
        guard !Task.isCancelled else {
            return .failure(.cli(.claude, .failed("")))
        }
        let fileManager = FileManager.default
        let folder = fileManager.temporaryDirectory.appendingPathComponent("Tact-Claude-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: folder) }
        let ran: CLIRun
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            ran = try await CLIRun.run(environment(install), arguments: arguments(connection, standard: standard), folder: folder,
                                       text: text, timeout: timeout)
        } catch {
            return .failure(.cli(.claude, .missing))
        }
        if ran.timedOut {
            return .failure(.cli(.claude, .timedOut(Int((timeout / 60).rounded(.up)))))
        }
        return outcome(result: ran.lines.compactMap(ClaudeResult.init(line:)).last, exit: ran.exit, errorText: ran.errorText)
    }

    /// The summary, or why there is none, from what a finished run left.
    static func outcome(result: ClaudeResult?, exit: ChildProcess.Exit, errorText: String) -> Result<String, PluginFailure> {
        if let result, !result.isError, exit.succeeded {
            return result.text.isEmpty ? .failure(.noSummary("")) : .success(result.text)
        }
        // An option it doesn't know stops it before any JSON: then only standard error says why.
        let said = errorText.trimmingCharacters(in: .whitespacesAndNewlines)
        let reason = result.map(\.text).flatMap { $0.isEmpty ? nil : $0 } ?? said
        return .failure(failure(reason.isEmpty ? "\(exit)" : reason, status: result?.status))
    }

    /// What Claude Code's reason for a failure means for the user.
    static func failure(_ said: String, status: Int? = nil) -> PluginFailure {
        let message = String(said.prefix(2000))
        let lower = message.lowercased()
        func has(_ words: String...) -> Bool { words.contains { lower.contains($0) } }
        if has("unknown option", "unknown argument") {
            return .cli(.claude, .outdated(message))
        }
        if has("env: node", "no such file or directory", "bad cpu type", "exec format error") {
            return .cli(.claude, .missing)
        }
        if has("not logged in", "/login", "login expired", "sign in again", "authentication", "invalid api key") || status == 401 {
            return .cli(.claude, .signedOut)
        }
        if has("prompt is too long", "input is too long", "context limit", "request too large") || status == 413 {
            return .cli(.claude, .tooLong)
        }
        if has("you've hit your", "usage limit", "credit balance", "usage credits") || status == 429 {
            return .cli(.claude, .limit)
        }
        if has("selected model", "effort level", "effort '")
            || (lower.contains("model") && has("not available", "not found", "not a recognized", "restricted")) {
            return .cli(.claude, .settings(message))
        }
        return .cli(.claude, .failed(message))
    }
}
