import Foundation
import os
import Testing
@testable import TactCore

/// How runs of Codex and Claude Code end when they don't end well. Made-up tools, as in `CodexRunTests`.
@Suite struct ToolEndTests {
    /// Longer than any of these takes: a busy machine can keep a test waiting for a while.
    private static let plenty: TimeInterval = 1_000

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
        let result = await CodexClient.run(try install(script), connection: CLIConnection(), text: "글", timeout: Self.plenty)
        #expect(result == .failure(.noSummary("")))
    }

    @Test(arguments: [
        "exit 0",
        #"printf '%s' '{"type":"result","subtype":"success","is_error":false,"result":"- 시안 두'"#,
        // All of the answer came, but not that it is over.
        #"printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"text","text":"- 시안 두 개"}]}}'"#,
    ])
    func claudeCodeCutShortIsNoSummary(_ script: String) async throws {
        let result = await ClaudeClient.run(try install(script), connection: CLIConnection(model: "opus"), text: "글", timeout: Self.plenty)
        #expect((try? result.get()) == nil)
    }

    @Test(.timeLimit(.minutes(1))) func aListThatTakesTooLongIsSaidWithItsOwnTime() async throws {
        let install = try install("exec sleep 1000")
        #expect(await CodexCatalogReader.read(install, timeout: 0.3) == .failure(.timedOut))
        #expect(await ClaudeCatalogReader.read(install, timeout: 0.3) == .failure(.timedOut))
    }

    @Test func aToolThatEndsWithoutAWordDidNotTakeTooLong() async throws {
        #expect(await CodexCatalogReader.read(try install("exit 3"), timeout: Self.plenty) == .failure(.cli(.codex, .failed("status(3)"))))
    }

    /// Seven pages, and the last leads back to the first.
    @Test func everyPageOfAListIsReadOnce() async throws {
        let install = try install(#"""
            while IFS= read -r line; do
              case "$line" in
                *'"account'*) printf '%s\n' '{"id":2,"result":{"account":{"type":"chatgpt","planType":"plus"}}}'; continue ;;
                *model*list*) ;;
                *) continue ;;
              esac
              page=$((${page:-0} + 1))
              printf '{"id":%d,"result":{"data":[{"id":"model-%d"}],"nextCursor":"%d"}}\n' $((page + 2)) "$page" $((page % 7))
            done
            """#)
        let catalog = try await CodexCatalogReader.read(install, timeout: Self.plenty).get()
        #expect(catalog.signedIn)
        #expect(catalog.models.map(\.id) == (1...8).map { "model-\($0)" })
    }

    // MARK: How long

    @Test func aToolThatSaysWhatItDoesIsOnlyStoppedWhenItIsQuiet() {
        let started = SuspendingClock().now
        func at(_ seconds: Int) -> SuspendingClock.Instant { started.advanced(by: .seconds(seconds)) }
        let limit = CLILimit(total: 600, silence: 120)
        // Its whole time is its own, however quiet it is.
        #expect(limit.deadline(started: started, lastLine: at(1)) == at(600))
        #expect(limit.deadline(started: started, lastLine: at(480)) == at(600))
        #expect(limit.deadline(started: started, lastLine: at(590)) == at(710))
        #expect(limit.deadline(started: started, lastLine: at(3_000)) == at(3_120))
        // One that never said a word has its time and no more, however short that is.
        #expect(limit.deadline(started: started, lastLine: nil) == at(600))
        #expect(CLILimit(total: 1, silence: 120).deadline(started: started, lastLine: nil) == at(1))
        #expect(limit.minutes(started: started, lastLine: nil, now: at(601)) == 10)
        // What is said is how long nothing came.
        #expect(limit.minutes(started: started, lastLine: at(1), now: at(600)) == 10)
        #expect(limit.minutes(started: started, lastLine: at(3_000), now: at(3_121)) == 2)
    }

    @Test func aToolThatSaysNothingHasItsTimeAndNoMore() {
        let started = SuspendingClock().now
        let late = started.advanced(by: .seconds(590))
        let limit = CLILimit(total: 600)
        #expect(limit.deadline(started: started, lastLine: late) == started.advanced(by: .seconds(600)))
        #expect(limit.minutes(started: started, lastLine: late, now: started.advanced(by: .seconds(601))) == 10)
    }

    // MARK: In line

    /// Notes that it was started for a summary, and answers with what it read.
    private static let codex = #"""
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
        #expect(await turns.takeUnlessCancelled())
        let first = Task {
            await CLIClient.summarize(.codex, CLIConnection(executable: cancelled.path, text: "첫째"), values: [:], timeout: Self.plenty)
        }
        while await !turns.hasWaiting {
            try await Task.sleep(for: .milliseconds(5))
        }
        let second = Task {
            await CLIClient.summarize(.codex, CLIConnection(executable: next.path, text: "둘째"), values: [:], timeout: Self.plenty)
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

    @Test(.timeLimit(.minutes(1))) func quittingStopsEveryProgramThatStillRuns() async throws {
        let running = ChildProcess.Running()
        let ended = try ChildProcess(URL(fileURLWithPath: "/bin/sleep"), arguments: ["0"], environment: [:], running: running)
        #expect(await ended.exit() == .status(0))
        // Its pid can be another program's by now.
        #expect(pids(of: running).isEmpty)

        let sleeping = try (0..<2).map { _ in
            try ChildProcess(URL(fileURLWithPath: "/bin/sleep"), arguments: ["1000"], environment: [:], running: running)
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
