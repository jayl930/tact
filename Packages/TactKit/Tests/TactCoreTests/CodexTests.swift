import Foundation
import Testing
@testable import TactCore

/// Lines and answers as Codex 0.177 gave them on a real Mac, with a made-up meeting.
@Suite struct CodexEventTests {
    @Test func readsTheAnswerAndTheEnd() {
        #expect(CodexEvent(line: #"{"type":"thread.started","thread_id":"01a27e28"}"#) == .other)
        #expect(CodexEvent(line: #"{"type":"turn.started"}"#) == .other)
        let answer = #"{"type":"item.completed","item":{"id":"item_0","type":"agent_message","text":"- 시안 두 개","phase":"final_answer"}}"#
        #expect(CodexEvent(line: answer) == .message("- 시안 두 개"))
        #expect(CodexEvent(line: #"{"type":"turn.completed","usage":{"input_tokens":16899,"output_tokens":74}}"#) == .finished)
        #expect(CodexEvent(line: "not json") == .other)
    }

    @Test func warningsAreNotFailures() {
        let warning = #"{"type":"item.completed","item":{"id":"item_1","type":"error","message":"Model metadata for `x` not found."}}"#
        #expect(CodexEvent(line: warning) == .other)
        #expect(CodexEvent(line: #"{"type":"error","message":"Reconnecting"}"#) == .error("Reconnecting"))
        #expect(CodexEvent(line: #"{"type":"turn.failed","error":{"message":"The 'x' model is not supported"}}"#)
            == .failed("The 'x' model is not supported"))
    }
}

@Suite struct CodexClientTests {
    private let succeeded = ChildProcess.Exit.status(0)
    private let failed = ChildProcess.Exit.status(1)

    @Test func theWrittenAnswerWins() {
        let events: [CodexEvent] = [.message("from the stream"), .finished]
        #expect(CodexClient.outcome(events: events, written: "- from the file", exit: succeeded, errorText: "") == .success("- from the file"))
        #expect(CodexClient.outcome(events: events, written: "", exit: succeeded, errorText: "") == .success("from the stream"))
        #expect(CodexClient.outcome(events: [.finished], written: nil, exit: succeeded, errorText: "") == .failure(.noSummary("")))
    }

    @Test func aModelCodexDoesNotOfferIsASetting() {
        let said = "The 'does-not-exist-model' model is not supported when using Codex with a ChatGPT account."
        let events: [CodexEvent] = [.error(said), .failed(said)]
        #expect(CodexClient.outcome(events: events, written: "", exit: failed, errorText: "") == .failure(.cli(.codex, .settings(said))))
    }

    @Test func anEffortTheModelRefusesIsASettingWithTheServersOwnWords() {
        let said = """
            {
              "type": "error",
              "error": {
                "type": "invalid_request_error",
                "message": "[ReasoningEffortParam] [reasoning.effort] [invalid_enum_value] Invalid value: 'bogus'.",
                "param": null
              },
              "status": 400
            }
            """
        let result = CodexClient.outcome(events: [.failed(said)], written: "", exit: failed, errorText: "")
        #expect(result == .failure(.cli(.codex, .settings("[ReasoningEffortParam] [reasoning.effort] [invalid_enum_value] Invalid value: 'bogus'."))))
    }

    @Test func aSettingThisCodexDoesNotKnowStopsItBeforeAnyJSON() {
        let said = "Error: unknown configuration field `not_a_real_key` for -c/--config."
        #expect(CodexClient.outcome(events: [], written: nil, exit: failed, errorText: said + "\n") == .failure(.cli(.codex, .outdated(said))))
    }

    @Test func otherReasons() {
        #expect(CodexClient.failure(.message("You've hit your usage limit. Try again later.")) == .cli(.codex, .limit))
        #expect(CodexClient.failure(.message("Your input exceeds the context window of this model.")) == .cli(.codex, .tooLong))
        #expect(CodexClient.failure(.message("401 Unauthorized: please run codex login")) == .cli(.codex, .signedOut))
        #expect(CodexClient.failure(.message("env: node: No such file or directory")) == .cli(.codex, .missing))
        #expect(CodexClient.failure(.message("stream disconnected")) == .cli(.codex, .failed("stream disconnected")))
    }

    /// Warnings come first on standard error, and more of them than is shown. One of them has the words of another reason.
    @Test func theReasonIsAtTheEndOfStandardError() {
        let warnings = String(repeating: "warning: model metadata not found\n", count: 100)
        func outcome(_ last: String) -> Result<String, PluginFailure> {
            CodexClient.outcome(events: [], written: nil, exit: failed, errorText: warnings + last + "\n")
        }
        #expect(outcome("Error: not logged in") == .failure(.cli(.codex, .signedOut)))
        let unknown = String(repeating: "warning: slow\n", count: 300) + "Error: no space left"
        #expect(CodexClient.failure(.errorText(unknown)) == .cli(.codex, .failed(String(unknown.suffix(2000)))))
        #expect(unknown.suffix(2000).hasSuffix("no space left"))
    }

    /// A server's message is judged whole too, and shown from its start.
    @Test func aLongMessageIsJudgedWhole() {
        let long = "Request failed. " + String(repeating: "a ", count: 1500)
        #expect(CodexClient.failure(.message(long + "usage limit")) == .cli(.codex, .limit))
        #expect(CodexClient.failure(.message(long)) == .cli(.codex, .failed(String(long.prefix(2000)))))
    }

    @Test func startsWithNothingOfTheUsersSettingsAndTheTextOnStandardInput() {
        let folder = URL(fileURLWithPath: "/tmp/Tact-Codex-1/work")
        let answer = URL(fileURLWithPath: "/tmp/Tact-Codex-1/answer.md")
        let plain = CodexClient.arguments(CLIConnection(), folder: folder, answer: answer)
        #expect(Array(plain.prefix(5)) == ["exec", "--json", "--ephemeral", "--skip-git-repo-check", "--ignore-user-config"])
        #expect(plain.contains("read-only"))
        #expect(plain.contains("approval_policy=\"never\""))
        #expect(plain.contains("web_search=\"disabled\""))
        #expect(!plain.contains("-m"))
        #expect(!plain.contains { $0.hasPrefix("model_reasoning_effort") })
        #expect(plain.last == "-")
        let chosen = CodexClient.arguments(CLIConnection(model: "gpt-6.2-sol", effort: "low"), folder: folder, answer: answer)
        #expect(chosen.contains("gpt-6.2-sol"))
        #expect(chosen.contains("model_reasoning_effort=\"low\""))
        #expect(chosen.last == "-")
    }

    @Test func tomlStringsAreEscaped() {
        #expect(CodexClient.toml("say \"hi\"\n\\") == #""say \"hi\"\n\\""#)
    }
}

@Suite struct CodexCatalogTests {
    private func json(_ text: String) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    @Test func readsModelsAndTheirEfforts() throws {
        let result = try json("""
            {"data": [
              {"id": "gpt-6.3-astra", "model": "gpt-6.3-astra", "displayName": "GPT-6.3-Astra", "description": "Most capable",
               "hidden": false, "isDefault": true, "defaultReasoningEffort": "medium",
               "supportedReasoningEfforts": [{"reasoningEffort": "low", "description": "Fast responses with lighter reasoning"},
                                             {"reasoningEffort": "medium", "description": "Balances speed and reasoning depth"}],
               "upgrade": null},
              {"id": "gpt-5.6-sol", "displayName": "GPT-5.6-Sol", "hidden": false, "isDefault": false,
               "defaultReasoningEffort": "low", "supportedReasoningEfforts": [],
               "upgradeInfo": {"model": "gpt-6.2-sol", "migrationMarkdown": "GPT-5.6 Sol retires."}},
              {"id": "codex-auto-review", "displayName": "Codex Auto Review", "hidden": true, "isDefault": false}
            ], "nextCursor": null}
            """)
        let (models, next) = CodexCatalogReader.models(in: result)
        #expect(next == nil)
        #expect(models.map(\.id) == ["gpt-6.3-astra", "gpt-5.6-sol"])
        #expect(models[0].efforts == [CLIEffort(value: "low", about: "Fast responses with lighter reasoning"),
                                      CLIEffort(value: "medium", about: "Balances speed and reasoning depth")])
        #expect(models[0].isDefault)
        #expect(models[1].upgrade == "gpt-6.2-sol")
        let catalog = CLICatalog(signedIn: true, models: models)
        #expect(catalog.defaultModel?.id == "gpt-6.3-astra")
        #expect(catalog.defaultEffort(of: nil) == "medium")
        #expect(catalog.defaultEffort(of: "gpt-5.6-sol") == "low")
    }

    @Test func readsTheAccount() throws {
        let signedIn = try json(#"{"account": {"type": "chatgpt", "email": "a@b.c", "planType": "pro"}, "requiresOpenaiAuth": true}"#)
        let account = CodexCatalogReader.account(in: signedIn)
        #expect(account.signedIn)
        #expect(account.plan == "pro")
        let signedOut = try json(#"{"account": null, "requiresOpenaiAuth": true}"#)
        #expect(!CodexCatalogReader.account(in: signedOut).signedIn)
    }

    @Test func answersAreTheRepliesToTactsRequests() {
        #expect(CodexCatalogReader.Answer(line: #"{"id":3,"result":{"data":[]}}"#)?.id == 3)
        #expect(CodexCatalogReader.Answer(line: #"{"id":3,"error":{"code":-32601,"message":"unknown method"}}"#)?.error == "unknown method")
        // A notification from the server, not an answer.
        #expect(CodexCatalogReader.Answer(line: #"{"method":"account/updated","params":{}}"#) == nil)
    }

    @Test func effortsHaveTheirKoreanNamesAndUnknownOnesStay() {
        #expect(CLIEffort.name("low", .korean) == "낮음")
        #expect(CLIEffort.name("xhigh", .korean) == "매우 높음")
        #expect(CLIEffort.name("max", .english) == "Max")
        #expect(CLIEffort.name("ultra", .korean) == "ultra")
    }
}

@Suite struct CodexConnectionTests {
    @Test func aChangeOfCodexModelOrEffortNeedsATestButTextDoesNot() {
        let old = CLIConnection(model: "gpt-6.2-sol", effort: "low", text: "a")
        var new = old
        new.text = "b"
        #expect(!new.needsTest(after: old))
        new.effort = "high"
        #expect(new.needsTest(after: old))
        new = old
        new.executable = "/opt/homebrew/bin/codex"
        #expect(new.needsTest(after: old))
    }

    @Test func missingPartsAreTheDefaults() throws {
        let connection = try JSONDecoder().decode(CLIConnection.self, from: Data(#"{"model": "gpt-6-luna"}"#.utf8))
        #expect(connection == CLIConnection(model: "gpt-6-luna"))
    }

    @Test func standardTextAsksForTheSummaryInTheMeetingsLanguage() {
        let text = CLIConnection.standardText(.korean)
        #expect(text.contains("{{language}}"))
        #expect(text.hasPrefix(SummaryPrompt.instructions))
        #expect(text.hasSuffix("<transcript>\n{{transcript}}\n</transcript>"))
    }
}

@Suite struct CodexLocatorTests {
    @Test func readsBetweenTheMarks() {
        #expect(CLILocator.parseMarked("Last login: today\n__M__/opt/homebrew/bin:/usr/bin__M__", mark: "__M__") == "/opt/homebrew/bin:/usr/bin")
        #expect(CLILocator.parseMarked("nothing", mark: "__M__") == nil)
        #expect(CLILocator.parseVersion("codex-cli 0.177.4\n") == "0.177.4")
        #expect(CLILocator.parseVersion("2.1.357 (Claude Code)\n") == "2.1.357")
    }

    @Test func searchesTheShellFirstAndEachFolderOnce() {
        let path = CLILocator.searchPath(shell: ["/Users/me/.nvm/versions/node/v24.11.1/bin", "/opt/homebrew/bin"],
                                           inherited: "/usr/bin:/bin:/opt/homebrew/bin", home: "/nonexistent-home")
        #expect(path.first == "/Users/me/.nvm/versions/node/v24.11.1/bin")
        #expect(path.filter { $0 == "/opt/homebrew/bin" }.count == 1)
        #expect(path.contains("/nonexistent-home/.local/bin"))
    }
}
