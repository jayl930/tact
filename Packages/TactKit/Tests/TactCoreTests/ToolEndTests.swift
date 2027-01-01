import Foundation
import os
import Testing
@testable import TactCore

/// How runs of Codex and Claude Code end when they don't end well. Made-up tools, as in `CodexRunTests`.
@Suite struct ToolEndTests {
    /// A folder with a program in it that runs these lines of shell script.
    private func program(_ script: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("TactFakeTool-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let program = folder.appendingPathComponent("tool")
        try ("#!/bin/sh\n" + script + "\n").write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        return program
    }

    private func install(_ script: String) throws -> CLIInstall {
        CLIInstall(executable: try program(script), version: "0.0.1", environment: ["PATH": "/usr/bin:/bin"])
    }

    // MARK: No whole answer

    @Test(arguments: [
        "exit 0",
        #"printf '%s' '{"type":"item.completed","item":{"id":"item_0","type":"agent_message","text":"- 시안 두'"#,
        // A message on the way is not the answer.
        #"printf '%s\n%s' '{"type":"item.completed","item":{"type":"agent_message","text":"Reading it"}}' '{"type":"item.comp'"#,
    ])
    func codexCutShortIsNoSummary(_ script: String) async throws {
        let result = await CodexClient.run(try install(script), connection: CLIConnection(), text: "글", timeout: 20)
        #expect(result == .failure(.noSummary("")))
    }

    @Test(arguments: [
        "exit 0",
        #"printf '%s' '{"type":"result","subtype":"success","is_error":false,"result":"- 시안 두'"#,
        #"printf '%s' '[{"type":"system","subtype":"init"},{"type":"result","is_error":false,"result":"- 시안"}'"#,
    ])
    func claudeCodeCutShortIsNoSummary(_ script: String) async throws {
        let result = await ClaudeClient.run(try install(script), connection: CLIConnection(model: "opus"), text: "글", timeout: 20)
        #expect((try? result.get()) == nil)
    }

    @Test func aListThatTakesTooLongIsSaidWithItsOwnTime() async throws {
        let install = try install("exec sleep 30")
        #expect(await CodexCatalogReader.read(install, timeout: 0.3) == .failure(.timedOut))
        #expect(await ClaudeCatalogReader.read(install, timeout: 0.3) == .failure(.timedOut))
    }

    // MARK: In line

    /// Notes that it was started for a summary, and answers with what it read.
    private static let codex = #"""
        if [ "$1" = "--version" ]; then echo "codex-cli 0.0.1"; exit 0; fi
        touch "$0.started"
        while [ $# -gt 0 ]; do
          if [ "$1" = "-o" ]; then out="$2"; shift; fi
          shift
        done
        cat > "$out"
        """#

    @Test func aSummaryCancelledInLineNeverStartsItsToolAndTheNextGetsItsTurn() async throws {
        let (cancelled, next) = (try program(Self.codex), try program(Self.codex))
        let turns = CLITurns.shared(.codex)
        await turns.take()
        let first = Task {
            await CLIClient.summarize(.codex, CLIConnection(executable: cancelled.path, text: "첫째"), values: [:], timeout: 20)
        }
        while await !turns.hasWaiting {
            try await Task.sleep(for: .milliseconds(5))
        }
        let second = Task {
            await CLIClient.summarize(.codex, CLIConnection(executable: next.path, text: "둘째"), values: [:], timeout: 20)
        }
        first.cancel()
        await turns.give()
        let stopped = await first.value
        #expect((try? stopped.get()) == nil)
        #expect(await second.value == .success("둘째"))
        #expect(!FileManager.default.fileExists(atPath: cancelled.path + ".started"))
        #expect(FileManager.default.fileExists(atPath: next.path + ".started"))
        #expect(await !turns.isBusy)
    }

    // MARK: Tact quits

    @Test func quittingStopsEveryProgramThatStillRuns() async throws {
        let running = ChildProcess.Running()
        let ended = try ChildProcess(URL(fileURLWithPath: "/bin/sleep"), arguments: ["0"], environment: [:], running: running)
        #expect(await ended.exit() == .status(0))
        // Its pid can be another program's by now.
        #expect(pids(of: running).isEmpty)

        let sleeping = try (0..<2).map { _ in
            try ChildProcess(URL(fileURLWithPath: "/bin/sleep"), arguments: ["30"], environment: [:], running: running)
        }
        #expect(pids(of: running) == Set(sleeping.map(\.pid)))
        running.stopAll()
        for process in sleeping {
            #expect(await process.exit() == .signal(SIGTERM))
        }
        #expect(pids(of: running).isEmpty)
    }

    private func pids(of running: ChildProcess.Running) -> Set<pid_t> {
        running.pids.withLock { $0 }
    }
}
