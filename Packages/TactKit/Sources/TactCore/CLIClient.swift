import Foundation

/// Asks the user's own Codex or Claude Code for a summary.
public enum CLIClient {
    public static let testTimeout: TimeInterval = 180
    public static let summaryTimeout: TimeInterval = 600
    /// How long a tool that says what it does all along may be quiet once its time is over. Nothing else tells one that
    /// hangs from one that still writes. Claude Code itself gives a server that says nothing 300 seconds
    /// (`CLAUDE_STREAM_IDLE_TIMEOUT_MS`, which can't be less), then asks it again and says so: it must get to that.
    static let silenceTimeout: TimeInterval = 330

    /// Said to the tool before the user's text: it is asked for writing, not for work on a computer.
    static let instructions = """
        You write meeting summaries for a notes app. Answer with the summary only, in Markdown. \
        Do not run commands, read or write files, browse, or use any tool: everything you need is in the message.
        """

    /// Finds the tool, fills in the text and asks for the summary. With `oneAtATime`, it first waits for
    /// another such summary of the same tool to end: recordings that end together don't use the plan all
    /// at once. The time limit starts when it runs.
    public static func summarize(_ tool: CLITool, _ connection: CLIConnection, values: [PluginValue: String],
                                 timeout: TimeInterval = summaryTimeout, oneAtATime: Bool = true) async -> Result<String, PluginFailure> {
        guard oneAtATime else {
            return await summarizeNow(tool, connection, values: values, timeout: timeout)
        }
        let turns = CLITurns.shared(tool)
        // Stopped while it waited: nothing is sent.
        guard await turns.takeUnlessCancelled() else {
            return .failure(.cli(tool, .failed("")))
        }
        let result = await summarizeNow(tool, connection, values: values, timeout: timeout)
        await turns.give()
        return result
    }

    static func summarizeNow(_ tool: CLITool, _ connection: CLIConnection, values: [PluginValue: String],
                             timeout: TimeInterval, installs: CLIInstalls = .shared) async -> Result<String, PluginFailure> {
        let install: CLIInstall
        switch await installs.install(of: tool, preferred: connection.executable) {
        case .success(let found): install = found
        case .failure(let failure): return .failure(.cli(tool, failure))
        }
        var connection = connection
        // Claude Code's own "default" was seen to answer with another model than its list, and so Tact's menu, says.
        let usesDefault = tool == .claude && connection.model?.trimmingCharacters(in: .whitespaces).isEmpty ?? true
        if usesDefault {
            connection.model = await installs.defaultModel(of: install)
        }
        guard !Task.isCancelled else {
            return .failure(.cli(tool, .failed("")))
        }
        let text = PluginTemplate.fill(connection.text, with: values)
        switch tool {
        case .codex:
            return await CodexClient.run(install, connection: connection, text: text, timeout: timeout)
        case .claude:
            let result = await ClaudeClient.run(install, connection: connection, text: text, timeout: timeout)
            // Another account or plan can have another default: it is asked for again the next time.
            if usesDefault, case .failure(.cli(_, .settings)) = result {
                await installs.forgetDefaultModel()
            }
            return result
        }
    }
}

/// Whose turn it is to run a tool, or a model on this Mac, for a summary: one at a time, in the order they asked.
actor CLITurns {
    private struct Waiter {
        let id: UUID
        /// Gets true with the turn, false when it left the line.
        let continuation: CheckedContinuation<Bool, Never>
    }

    /// Summaries by Ollama: two at once would need the memory of two.
    static let ollama = CLITurns()
    private static let codex = CLITurns()
    private static let claude = CLITurns()
    private var busy = false
    private var waiting: [Waiter] = []

    var isBusy: Bool { busy }
    /// Whether someone is in line behind the one whose turn it is.
    var hasWaiting: Bool { !waiting.isEmpty }

    static func shared(_ tool: CLITool) -> CLITurns {
        switch tool {
        case .codex: codex
        case .claude: claude
        }
    }

    /// Takes a turn, or leaves the line at once when the task is cancelled: false, and there is no turn to give back.
    func takeUnlessCancelled() async -> Bool {
        guard !Task.isCancelled else {
            return false
        }
        guard busy else {
            busy = true
            return true
        }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                // Cancelled before it was in line, `leave` finds nobody.
                if Task.isCancelled {
                    continuation.resume(returning: false)
                } else {
                    waiting.append(Waiter(id: id, continuation: continuation))
                }
            }
        } onCancel: {
            Task { await self.leave(id) }
        }
    }

    private func leave(_ id: UUID) {
        if let index = waiting.firstIndex(where: { $0.id == id }) {
            waiting.remove(at: index).continuation.resume(returning: false)
        }
    }

    func give() {
        if !giveToNext() {
            busy = false
        }
    }

    /// The next one in line gets the turn as it is, still busy. False when nobody is in line: the turn
    /// is still the caller's then.
    func giveToNext() -> Bool {
        guard !waiting.isEmpty else {
            return false
        }
        waiting.removeFirst().continuation.resume(returning: true)
        return true
    }
}
