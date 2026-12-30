import Foundation
import Testing
@testable import TactCore

/// Lines as Claude Code 2.1.357 gives them.
@Suite struct ClaudeClientTests {
    private let succeeded = ChildProcess.Exit.status(0)
    private let failed = ChildProcess.Exit.status(1)

    private func result(_ text: String, isError: Bool = false, status: String = "null") throws -> ClaudeResult {
        let line = #"{"type":"result","subtype":"success","is_error":\#(isError),"api_error_status":\#(status),"result":"\#(text)"}"#
        return try #require(ClaudeResult(line: line))
    }

    @Test func readsTheResultAndNoOtherLine() throws {
        #expect(try result("- 시안 두 개").text == "- 시안 두 개")
        #expect(ClaudeResult(line: #"{"type":"system","subtype":"init"}"#) == nil)
        #expect(ClaudeResult(line: "not json") == nil)
    }

    /// "verbose" in the user's settings turns the one line into a list of everything that happened.
    @Test func findsTheResultInAListOfEvents() throws {
        let start = #"{"type":"system","subtype":"init","tools":[]}"#
        let answer = #"{"type":"result","subtype":"success","is_error":false,"result":"- 시안 두 개"}"#
        let read = try #require(ClaudeResult(line: "[\(start),\(answer)]"))
        #expect(read.text == "- 시안 두 개")
        #expect(!read.isError)
        #expect(ClaudeResult(line: "[\(start)]") == nil)
        #expect(ClaudeResult(line: "[]") == nil)
    }

    @Test func anErrorIsNeverTheSummary() throws {
        #expect(ClaudeClient.outcome(result: try result("- done"), exit: succeeded, errorText: "") == .success("- done"))
        #expect(ClaudeClient.outcome(result: try result(""), exit: succeeded, errorText: "") == .failure(.noSummary("")))
        // It says "success" there too.
        let signedOut = try result("Not logged in · Please run /login", isError: true)
        #expect(ClaudeClient.outcome(result: signedOut, exit: failed, errorText: "") == .failure(.cli(.claude, .signedOut)))
        #expect(ClaudeClient.outcome(result: signedOut, exit: succeeded, errorText: "") == .failure(.cli(.claude, .signedOut)))
    }

    @Test func anOptionItDoesNotKnowMeansItIsOld() {
        let said = "error: unknown option '--safe-mode'"
        #expect(ClaudeClient.outcome(result: nil, exit: failed, errorText: said + "\n") == .failure(.cli(.claude, .outdated(said))))
    }

    @Test func otherReasons() {
        #expect(ClaudeClient.failure("You've hit your session limit · resets 3pm") == .cli(.claude, .limit))
        #expect(ClaudeClient.failure("Credit balance is too low") == .cli(.claude, .limit))
        #expect(ClaudeClient.failure("Prompt is too long") == .cli(.claude, .tooLong))
        #expect(ClaudeClient.failure("env: node: No such file or directory") == .cli(.claude, .missing))
        #expect(ClaudeClient.failure("Invalid token", status: 401) == .cli(.claude, .signedOut))
        let model = "There's an issue with the selected model (nope). It may not exist or you may not have access to it."
        #expect(ClaudeClient.failure(model, status: 404) == .cli(.claude, .settings(model)))
        #expect(ClaudeClient.failure("API Error: 500") == .cli(.claude, .failed("API Error: 500")))
    }

    @Test func startsWithNoToolsAndNothingOfTheUsersSetup() throws {
        let plain = ClaudeClient.arguments(CLIConnection())
        #expect(plain.first == "-p")
        #expect(plain.contains("--safe-mode"))
        #expect(plain.contains("--no-session-persistence"))
        let tools = try #require(plain.firstIndex(of: "--tools"))
        #expect(plain[tools + 1].isEmpty)
        #expect(Array(plain.suffix(2)) == ["--model", "default"])
        let chosen = ClaudeClient.arguments(CLIConnection(model: "sonnet", effort: "low"))
        #expect(Array(chosen.suffix(4)) == ["--model", "sonnet", "--effort", "low"])
    }
}

@Suite struct ClaudeCatalogTests {
    private func greeting(_ models: String) -> String {
        #"{"type":"control_response","response":{"subtype":"success","request_id":"tact","response":{"models":[\#(models)]}}}"#
    }

    private let standard = #"{"value":"default","resolvedModel":"claude-opus-5-6[1m]","displayName":"Default (recommended)","description":"Use it"}"#
    private let opus = #"""
        {"value":"opus","resolvedModel":"claude-opus-5-6","displayName":"Opus","description":"Opus 5.6 · For complex work",
        "supportedEffortLevels":["low","high"]}
        """#
    private let haiku = #"{"value":"haiku","resolvedModel":"claude-haiku-5-5","displayName":"Haiku","description":"Fastest"}"#

    @Test func theDefaultIsOneOfTheModels() throws {
        let models = try #require(ClaudeCatalogReader.models(line: greeting([standard, opus, haiku].joined(separator: ","))))
        #expect(models.map(\.id) == ["opus", "haiku"])
        #expect(models.map(\.name) == ["Opus 5.6", "Haiku"])
        #expect(models.map(\.isDefault) == [true, false])
        #expect(models[0].efforts.map(\.value) == ["low", "high"])
        #expect(models[1].efforts.isEmpty)
    }

    @Test func aDefaultThatIsNoneOfThemIsListedItself() throws {
        let models = try #require(ClaudeCatalogReader.models(line: greeting([standard, haiku].joined(separator: ","))))
        #expect(models.map(\.id) == ["default", "haiku"])
        #expect(models[0].name == "claude-opus-5-6")
        #expect(models[0].isDefault)
        #expect(ClaudeCatalogReader.models(line: #"{"type":"active_goal","value":null}"#) == nil)
    }

    @Test func readsTheAccount() {
        let signedIn = ClaudeCatalogReader.account(in: #"{"loggedIn": true, "authMethod": "claude.ai", "subscriptionType": "max"}"#)
        #expect(signedIn.signedIn)
        #expect(signedIn.plan == "max")
        #expect(!ClaudeCatalogReader.account(in: #"{"loggedIn": false, "authMethod": "none"}"#).signedIn)
        #expect(!ClaudeCatalogReader.account(in: "").signedIn)
    }
}

/// Runs a made-up `claude`: a shell script that answers the way Claude Code does, so no test needs it,
/// an account or the network.
@Suite struct ClaudeRunTests {
    private static let script = #"""
        #!/bin/sh
        if [ "$1" = "auth" ]; then
          printf '%s\n' '{' '  "loggedIn": true,' '  "subscriptionType": "pro"' '}'
          exit 0
        fi
        model=""
        while [ $# -gt 0 ]; do
          if [ "$1" = "--model" ]; then model="$2"; shift; fi
          shift
        done
        text=$(cat)
        case "$text" in
          *control_request*)
            printf '%s\n' '{"type":"active_goal","value":null}'
            printf '%s%s%s\n' '{"type":"control_response","response":{"subtype":"success","request_id":"tact","response":{"models":[' \
              '{"value":"default","resolvedModel":"claude-sonnet-5-6","displayName":"Default"},' \
              '{"value":"sonnet","resolvedModel":"claude-sonnet-5-6","displayName":"Sonnet"}]}}}'
            exit 0 ;;
        esac
        case "$FAKE_MODE" in
          slow) sleep 30 ;;
          model) printf '{"type":"result","subtype":"success","is_error":false,"result":"%s"}' "$model" ;;
          fail) printf '%s\n' '{"type":"result","subtype":"success","is_error":true,"result":"You have reached your usage limit"}'; exit 1 ;;
          *) printf '{"type":"result","subtype":"success","is_error":false,"result":"요약: %s"}' "$text" ;;
        esac
        """#

    private func install(mode: String) throws -> CLIInstall {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("TactFakeClaude-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let claude = folder.appendingPathComponent("claude")
        try Self.script.write(to: claude, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)
        return CLIInstall(executable: claude, version: "0.0.1", environment: ["PATH": "/usr/bin:/bin", "FAKE_MODE": mode])
    }

    @Test func givesTheAnswer() async throws {
        let result = await ClaudeClient.run(try install(mode: "ok"), connection: CLIConnection(), text: "회의록 글", timeout: 20)
        #expect(result == .success("요약: 회의록 글"))
    }

    @Test func withoutAModelItRunsTheOneTheListCallsTheDefault() async throws {
        let install = try install(mode: "model")
        let standard = await ClaudeClient.run(install, connection: CLIConnection(), text: "글", timeout: 20)
        #expect(standard == .success("sonnet"))
        let chosen = await ClaudeClient.run(install, connection: CLIConnection(model: "haiku"), text: "글", timeout: 20)
        #expect(chosen == .success("haiku"))
    }

    @Test func saysWhyItFailed() async throws {
        let result = await ClaudeClient.run(try install(mode: "fail"), connection: CLIConnection(), text: "글", timeout: 20)
        #expect(result == .failure(.cli(.claude, .limit)))
    }

    @Test func stopsWhenItTakesTooLong() async throws {
        let started = Date()
        let result = await ClaudeClient.run(try install(mode: "slow"), connection: CLIConnection(), text: "글", timeout: 1)
        #expect(result == .failure(.cli(.claude, .timedOut(1))))
        // The program would take 30 seconds. A busy machine needs some itself.
        #expect(Date().timeIntervalSince(started) < 25)
    }

    @Test func readsTheCatalog() async throws {
        let catalog = try await ClaudeCatalogReader.read(try install(mode: "ok"), timeout: 10).get()
        #expect(catalog.signedIn)
        #expect(catalog.plan == "pro")
        #expect(catalog.models.map(\.id) == ["sonnet"])
    }

    @Test func aClaudeCodeThatIsNotThereIsMissing() async {
        let install = CLIInstall(executable: URL(fileURLWithPath: "/nonexistent/claude"), version: nil, environment: [:])
        let result = await ClaudeClient.run(install, connection: CLIConnection(), text: "글", timeout: 5)
        #expect(result == .failure(.cli(.claude, .missing)))
    }
}
