import Darwin
import Foundation
import os

/// A program Tact starts and talks to through pipes, such as the user's own Codex or Claude Code. It runs in a process
/// group of its own, so stopping it also stops what it started, and nothing else would stop it when Tact quits.
public final class ChildProcess: @unchecked Sendable {
    /// The programs that run now.
    public final class Running: Sendable {
        /// By pid, which is their group's too. One that ended isn't here: its pid can be another program's.
        let pids = OSAllocatedUnfairLock(initialState: Set<pid_t>())

        func add(_ pid: pid_t) {
            pids.withLock { _ = $0.insert(pid) }
        }

        func remove(_ pid: pid_t) {
            pids.withLock { _ = $0.remove(pid) }
        }

        /// Asks all of them, and everything they started, to quit. For when Tact quits itself: it waits for nothing.
        public func stopAll() {
            pids.withLock { pids in
                for pid in pids {
                    killpg(pid, SIGTERM)
                }
            }
        }
    }

    public static let running = Running()

    /// How it ended.
    public enum Exit: Sendable, Equatable {
        case status(Int32)
        case signal(Int32)

        public var succeeded: Bool { self == .status(0) }
    }

    public enum StartError: Error, Equatable {
        /// The system's error number from posix_spawn or pipe.
        case failed(Int32)
    }

    public let pid: pid_t
    /// Every line it writes to its standard output, as it comes. Ends soon after the program does, even when
    /// something it left running still holds the pipe.
    public let lines: AsyncStream<String>
    private let input: Int32
    private let running: Running
    private let writes = DispatchQueue(label: "Kryptic.Tact.ChildProcess.input")
    private let state = OSAllocatedUnfairLock(initialState: State())

    private struct State {
        var exit: Exit?
        var lastLine: SuspendingClock.Instant?
        /// It has ended, but something it started is still there.
        var leftSomething = false
        var waiting: [CheckedContinuation<Exit, Never>] = []
        var errorTail = Data()
        /// All it wrote to its standard error is in `errorTail`.
        var errorsEnded = false
        var waitingForErrors: [CheckedContinuation<Void, Never>] = []
        var inputClosed = false
    }

    /// The most of its standard error that is kept: the end, where the reason usually is.
    static let errorLimit = 16_384

    /// Starts `executable` with exactly these arguments and this environment, in `directory`. Nothing of
    /// Tact's own file descriptors reaches it. It is one of `running` until it has ended.
    public init(_ executable: URL, arguments: [String], environment: [String: String], directory: URL? = nil,
                running: Running = ChildProcess.running) throws {
        let pipes = try Self.pipes(3)
        let (stdin, stdout, stderr) = (pipes[0], pipes[1], pipes[2])
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, stdin.read, 0)
        posix_spawn_file_actions_adddup2(&actions, stdout.write, 1)
        posix_spawn_file_actions_adddup2(&actions, stderr.write, 2)
        if let directory {
            posix_spawn_file_actions_addchdir_np(&actions, directory.path)
        }
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // Its own group (so a stop reaches its children), only the three pipes open, signals as new.
        let flags = POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK
        posix_spawnattr_setflags(&attributes, Int16(flags))
        posix_spawnattr_setpgroup(&attributes, 0)
        var all = sigset_t()
        sigfillset(&all)
        posix_spawnattr_setsigdefault(&attributes, &all)
        var none = sigset_t()
        sigemptyset(&none)
        posix_spawnattr_setsigmask(&attributes, &none)

        let argv = ([executable.path] + arguments).map { strdup($0) } + [nil]
        let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            argv.forEach { free($0) }
            envp.forEach { free($0) }
        }
        var pid: pid_t = 0
        let spawned = posix_spawn(&pid, executable.path, &actions, &attributes, argv, envp)
        // The child has its ends now.
        close(stdin.read)
        close(stdout.write)
        close(stderr.write)
        guard spawned == 0 else {
            close(stdin.write)
            close(stdout.read)
            close(stderr.read)
            throw StartError.failed(spawned)
        }
        running.add(pid)
        self.pid = pid
        self.running = running
        input = stdin.write
        // A write after it quit must not stop Tact with SIGPIPE.
        _ = fcntl(input, F_SETNOSIGPIPE, 1)
        let (lines, continuation) = AsyncStream<String>.makeStream()
        self.lines = lines
        readLines(stdout.read, into: continuation)
        readErrors(stderr.read)
        waitForExit()
    }

    /// What it wrote to its standard error, its last part. Waits until it has ended and all of that is read: it can
    /// say why and quit at once, before anyone has looked.
    public func errorText() async -> String {
        await withCheckedContinuation { continuation in
            let ended = state.withLock { state -> Bool in
                if !state.errorsEnded {
                    state.waitingForErrors.append(continuation)
                }
                return state.errorsEnded
            }
            if ended {
                continuation.resume()
            }
        }
        return Self.text(state.withLock { $0.errorTail })
    }

    /// Gives it `data` on its standard input, and then closes that if `last`. Writes happen in order,
    /// off the caller's thread: a big transcript fills the pipe before it is read.
    public func send(_ data: Data, last: Bool = true) {
        let input = input
        writes.async { [self] in
            guard !state.withLock({ $0.inputClosed }) else {
                return
            }
            data.withUnsafeBytes { buffer in
                guard let start = buffer.baseAddress else {
                    return
                }
                var offset = 0
                while offset < buffer.count {
                    let written = Darwin.write(input, start + offset, buffer.count - offset)
                    if written < 0 {
                        if errno == EINTR {
                            continue
                        }
                        break
                    }
                    offset += written
                }
            }
            if last {
                closeInput()
            }
        }
    }

    /// Closes its standard input without sending anything more.
    public func closeInput() {
        let close = state.withLock { state -> Bool in
            defer { state.inputClosed = true }
            return !state.inputClosed
        }
        if close {
            Darwin.close(input)
        }
    }

    /// Waits until it has ended.
    public func exit() async -> Exit {
        await withCheckedContinuation { continuation in
            let ended = state.withLock { state -> Exit? in
                if state.exit == nil {
                    state.waiting.append(continuation)
                }
                return state.exit
            }
            if let ended {
                continuation.resume(returning: ended)
            }
        }
    }

    public var hasExited: Bool { state.withLock { $0.exit != nil } }

    /// When its last line so far came out of the pipe, which can be well before anyone takes it from `lines`: Tact
    /// being busy is not the program being quiet. Nil before the first. The time the Mac sleeps doesn't count.
    public var lastLine: SuspendingClock.Instant? { state.withLock { $0.lastLine } }

    /// Whether it, or something it started, can still be there. The system gives their group's number to nobody
    /// else while one of them is left; after that it can be another program's.
    private var groupIsLeft: Bool { state.withLock { $0.exit == nil || $0.leftSomething } }

    /// Asks it and everything it started to quit, and makes those that are left do so after `grace` seconds: it can
    /// quit when asked while something it started doesn't.
    public func stop(grace: TimeInterval = 3) {
        guard groupIsLeft, killpg(pid, SIGTERM) == 0 else {
            return
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + grace) { [self] in
            if groupIsLeft {
                killpg(pid, SIGKILL)
            }
        }
    }

    deinit {
        closeInput()
        if !hasExited {
            killpg(pid, SIGKILL)
        }
    }

    /// UTF-8 text. The kept end of standard error can start in the middle of a character: that part goes.
    static func text<Bytes: Collection>(_ bytes: Bytes) -> String where Bytes.Element == UInt8 {
        for skip in 0...3 where skip <= bytes.count {
            if let text = String(bytes: bytes.dropFirst(skip), encoding: .utf8) {
                return text
            }
        }
        return ""
    }

    // MARK: Pipes

    /// As many pipes as asked for, or none: those that were made are closed again when one can't be.
    static func pipes(_ count: Int, make: () throws -> (read: Int32, write: Int32) = ChildProcess.pipe) throws -> [(read: Int32, write: Int32)] {
        var pipes: [(read: Int32, write: Int32)] = []
        do {
            for _ in 0..<count {
                pipes.append(try make())
            }
        } catch {
            for pipe in pipes {
                close(pipe.read)
                close(pipe.write)
            }
            throw error
        }
        return pipes
    }

    static func pipe() throws -> (read: Int32, write: Int32) {
        var ends: [Int32] = [0, 0]
        guard Darwin.pipe(&ends) == 0 else {
            throw StartError.failed(errno)
        }
        // Other programs Tact starts in other ways must not get these.
        _ = fcntl(ends[0], F_SETFD, FD_CLOEXEC)
        _ = fcntl(ends[1], F_SETFD, FD_CLOEXEC)
        return (ends[0], ends[1])
    }

    /// Reads all there is and closes the pipe. Its end only comes once everything that has it has quit, and
    /// a shell's startup files can leave something running with it: when the program itself has exited, `quiet`
    /// milliseconds without anything new are the end too.
    private static func readAll(_ pipeEnd: Int32, quiet: Int32, state: OSAllocatedUnfairLock<State>, give: (ArraySlice<UInt8>) -> Void) {
        let size = 65_536
        var buffer = [UInt8](repeating: 0, count: size)
        while true {
            // Asked before looking: all it wrote is in the pipe by then.
            let hasExited = state.withLock { $0.exit != nil }
            var wanted = pollfd(fd: pipeEnd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&wanted, 1, hasExited ? quiet : 1_000)
            if ready == 0 {
                if hasExited {
                    break
                }
                continue
            }
            let count = ready < 0 ? -1 : read(pipeEnd, &buffer, size)
            if count < 0, errno == EINTR || errno == EAGAIN {
                continue
            }
            guard count > 0 else {
                break
            }
            give(buffer[0..<count])
        }
        close(pipeEnd)
    }

    /// One line at a time.
    private func readLines(_ pipeEnd: Int32, into continuation: AsyncStream<String>.Continuation) {
        DispatchQueue.global(qos: .userInitiated).async { [state] in
            var pending = Data()
            Self.readAll(pipeEnd, quiet: 1_000, state: state) { chunk in
                pending.append(contentsOf: chunk)
                var hasLine = false
                while let newline = pending.firstIndex(of: 0x0A) {
                    continuation.yield(Self.text(pending[pending.startIndex..<newline]))
                    pending.removeSubrange(pending.startIndex...newline)
                    hasLine = true
                }
                if hasLine {
                    let now = SuspendingClock().now
                    state.withLock { $0.lastLine = now }
                }
            }
            if !pending.isEmpty {
                continuation.yield(Self.text(pending))
            }
            continuation.finish()
        }
    }

    private func readErrors(_ pipeEnd: Int32) {
        DispatchQueue.global(qos: .utility).async { [state] in
            // No wait for more once it has exited: its own words are in the pipe by then, and something it left
            // running could go on writing for as long as it likes.
            Self.readAll(pipeEnd, quiet: 0, state: state) { chunk in
                state.withLock { state in
                    state.errorTail.append(contentsOf: chunk)
                    if state.errorTail.count > Self.errorLimit {
                        state.errorTail.removeFirst(state.errorTail.count - Self.errorLimit)
                    }
                }
            }
            let waiting = state.withLock { state in
                state.errorsEnded = true
                defer { state.waitingForErrors = [] }
                return state.waitingForErrors
            }
            waiting.forEach { $0.resume() }
        }
    }

    private func waitForExit() {
        let pid = pid
        DispatchQueue.global(qos: .utility).async { [state, running] in
            var status: Int32 = 0
            while waitpid(pid, &status, 0) == -1, errno == EINTR {}
            running.remove(pid)
            // The macros of <sys/wait.h>: the low 7 bits name a signal, or are 0 for a normal end.
            let signal = status & 0x7F
            let exit: Exit = signal == 0 ? .status((status >> 8) & 0xFF) : .signal(signal)
            // Signal 0 is sent to nobody: it only tells whether anyone is there.
            let leftSomething = killpg(pid, 0) == 0
            let waiting = state.withLock { state in
                state.exit = exit
                state.leftSomething = leftSomething
                defer { state.waiting = [] }
                return state.waiting
            }
            waiting.forEach { $0.resume(returning: exit) }
        }
    }
}
