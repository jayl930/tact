import Foundation
import os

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
    public static let testTimeout: TimeInterval = 180
    public static let summaryTimeout: TimeInterval = 600

    /// Said to Codex before the user's text: it is asked for writing, not for work on a computer.
    static let instructions = """
        You write meeting summaries for a notes app. Answer with the summary only, in Markdown. \
        Do not run commands, read or write files, browse, or use any tool: everything you need is in the message.
        """

    /// What Codex is started with. Settings that are left out are Codex's own defaults.
    public static func arguments(_ connection: CodexConnection, folder: URL, answer: URL) -> [String] {
        var arguments = [
            "exec", "--json", "--ephemeral", "--skip-git-repo-check",
            // The user's config.toml can name MCP servers, hooks, a faster tier that uses more of the plan:
            // none of that is for a summary. Their sign-in is kept elsewhere and still counts.
            "--ignore-user-config",
            "--sandbox", "read-only", "--color", "never",
            "-C", folder.path,
            "-c", "approval_policy=\"never\"",
            "-c", "web_search=\"disabled\"",
            "-c", "developer_instructions=\(toml(instructions))",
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
    public static func failure(_ said: String) -> PluginFailure {
        let message = readable(said)
        let lower = message.lowercased()
        func has(_ words: String...) -> Bool { words.contains { lower.contains($0) } }
        if has("usage limit", "rate limit", "quota", "usagelimitexceeded") {
            return .codexLimit
        }
        if has("context window", "context_length", "contextwindowexceeded", "maximum context", "too many tokens") {
            return .codexTooLong
        }
        if has("reasoning.effort", "reasoning effort", "model_reasoning_effort")
            || (lower.contains("model") && has("not supported", "not found", "does not exist", "unknown model")) {
            return .codexSettings(message)
        }
        if has("unexpected argument", "unknown configuration field", "unrecognized", "unknown variant") {
            return .codexOutdated(message)
        }
        if has("env: node", "no such file or directory", "bad cpu type", "exec format error") {
            return .codexMissing
        }
        if has("unauthorized", "not logged in", "codex login", "sign in", "log in", "401") {
            return .codexSignedOut
        }
        return .codexFailed(message)
    }

    /// Codex sometimes passes on the server's whole JSON answer as its message: its own message is in it.
    static func readable(_ said: String) -> String {
        let trimmed = said.trimmingCharacters(in: .whitespacesAndNewlines)
        if let object = (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))) as? [String: Any] {
            let inner = (object["error"] as? [String: Any])?["message"] as? String ?? object["message"] as? String
            if let inner, !inner.isEmpty {
                return String(inner.prefix(2000))
            }
        }
        return String(trimmed.prefix(2000))
    }

    /// Finds Codex, fills in the text and asks for the summary. With `oneAtATime`, it first waits for
    /// another such summary to end: recordings that end together don't use the plan all at once. The
    /// time limit starts when it runs.
    public static func summarize(_ connection: CodexConnection, values: [PluginValue: String],
                                 timeout: TimeInterval = summaryTimeout, oneAtATime: Bool = true) async -> Result<String, PluginFailure> {
        guard oneAtATime else {
            return await summarizeNow(connection, values: values, timeout: timeout)
        }
        await CodexTurns.shared.take()
        var result = Result<String, PluginFailure>.failure(.codexFailed(""))
        // Stopped while it waited: nothing is sent.
        if !Task.isCancelled {
            result = await summarizeNow(connection, values: values, timeout: timeout)
        }
        await CodexTurns.shared.give()
        return result
    }

    private static func summarizeNow(_ connection: CodexConnection, values: [PluginValue: String],
                                     timeout: TimeInterval) async -> Result<String, PluginFailure> {
        guard let install = await CodexLocator.find(preferred: connection.executable) else {
            return .failure(.codexMissing)
        }
        return await run(install, connection: connection, text: PluginTemplate.fill(connection.text, with: values), timeout: timeout)
    }

    /// Runs Codex once on `text`. A cancelled task stops it; what it got can't be taken back.
    public static func run(_ install: CodexInstall, connection: CodexConnection, text: String,
                           timeout: TimeInterval) async -> Result<String, PluginFailure> {
        let fileManager = FileManager.default
        let scratch = fileManager.temporaryDirectory.appendingPathComponent("Tact-Codex-\(UUID().uuidString)", isDirectory: true)
        // Codex starts in an empty folder; its answer is written beside it, not inside.
        let folder = scratch.appendingPathComponent("work", isDirectory: true)
        let answer = scratch.appendingPathComponent("answer.md")
        defer { try? fileManager.removeItem(at: scratch) }
        let process: ChildProcess
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            process = try ChildProcess(install.executable, arguments: arguments(connection, folder: folder, answer: answer),
                                       environment: install.environment, directory: folder)
        } catch {
            return .failure(.codexMissing)
        }
        process.send(Data(text.utf8))
        let timedOut = OSAllocatedUnfairLock(initialState: false)
        let timer = Task {
            try? await Task.sleep(for: .seconds(timeout))
            if !Task.isCancelled {
                timedOut.withLock { $0 = true }
                process.stop()
            }
        }
        defer { timer.cancel() }
        let events = await withTaskCancellationHandler {
            var events: [CodexEvent] = []
            for await line in process.lines {
                let event = CodexEvent(line: line)
                if event != .other {
                    events.append(event)
                }
            }
            return events
        } onCancel: {
            process.stop()
        }
        let exit = await process.exit()
        if timedOut.withLock({ $0 }) {
            return .failure(.codexTimedOut(Int((timeout / 60).rounded(.up))))
        }
        let written = (try? String(contentsOf: answer, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        return outcome(events: events, written: written, exit: exit, errorText: process.errorText)
    }

    /// The summary, or why there is none, from what a finished run left.
    static func outcome(events: [CodexEvent], written: String?, exit: ChildProcess.Exit, errorText: String) -> Result<String, PluginFailure> {
        var message: String?
        var failed: String?
        var error: String?
        for event in events {
            switch event {
            case .message(let text): message = text
            case .failed(let reason): failed = failed ?? reason
            case .error(let reason): error = error ?? reason
            case .finished, .other: break
            }
        }
        if exit.succeeded, failed == nil {
            let answer = written.flatMap { $0.isEmpty ? nil : $0 } ?? message?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let answer, !answer.isEmpty {
                return .success(answer)
            }
            return .failure(.noSummary(""))
        }
        // A setting Codex doesn't know stops it before any JSON: then only standard error says why.
        let reason = failed ?? error ?? errorText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reason.isEmpty else {
            return .failure(.codexFailed("\(exit)"))
        }
        return .failure(failure(reason))
    }
}

/// Whose turn it is to run Codex for a summary: one at a time, in the order they asked.
actor CodexTurns {
    static let shared = CodexTurns()
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func take() async {
        guard busy else {
            busy = true
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    /// The next one in line gets the turn as it is, still busy.
    func give() {
        if waiting.isEmpty {
            busy = false
        } else {
            waiting.removeFirst().resume()
        }
    }
}
