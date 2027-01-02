import Foundation
import os

/// How long a run of a tool may take.
struct CLILimit: Sendable, Equatable {
    /// As long as it likes within this time.
    let total: Duration
    /// After that, for as long as it isn't quiet for longer than this. Nil for a tool that says nothing while it works:
    /// its time is over then.
    let silence: Duration?

    init(total: TimeInterval, silence: TimeInterval? = nil) {
        self.total = .seconds(total)
        self.silence = silence.map { .seconds($0) }
    }

    /// When it is stopped if it says nothing more.
    func deadline(started: SuspendingClock.Instant, lastLine: SuspendingClock.Instant) -> SuspendingClock.Instant {
        let end = started.advanced(by: total)
        return silence.map { max(end, lastLine.advanced(by: $0)) } ?? end
    }

    /// How long nothing came when it is stopped at `now`, in whole minutes: of a tool that says nothing, its whole time.
    func minutes(started: SuspendingClock.Instant, lastLine: SuspendingClock.Instant, now: SuspendingClock.Instant) -> Int {
        let waited = silence == nil ? total : lastLine.duration(to: now)
        return max(1, Int((waited / .seconds(60)).rounded()))
    }
}

/// What one finished run of a tool left behind.
struct CLIRun: Sendable {
    let lines: [String]
    let exit: ChildProcess.Exit
    let errorText: String
    /// Tact stopped it, because nothing came for this many minutes.
    let timedOut: Int?

    /// Runs the tool once with `text` on its standard input, where no other program on the Mac can read
    /// it, and waits for its end. A cancelled task stops it; what it got can't be taken back.
    static func run(_ install: CLIInstall, arguments: [String], folder: URL, text: String, limit: CLILimit) async throws -> CLIRun {
        let process = try ChildProcess(install.executable, arguments: arguments, environment: install.environment, directory: folder)
        process.send(Data(text.utf8))
        // The tool doesn't work on while the Mac sleeps, so that time doesn't count.
        let clock = SuspendingClock()
        let started = clock.now
        let lastLine = OSAllocatedUnfairLock(initialState: started)
        let timedOut = OSAllocatedUnfairLock<Int?>(initialState: nil)
        let timer = Task {
            var deadline = limit.deadline(started: started, lastLine: started)
            while clock.now < deadline {
                do {
                    try await Task.sleep(until: deadline, clock: clock)
                } catch {
                    return
                }
                // Later by now if it said something meanwhile.
                deadline = limit.deadline(started: started, lastLine: lastLine.withLock { $0 })
            }
            let minutes = limit.minutes(started: started, lastLine: lastLine.withLock { $0 }, now: clock.now)
            timedOut.withLock { $0 = minutes }
            process.stop()
        }
        defer { timer.cancel() }
        return await withTaskCancellationHandler {
            var lines: [String] = []
            for await line in process.lines {
                lastLine.withLock { $0 = clock.now }
                lines.append(line)
            }
            let exit = await process.exit()
            return CLIRun(lines: lines, exit: exit, errorText: process.errorText, timedOut: timedOut.withLock { $0 })
        } onCancel: {
            process.stop()
        }
    }
}
