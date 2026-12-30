import Foundation
import Testing
@testable import TactCore

@Suite struct ChildProcessTests {
    private func shell(_ script: String) throws -> ChildProcess {
        let process = try ChildProcess(URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", script], environment: ["PATH": "/usr/bin:/bin"])
        process.closeInput()
        return process
    }

    private func lines(of process: ChildProcess) async -> [String] {
        var lines: [String] = []
        for await line in process.lines {
            lines.append(line)
        }
        return lines
    }

    /// As a shell's startup files can: what they started still has the pipes when the shell is done.
    @Test func endsWithTheProgramNotWithWhatItLeftRunning() async throws {
        let started = Date()
        let process = try shell("sleep 30 & echo first; echo why >&2; head -c 300000 /dev/zero | tr '\\0' a; printf '\\nlast'")
        defer { killpg(process.pid, SIGKILL) }
        let lines = await lines(of: process)
        #expect(await process.exit() == .status(0))
        // The program would take 30 seconds. A busy machine needs some itself.
        #expect(Date().timeIntervalSince(started) < 25)
        #expect(lines.map(\.count) == [5, 300_000, 4])
        #expect(lines.last == "last")
        #expect(process.errorText == "why\n")
    }

    /// Quiet for longer than the pipe is looked at, but not done.
    @Test func waitsForAProgramThatIsQuiet() async throws {
        let process = try shell("echo first; sleep 2.5; echo last")
        #expect(await lines(of: process) == ["first", "last"])
    }
}
