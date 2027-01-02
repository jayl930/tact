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

    /// A part of the answer, as it is written, is not the result.
    @Test func aPartOfTheAnswerIsNotTheResult() {
        let part = #"{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"- 시안"}}}"#
        #expect(ClaudeResult(line: part) == nil)
        #expect(ClaudeResult(line: #"{"type":"assistant","message":{"content":[{"type":"text","text":"- 시안"}]}}"#) == nil)
    }

    private func part(_ text: String) -> [String] {
        [
            #"{"type":"stream_event","event":{"type":"message_start","message":{"role":"assistant","content":[]}}}"#,
            #"{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"\#(text)"}}}"#,
            #"{"type":"assistant","message":{"role":"assistant","content":[{"type":"thinking","thinking":"","signature":"abc"}]}}"#,
            #"{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"\#(text)"}]}}"#,
            #"{"type":"stream_event","event":{"type":"content_block_stop","index":0}}"#,
        ]
    }

    private func end(_ reason: String) -> [String] {
        [
            #"{"type":"stream_event","event":{"type":"message_delta","delta":{"stop_reason":"\#(reason)","stop_sequence":null}}}"#,
            #"{"type":"stream_event","event":{"type":"message_stop"}}"#,
        ]
    }

    private let goOn = #"{"type":"user","message":{"role":"user","content":[{"type":"text","text":"Output token limit hit. Resume directly"}]}}"#

    private func last(_ text: String) -> String {
        #"{"type":"result","subtype":"success","is_error":false,"result":"\#(text)"}"#
    }

    /// Claude Code lets the model go on by itself, and its result is only what came after that.
    @Test func anAnswerCutAndContinuedIsWhole() {
        var lines: [String] = part("- one, ") + end("max_tokens")
        lines.append(goOn)
        lines += part("two") + end("end_turn")
        lines.append(last("two"))
        #expect(ClaudeClient.outcome(lines: lines, exit: succeeded, errorText: "") == .success("- one, two"))
    }

    @Test func anAnswerThatIsNotCutIsTheResult() {
        var lines: [String] = part("- draft") + end("end_turn")
        lines.append(last("- done"))
        #expect(ClaudeClient.outcome(lines: lines, exit: succeeded, errorText: "") == .success("- done"))
    }

    @Test func anAnswerThatStaysCutIsNoSummary() {
        let cut: [String] = part("- one, ") + end("max_tokens") + [last("- one, ")]
        #expect(ClaudeClient.outcome(lines: cut, exit: succeeded, errorText: "") == .failure(.interrupted("max_tokens")))
        let empty: [String] = end("max_tokens") + end("end_turn") + [last("")]
        #expect(ClaudeClient.outcome(lines: empty, exit: succeeded, errorText: "") == .failure(.interrupted("max_tokens")))
    }

    /// The connection broke in the middle, and the same was asked for anew.
    @Test func aPartThatIsWrittenAgainCountsOnce() {
        var lines: [String] = part("- one, ") + end("max_tokens")
        lines.append(goOn)
        lines += part("tw")
        lines += part("two") + end("end_turn")
        lines.append(last("two"))
        #expect(ClaudeText(lines: lines).text == "- one, two")
    }

    @Test func theReasonIsAtTheEndOfStandardError() {
        let warnings = String(repeating: "warning: model not found in cache\n", count: 100)
        #expect(ClaudeClient.outcome(result: nil, exit: failed, errorText: warnings + "Not logged in\n") == .failure(.cli(.claude, .signedOut)))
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
        #expect(ClaudeClient.failure(.message("You've hit your session limit · resets 3pm")) == .cli(.claude, .limit))
        #expect(ClaudeClient.failure(.message("Credit balance is too low")) == .cli(.claude, .limit))
        #expect(ClaudeClient.failure(.message("Prompt is too long")) == .cli(.claude, .tooLong))
        #expect(ClaudeClient.failure(.message("env: node: No such file or directory")) == .cli(.claude, .missing))
        #expect(ClaudeClient.failure(.message("Invalid token"), status: 401) == .cli(.claude, .signedOut))
        let model = "There's an issue with the selected model (nope). It may not exist or you may not have access to it."
        #expect(ClaudeClient.failure(.message(model), status: 404) == .cli(.claude, .settings(model)))
        #expect(ClaudeClient.failure(.message("API Error: 500")) == .cli(.claude, .failed("API Error: 500")))
    }

    @Test func startsWithNoToolsAndNothingOfTheUsersSetup() throws {
        let plain = ClaudeClient.arguments(CLIConnection())
        #expect(plain.first == "-p")
        #expect(plain.contains("--safe-mode"))
        #expect(plain.contains("--no-session-persistence"))
        let tools = try #require(plain.firstIndex(of: "--tools"))
        #expect(plain[tools + 1].isEmpty)
        #expect(Array(plain.suffix(2)) == ["--model", "default"])
        // Streamed, which Claude Code only does together with "verbose".
        let format = try #require(plain.firstIndex(of: "--output-format"))
        #expect(Array(plain[(format + 1)...(format + 3)]) == ["stream-json", "--verbose", "--include-partial-messages"])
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
            echo list >> "$0.starts"
            printf '%s\n' '{"type":"active_goal","value":null}'
            printf '%s%s%s\n' '{"type":"control_response","response":{"subtype":"success","request_id":"tact","response":{"models":[' \
              '{"value":"default","resolvedModel":"claude-sonnet-5-6","displayName":"Default"},' \
              '{"value":"sonnet","resolvedModel":"claude-sonnet-5-6","displayName":"Sonnet"}]}}}'
            exit 0 ;;
        esac
        echo summary >> "$0.starts"
        case "$FAKE_MODE" in
          slow) sleep 1000 ;;
          writes)
            for part in 1 2 3 4 5 6 7 8 9 10; do
              printf '%s\n' '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"a"}}}'
              sleep 0.5
            done
            printf '{"type":"result","subtype":"success","is_error":false,"result":"요약: %s"}' "$text" ;;
          refuse)
            if [ "$model" = "opus" ]; then
              printf '%s\n' '{"type":"result","is_error":true,"result":"There is an issue with the selected model (opus)."}'; exit 1
            fi
            printf '{"type":"result","subtype":"success","is_error":false,"result":"%s"}' "$model" ;;
          model) printf '{"type":"result","subtype":"success","is_error":false,"result":"%s"}' "$model" ;;
          fail) printf '%s\n' '{"type":"result","subtype":"success","is_error":true,"result":"You have reached your usage limit"}'; exit 1 ;;
          *) printf '{"type":"result","subtype":"success","is_error":false,"result":"요약: %s"}' "$text" ;;
        esac
        """#

    /// Longer than any of these takes: a busy machine can keep a test waiting for a while.
    private static let plenty: TimeInterval = 1_000

    private func install(mode: String) throws -> CLIInstall {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("TactFakeClaude-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let claude = folder.appendingPathComponent("claude")
        try Self.script.write(to: claude, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)
        return CLIInstall(executable: claude, version: "0.0.1", environment: ["PATH": "/usr/bin:/bin", "FAKE_MODE": mode])
    }

    /// What it was started for, in order.
    private func starts(_ install: CLIInstall) throws -> [String] {
        try String(contentsOf: URL(fileURLWithPath: install.executable.path + ".starts"), encoding: .utf8).split(separator: "\n").map(String.init)
    }

    @Test func givesTheAnswer() async throws {
        let result = await ClaudeClient.run(try install(mode: "ok"), connection: CLIConnection(), text: "회의록 글", timeout: Self.plenty)
        #expect(result == .success("요약: 회의록 글"))
    }

    private func summarize(_ install: CLIInstall, model: String? = nil, _ installs: CLIInstalls) async -> Result<String, PluginFailure> {
        await CLIClient.summarizeNow(.claude, CLIConnection(model: model, text: "글"), values: [:], timeout: Self.plenty, installs: installs)
    }

    /// Its list is asked for once; a summary after that starts Claude Code for the summary alone.
    @Test func withoutAModelItRunsTheOneTheListCallsTheDefault() async throws {
        let install = try install(mode: "model")
        let installs = CLIInstalls { _, _ in CLISearch(install: install, isCertain: true) }
        #expect(await summarize(install, model: "haiku", installs) == .success("haiku"))
        #expect(try starts(install) == ["summary"])
        #expect(await summarize(install, installs) == .success("sonnet"))
        #expect(await summarize(install, installs) == .success("sonnet"))
        #expect(try starts(install) == ["summary", "list", "summary", "summary"])
    }

    @Test func theDefaultOfAListThatWasReadIsNotAskedForAgain() async throws {
        let install = try install(mode: "model")
        let installs = CLIInstalls { _, _ in CLISearch(install: install, isCertain: true) }
        await installs.note(CLICatalog(signedIn: true, models: [CLIModel(id: "opus", name: "Opus", isDefault: true)]), of: .claude)
        #expect(await summarize(install, installs) == .success("opus"))
        #expect(try starts(install) == ["summary"])
    }

    /// It doesn't hold up the one behind it in line until Claude Code has answered.
    @Test(.timeLimit(.minutes(1))) func aSummaryCancelledWhileItsModelIsAskedForEndsAtOnce() async throws {
        let install = try install(mode: "model")
        let (asked, hasAsked) = AsyncStream<Void>.makeStream()
        let (gate, open) = AsyncStream<Void>.makeStream()
        let installs = CLIInstalls(find: { _, _ in CLISearch(install: install, isCertain: true) }, ask: { _ in
            hasAsked.yield()
            for await _ in gate {}
            return "opus"
        })
        let stopped = Task { await summarize(install, installs) }
        for await _ in asked {
            break
        }
        stopped.cancel()
        #expect(await stopped.value == .failure(.cli(.claude, .failed(""))))
        // The answer still counts for the next one.
        open.finish()
        #expect(await summarize(install, installs) == .success("opus"))
        #expect(try starts(install) == ["summary"])
    }

    /// As after a change of plan: the next summary asks which model is the default now.
    @Test func aDefaultThatIsRefusedIsForgotten() async throws {
        let install = try install(mode: "refuse")
        let installs = CLIInstalls { _, _ in CLISearch(install: install, isCertain: true) }
        await installs.note(CLICatalog(signedIn: true, models: [CLIModel(id: "opus", name: "Opus", isDefault: true)]), of: .claude)
        guard case .failure(.cli(.claude, .settings)) = await summarize(install, installs) else {
            Issue.record("The model wasn't refused")
            return
        }
        #expect(await summarize(install, installs) == .success("sonnet"))
    }

    /// Past its time, but it says something all along: for five seconds, and its time is over after three. Its first
    /// word has to come within those, which a busy machine manages.
    @Test(.timeLimit(.minutes(1))) func goesOnWhileItStillWrites() async throws {
        let result = await ClaudeClient.run(try install(mode: "writes"), connection: CLIConnection(), text: "글", timeout: 3)
        #expect(result == .success("요약: 글"))
    }

    @Test func saysWhyItFailed() async throws {
        let result = await ClaudeClient.run(try install(mode: "fail"), connection: CLIConnection(), text: "글", timeout: Self.plenty)
        #expect(result == .failure(.cli(.claude, .limit)))
    }

    /// The program never says a word, and would go on for far longer than the test may take.
    @Test(.timeLimit(.minutes(1))) func stopsWhenItTakesTooLong() async throws {
        let result = await ClaudeClient.run(try install(mode: "slow"), connection: CLIConnection(), text: "글", timeout: 1)
        #expect(result == .failure(.cli(.claude, .timedOut(1))))
    }

    @Test func readsTheCatalog() async throws {
        let catalog = try await ClaudeCatalogReader.read(try install(mode: "ok"), timeout: Self.plenty).get()
        #expect(catalog.signedIn)
        #expect(catalog.plan == "pro")
        #expect(catalog.models.map(\.id) == ["sonnet"])
    }

    @Test func aClaudeCodeThatIsNotThereIsMissing() async {
        let install = CLIInstall(executable: URL(fileURLWithPath: "/nonexistent/claude"), version: nil, environment: [:])
        let result = await ClaudeClient.run(install, connection: CLIConnection(), text: "글", timeout: Self.plenty)
        #expect(result == .failure(.cli(.claude, .missing)))
    }
}
