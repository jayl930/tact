import Foundation
import Testing
@testable import TactCore

/// Runs a made-up `codex`: a shell script that answers the way Codex does, so no test needs Codex, an
/// account or the network.
@Suite struct CodexRunTests {
    /// `exec`: prints Codex's lines, writes what it read to the `-o` file. FAKE_MODE picks how it ends.
    /// `app-server`: answers account/read and model/list by their ids.
    private static let script = #"""
        #!/bin/sh
        if [ "$1" = "app-server" ]; then
          while IFS= read -r line; do
            case "$line" in
              *'"id":2'*) printf '%s\n' '{"id":2,"result":{"account":{"type":"chatgpt","planType":"plus"},"requiresOpenaiAuth":true}}' ;;
              *'"id":3'*) printf '%s\n' '{"method":"account/updated","params":{}}'
                          printf '%s%s%s\n' '{"id":3,"result":{"data":[{"id":"gpt-6.2-sol","displayName":"GPT-6.2-Sol",' \
                            '"hidden":false,"isDefault":true,"defaultReasoningEffort":"low",' \
                            '"supportedReasoningEfforts":[{"reasoningEffort":"low","description":"Fast"}]}],"nextCursor":null}}' ;;
            esac
          done
          exit 0
        fi
        out=""
        while [ $# -gt 0 ]; do
          if [ "$1" = "-o" ]; then out="$2"; shift; fi
          shift
        done
        text=$(cat)
        printf '%s\n' '{"type":"thread.started","thread_id":"t"}' '{"type":"turn.started"}'
        case "$FAKE_MODE" in
          slow) sleep 30 ;;
          fail) printf '%s\n' '{"type":"turn.failed","error":{"message":"You have hit your usage limit."}}'; : > "$out"; exit 1 ;;
          *) printf '요약: %s' "$text" > "$out"
             printf '%s\n' '{"type":"item.completed","item":{"id":"item_0","type":"agent_message","text":"done"}}'
             printf '%s\n' '{"type":"turn.completed","usage":{}}' ;;
        esac
        """#

    private func install(mode: String) throws -> CLIInstall {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("TactFakeCodex-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let codex = folder.appendingPathComponent("codex")
        try Self.script.write(to: codex, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: codex.path)
        return CLIInstall(executable: codex, version: "0.0.1", environment: ["PATH": "/usr/bin:/bin", "FAKE_MODE": mode])
    }

    @Test func givesTheAnswerItWrote() async throws {
        let result = await CodexClient.run(try install(mode: "ok"), connection: CLIConnection(model: "gpt-6.2-sol"),
                                           text: "회의록 글", timeout: 20)
        #expect(result == .success("요약: 회의록 글"))
    }

    @Test func sendsALongTextWhole() async throws {
        let text = String(repeating: "가나다라마바사 ", count: 40_000)
        let result = await CodexClient.run(try install(mode: "ok"), connection: CLIConnection(), text: text, timeout: 20)
        #expect(result == .success("요약: " + text.trimmingCharacters(in: .whitespaces)))
    }

    @Test func saysWhyItFailed() async throws {
        let result = await CodexClient.run(try install(mode: "fail"), connection: CLIConnection(), text: "글", timeout: 20)
        #expect(result == .failure(.cli(.codex, .limit)))
    }

    @Test func stopsWhenItTakesTooLong() async throws {
        let started = Date()
        let result = await CodexClient.run(try install(mode: "slow"), connection: CLIConnection(), text: "글", timeout: 1)
        #expect(result == .failure(.cli(.codex, .timedOut(1))))
        // The program would take 30 seconds. A busy machine needs some itself.
        #expect(Date().timeIntervalSince(started) < 25)
    }

    @Test func stopsWhenCancelled() async throws {
        let install = try install(mode: "slow")
        let started = Date()
        let task = Task { await CodexClient.run(install, connection: CLIConnection(), text: "글", timeout: 60) }
        try await Task.sleep(for: .milliseconds(500))
        task.cancel()
        _ = await task.value
        // The program would take 30 seconds. A busy machine needs some itself.
        #expect(Date().timeIntervalSince(started) < 25)
    }

    @Test func readsTheCatalogFromTheAppServer() async throws {
        let result = await CodexCatalogReader.read(try install(mode: "ok"), timeout: 10)
        let catalog = try result.get()
        #expect(catalog.signedIn)
        #expect(catalog.plan == "plus")
        #expect(catalog.models.map(\.id) == ["gpt-6.2-sol"])
        #expect(catalog.defaultEffort(of: nil) == "low")
    }

    @Test func summariesTakeTurns() async throws {
        let turns = CLITurns()
        #expect(await turns.takeUnlessCancelled())
        let second = Task { () -> Date? in
            let taken = await turns.takeUnlessCancelled()
            return taken ? Date() : nil
        }
        try await Task.sleep(for: .milliseconds(300))
        let given = Date()
        await turns.give()
        let got = try #require(await second.value)
        #expect(got >= given)
        await turns.give()
        // Free again: a third one doesn't wait.
        #expect(await turns.takeUnlessCancelled())
        await turns.give()
    }

    @Test func aCodexThatIsNotThereIsMissing() async {
        let install = CLIInstall(executable: URL(fileURLWithPath: "/nonexistent/codex"), version: nil, environment: [:])
        let result = await CodexClient.run(install, connection: CLIConnection(), text: "글", timeout: 5)
        #expect(result == .failure(.cli(.codex, .missing)))
    }
}
