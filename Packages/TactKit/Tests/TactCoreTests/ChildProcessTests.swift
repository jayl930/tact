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

    /// The shell quits when it is asked, and what it started takes no notice of that.
    @Test func whatOutlivesAStoppedProgramIsMadeToQuit() async throws {
        let process = try shell(#"sh -c 'trap "" TERM; echo $$; exec sleep 30' & wait"#)
        var output = process.lines.makeAsyncIterator()
        let first = await output.next()
        let child = try #require(first.flatMap { pid_t($0) })
        defer { kill(child, SIGKILL) }
        process.stop(grace: 3)
        #expect(await process.exit() == .signal(SIGTERM))
        #expect(kill(child, 0) == 0)
        #expect(try await isGone(child))
    }

    /// Stopped only after it ended by itself: what it left is still told to quit.
    @Test func whatAProgramLeftRunningIsStoppedToo() async throws {
        let process = try shell("sleep 30 & echo $!")
        var output = process.lines.makeAsyncIterator()
        let first = await output.next()
        let child = try #require(first.flatMap { pid_t($0) })
        defer { kill(child, SIGKILL) }
        #expect(await process.exit() == .status(0))
        #expect(kill(child, 0) == 0)
        process.stop()
        #expect(try await isGone(child))
    }

    /// It would stay for 30 seconds by itself. A busy machine needs some time to let it go.
    private func isGone(_ pid: pid_t) async throws -> Bool {
        let started = Date()
        while kill(pid, 0) == 0 {
            guard Date().timeIntervalSince(started) < 20 else {
                return false
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        return true
    }

    /// Quiet for longer than the pipe is looked at, but not done.
    @Test func waitsForAProgramThatIsQuiet() async throws {
        let process = try shell("echo first; sleep 2.5; echo last")
        #expect(await lines(of: process) == ["first", "last"])
    }
}
