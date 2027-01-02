import Foundation
import os
import Testing
@testable import TactCore

/// Where the tools are, with made-up searches: none starts a shell.
@Suite struct CLIInstallsTests {
    private struct Answers {
        var answers: [CLISearch]
        var count = 0
    }

    /// Gives the answers in order, the last one again and again, and counts how often it was asked.
    private final class Searches: Sendable {
        private let state: OSAllocatedUnfairLock<Answers>

        init(_ answers: [CLISearch]) {
            state = OSAllocatedUnfairLock(initialState: Answers(answers: answers))
        }

        var count: Int { state.withLock { $0.count } }

        func next() -> CLISearch {
            state.withLock { state in
                state.count += 1
                return state.answers.count > 1 ? state.answers.removeFirst() : state.answers[0]
            }
        }
    }

    private func installs(_ searches: Searches) -> CLIInstalls {
        CLIInstalls { _, _ in searches.next() }
    }

    private func program() throws -> CLIInstall {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("TactFakeInstall-\(UUID().uuidString)")
        try "#!/bin/sh\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return CLIInstall(executable: file, environment: [:])
    }

    private func found(_ install: CLIInstall, isCertain: Bool = true) -> CLISearch {
        CLISearch(install: install, isCertain: isCertain)
    }

    @Test func aToolIsLookedForOnce() async throws {
        let install = try program()
        let searches = Searches([found(install)])
        let installs = installs(searches)
        #expect(await installs.install(of: .codex, preferred: nil) == .success(install))
        // A field left empty is no choice.
        #expect(await installs.install(of: .codex, preferred: " ") == .success(install))
        #expect(searches.count == 1)
        // Another tool, or a file the user chose, is another search.
        _ = await installs.install(of: .claude, preferred: nil)
        _ = await installs.install(of: .codex, preferred: "/opt/codex")
        #expect(searches.count == 3)
    }

    @Test func aFileThatIsGoneIsLookedForAgain() async throws {
        let (old, new) = (try program(), try program())
        let searches = Searches([found(old), found(new)])
        let installs = installs(searches)
        #expect(await installs.install(of: .codex, preferred: nil) == .success(old))
        try FileManager.default.removeItem(at: old.executable)
        #expect(await installs.install(of: .codex, preferred: nil) == .success(new))
        #expect(searches.count == 2)
    }

    @Test func theUserCanLookAgain() async throws {
        let (old, new) = (try program(), try program())
        let searches = Searches([found(old), found(new)])
        let installs = installs(searches)
        #expect(await installs.install(of: .codex, preferred: nil) == .success(old))
        #expect(await installs.install(of: .codex, preferred: nil, again: true) == .success(new))
        #expect(await installs.install(of: .codex, preferred: nil) == .success(new))
        #expect(searches.count == 2)
    }

    private typealias Found = Result<CLIInstall, CLIFailure>

    /// Says that it is here and asks in one go: who gets to the actor after that finds it waiting.
    private func ask(_ installs: isolated CLIInstalls, here: AsyncStream<Void>.Continuation) async -> Found {
        here.yield()
        return await installs.install(of: .codex, preferred: nil)
    }

    /// Comes back once nobody else is at work in there.
    private func pass(_ installs: isolated CLIInstalls) {}

    /// Two summaries at once: the second waits for the search of the first.
    @Test(.timeLimit(.minutes(1))) func aSearchUnderWayIsJoined() async throws {
        let install = try program()
        let searches = Searches([found(install)])
        let (gate, open) = AsyncStream<Void>.makeStream()
        let installs = CLIInstalls { _, _ in
            let answer = searches.next()
            for await _ in gate {}
            return answer
        }
        let (arrivals, here) = AsyncStream<Void>.makeStream()
        let first = Task { await ask(installs, here: here) }
        let second = Task { await ask(installs, here: here) }
        var arrived = arrivals.makeAsyncIterator()
        _ = await arrived.next()
        _ = await arrived.next()
        await pass(installs)
        // Both wait now: nothing was found yet that the later one could have been given.
        open.finish()
        #expect(await first.value == .success(install))
        #expect(await second.value == .success(install))
        #expect(searches.count == 1)
    }

    /// It doesn't hold up the one behind it in line for as long as a shell takes. The search goes on for the next.
    @Test(.timeLimit(.minutes(1))) func whoIsCancelledStopsWaitingAtOnce() async throws {
        let install = try program()
        let searches = Searches([found(install)])
        let (gate, open) = AsyncStream<Void>.makeStream()
        let installs = CLIInstalls { _, _ in
            let answer = searches.next()
            for await _ in gate {}
            return answer
        }
        let (arrivals, here) = AsyncStream<Void>.makeStream()
        let stopped = Task { await ask(installs, here: here) }
        var arrived = arrivals.makeAsyncIterator()
        _ = await arrived.next()
        await pass(installs)
        stopped.cancel()
        #expect(await stopped.value == .failure(.failed("")))
        open.finish()
        #expect(await installs.install(of: .codex, preferred: nil) == .success(install))
        #expect(searches.count == 1)
    }

    @Test func aToolThatIsNotThereIsLookedForEachTime() async throws {
        let install = try program()
        let searches = Searches([CLISearch(install: nil, isCertain: true), found(install)])
        let installs = installs(searches)
        #expect(await installs.install(of: .codex, preferred: nil) == .failure(.missing))
        #expect(await installs.install(of: .codex, preferred: nil) == .success(install))
    }

    /// It can still be there, and one that was found anyway is not kept: it can lack the PATH it needs.
    @Test func withoutTheShellsAnswerNothingIsCertain() async throws {
        let install = try program()
        let searches = Searches([CLISearch(install: nil, isCertain: false), found(install, isCertain: false), found(install)])
        let installs = installs(searches)
        #expect(await installs.install(of: .codex, preferred: nil) == .failure(.shellSilent))
        for _ in 0..<3 {
            #expect(await installs.install(of: .codex, preferred: nil) == .success(install))
        }
        #expect(searches.count == 3)
    }

    // MARK: The login shell

    private func shell(_ script: String) throws -> String {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("TactFakeShell-\(UUID().uuidString)")
        try ("#!/bin/sh\n" + script + "\n").write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return file.path
    }

    /// One that says no was heard; only one that says nothing leaves it open where the tool is.
    @Test(.timeLimit(.minutes(1))) func aShellThatRefusesIsNotOneThatIsSilent() async throws {
        let answers = try shell(#"PATH=/a:/b; for question; do :; done; echo Hello; eval "$question""#)
        #expect(await CLILocator.shellPath(of: answers, timeout: 1_000) == .path(["/a", "/b"]))
        #expect(await CLILocator.shellPath(of: try shell("echo 'Unknown option' >&2; exit 1"), timeout: 1_000) == .refused)
        #expect(await CLILocator.shellPath(of: try shell("echo Hello"), timeout: 1_000) == .refused)
        #expect(await CLILocator.shellPath(of: try shell("exec sleep 1000"), timeout: 0.3) == .silent)
    }

    @Test func cshIsAskedInItsOwnWay() {
        #expect(CLILocator.shellFlags("/bin/zsh") == ["-l", "-i", "-c"])
        #expect(CLILocator.shellFlags("/bin/csh") == ["-i", "-c"])
        #expect(CLILocator.shellFlags("/opt/homebrew/bin/tcsh") == ["-i", "-c"])
    }

    /// Without asking the shell: the user said where it is.
    @Test func aChosenFileThatIsGoneIsMissing() async {
        #expect(await CLILocator.find(.codex, preferred: "/nonexistent/codex") == CLISearch(install: nil, isCertain: true))
    }
}
