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
    @Test(.timeLimit(.minutes(1))) func endsWithTheProgramNotWithWhatItLeftRunning() async throws {
        let process = try shell("sleep 1000 & echo first; echo why >&2; head -c 300000 /dev/zero | tr '\\0' a; printf '\\nlast'")
        defer { killpg(process.pid, SIGKILL) }
        let lines = await lines(of: process)
        #expect(await process.exit() == .status(0))
        #expect(lines.map(\.count) == [5, 300_000, 4])
        #expect(lines.last == "last")
        #expect(await process.errorText() == "why\n")
    }

    /// The shell quits when it is asked, and what it started takes no notice of that.
    @Test(.timeLimit(.minutes(1))) func whatOutlivesAStoppedProgramIsMadeToQuit() async throws {
        let process = try shell(#"sh -c 'trap "" TERM; echo $$; exec sleep 1000' & wait"#)
        var output = process.lines.makeAsyncIterator()
        let first = await output.next()
        let child = try #require(first.flatMap { pid_t($0) })
        defer { kill(child, SIGKILL) }
        process.stop(grace: 1)
        #expect(await process.exit() == .signal(SIGTERM))
        try await untilGone(child)
    }

    /// Stopped only after it ended by itself: what it left is still told to quit.
    @Test(.timeLimit(.minutes(1))) func whatAProgramLeftRunningIsStoppedToo() async throws {
        let process = try shell("sleep 1000 & echo $!")
        var output = process.lines.makeAsyncIterator()
        let first = await output.next()
        let child = try #require(first.flatMap { pid_t($0) })
        defer { kill(child, SIGKILL) }
        #expect(await process.exit() == .status(0))
        #expect(kill(child, 0) == 0)
        process.stop()
        try await untilGone(child)
    }

    /// A busy Tact is not a quiet program: what it wrote counts from when it came, though nobody has taken it yet.
    @Test(.timeLimit(.minutes(1))) func aLineCountsFromWhenItCameNotFromWhenItIsTaken() async throws {
        let before = SuspendingClock().now
        let process = try shell("echo first; sleep 1000")
        defer { killpg(process.pid, SIGKILL) }
        // Nobody reads `lines` here.
        while process.lastLine == nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        let came = try #require(process.lastLine)
        #expect(came >= before)
        #expect(came <= SuspendingClock().now)
    }

    /// It would stay far longer than the test may take. Nothing tells when a program that isn't Tact's own child ends.
    private func untilGone(_ pid: pid_t) async throws {
        while kill(pid, 0) == 0 {
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// It says why and quits at once, before anyone has looked.
    @Test(.timeLimit(.minutes(1))) func allOfStandardErrorIsThereAtTheEnd() async throws {
        for _ in 0..<50 {
            let process = try shell("head -c 60000 /dev/zero | tr '\\0' w >&2; echo reason >&2; exit 1")
            #expect(await process.exit() == .status(1))
            #expect(await process.errorText().hasSuffix("wreason\n"))
        }
    }

    /// What is left running has standard error too, and never stops writing there.
    @Test(.timeLimit(.minutes(1))) func standardErrorEndsWithTheProgramToo() async throws {
        let process = try shell("echo why >&2; (while :; do echo more >&2; sleep 0.2; done) & exit 1")
        defer { killpg(process.pid, SIGKILL) }
        #expect(await process.exit() == .status(1))
        #expect(await process.errorText().hasPrefix("why\n"))
    }

    /// The write ends of those that were made are closed: their readers are at the end.
    @Test func aPipeThatCannotBeMadeClosesTheOthers() throws {
        var readers: [Int32] = []
        defer { readers.forEach { close($0) } }
        #expect(throws: ChildProcess.StartError.failed(EMFILE)) {
            _ = try ChildProcess.pipes(3) {
                guard readers.count < 2 else {
                    throw ChildProcess.StartError.failed(EMFILE)
                }
                let ends = try ChildProcess.pipe()
                readers.append(fcntl(ends.read, F_DUPFD_CLOEXEC, 0))
                return ends
            }
        }
        #expect(readers.count == 2)
        for reader in readers {
            var wanted = pollfd(fd: reader, events: Int16(POLLIN), revents: 0)
            let ready = poll(&wanted, 1, 0)
            let events = Int32(wanted.revents)
            #expect(ready == 1)
            #expect(events & POLLHUP != 0)
        }
    }

    /// Quiet for longer than the pipe is looked at, but not done.
    @Test func waitsForAProgramThatIsQuiet() async throws {
        let process = try shell("echo first; sleep 2.5; echo last")
        #expect(await lines(of: process) == ["first", "last"])
    }
}
