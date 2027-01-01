import Foundation
import os

/// Asks the user's own Codex or Claude Code for a summary.
public enum CLIClient {
    public static let testTimeout: TimeInterval = 180
    public static let summaryTimeout: TimeInterval = 600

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
        await turns.take()
        var result = Result<String, PluginFailure>.failure(.cli(tool, .failed("")))
        // Stopped while it waited: nothing is sent.
        if !Task.isCancelled {
            result = await summarizeNow(tool, connection, values: values, timeout: timeout)
        }
        await turns.give()
        return result
    }

    private static func summarizeNow(_ tool: CLITool, _ connection: CLIConnection, values: [PluginValue: String],
                                     timeout: TimeInterval) async -> Result<String, PluginFailure> {
        guard let install = await CLILocator.find(tool, preferred: connection.executable) else {
            return .failure(.cli(tool, .missing))
        }
        let text = PluginTemplate.fill(connection.text, with: values)
        return switch tool {
        case .codex: await CodexClient.run(install, connection: connection, text: text, timeout: timeout)
        case .claude: await ClaudeClient.run(install, connection: connection, text: text, timeout: timeout)
        }
    }
}

/// What one finished run of a tool left behind.
struct CLIRun: Sendable {
    let lines: [String]
    let exit: ChildProcess.Exit
    let errorText: String
    /// Tact stopped it, because it took too long.
    let timedOut: Bool

    /// Runs the tool once with `text` on its standard input, where no other program on the Mac can read
    /// it, and waits for its end. A cancelled task stops it; what it got can't be taken back.
    static func run(_ install: CLIInstall, arguments: [String], folder: URL, text: String,
                    timeout: TimeInterval) async throws -> CLIRun {
        let process = try ChildProcess(install.executable, arguments: arguments, environment: install.environment, directory: folder)
        process.send(Data(text.utf8))
        let timedOut = OSAllocatedUnfairLock(initialState: false)
        let timer = Task {
            // The tool doesn't work on while the Mac sleeps, so that time doesn't count.
            try? await Task.sleep(for: .seconds(timeout), clock: SuspendingClock())
            if !Task.isCancelled {
                timedOut.withLock { $0 = true }
                process.stop()
            }
        }
        defer { timer.cancel() }
        let lines = await withTaskCancellationHandler {
            var lines: [String] = []
            for await line in process.lines {
                lines.append(line)
            }
            return lines
        } onCancel: {
            process.stop()
        }
        let exit = await process.exit()
        return CLIRun(lines: lines, exit: exit, errorText: process.errorText, timedOut: timedOut.withLock { $0 })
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

    func take() async {
        guard busy else {
            busy = true
            return
        }
        _ = await withCheckedContinuation { waiting.append(Waiter(id: UUID(), continuation: $0)) }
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
