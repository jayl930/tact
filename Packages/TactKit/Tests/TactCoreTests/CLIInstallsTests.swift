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

    /// Two summaries at once: the second waits for the search of the first.
    @Test func aSearchUnderWayIsJoined() async throws {
        let install = try program()
        let searches = Searches([found(install)])
        let (gate, open) = AsyncStream<Void>.makeStream()
        let installs = CLIInstalls { _, _ in
            let answer = searches.next()
            for await _ in gate {}
            return answer
        }
        async let first = installs.install(of: .codex, preferred: nil)
        async let second = installs.install(of: .codex, preferred: nil)
        while searches.count == 0 {
            try await Task.sleep(for: .milliseconds(5))
        }
        open.finish()
        let results = await [first, second]
        #expect(results == [.success(install), .success(install)])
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

    /// Without asking the shell: the user said where it is.
    @Test func aChosenFileThatIsGoneIsMissing() async {
        #expect(await CLILocator.find(.codex, preferred: "/nonexistent/codex") == CLISearch(install: nil, isCertain: true))
    }
}
