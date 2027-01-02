import Foundation
import GRDB
import Testing
@testable import TactCore

@Suite struct PluginTemplateTests {
    @Test func showsValuesByNameAndReadsEitherLanguage() {
        let stored = "제목: {{title}}\n{{transcript}}"
        #expect(PluginTemplate.shown(stored, in: .korean) == "제목: [제목]\n[대화 내용]")
        #expect(PluginTemplate.shown(stored, in: .english) == "제목: [Title]\n[Transcript]")
        #expect(PluginTemplate.stored("제목: [제목]\n[Transcript] [메모]") == "제목: {{title}}\n{{transcript}} [메모]")
        // The text to send is a value only in a body.
        #expect(PluginTemplate.stored("[전송 내용]") == "[전송 내용]")
        #expect(PluginTemplate.stored("{ \"text\": [전송 내용] }", body: true) == "{ \"text\": {{text}} }")
        #expect(PluginTemplate.shown(PluginTemplate.standardBody, in: .english, body: true) == "{ \"text\": [Content to send] }")
    }

    @Test func findsTheValuesToDraw() {
        let shown = "[제목] 그리고 [참여자], [없는 값]"
        let found = PluginTemplate.valueRanges(in: shown, language: .korean).map { String(shown[$0]) }
        #expect(found == ["[제목]", "[참여자]"])
    }

    @Test func fillsOnceSoATranscriptIsNotFilledAgain() {
        let text = PluginTemplate.fill("{{title}}: {{transcript}} {{nothing}} {{date}}",
                                       with: [.title: "주간 회의", .transcript: "{{title}}이라고 말했다"])
        #expect(text == "주간 회의: {{title}}이라고 말했다 {{nothing}} ")
    }

    @Test func standardTextNamesItsLinesInTheLanguage() {
        #expect(PluginTemplate.standardText(.korean) == "제목: {{title}}\n참여자: {{attendees}}\n날짜: {{date}}\n대화:\n{{transcript}}")
        #expect(PluginTemplate.standardText(.english).hasPrefix("Title: {{title}}\nAttendees: {{attendees}}"))
    }

    @Test func bodyTakesTokensWithOrWithoutQuotes() throws {
        let text = "첫 줄\n\"둘째\" 줄"
        for body in ["{ \"inputs\": { \"input\": {{text}} }, \"mode\": \"sync\" }",
                     "{ \"inputs\": { \"input\": \"{{text}}\" }, \"mode\": \"sync\" }"] {
            let data = try #require(PluginTemplate.body(body, text: text, values: [:]))
            let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect((json["inputs"] as? [String: String])?["input"] == text)
            #expect(json["mode"] as? String == "sync")
        }
    }

    @Test func bodyCanSendValuesOnTheirOwn() throws {
        let data = try #require(PluginTemplate.body("{ \"title\": {{title}}, \"who\": {{attendees}}, \"text\": {{text}} }",
                                                    text: "글", values: [.title: "주간 회의"]))
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: String])
        #expect(json == ["title": "주간 회의", "who": "", "text": "글"])
    }

    @Test func bodyThatIsNotJSONIsRefused() {
        #expect(PluginTemplate.body("{ \"text\": {{text}}", text: "글", values: [:]) == nil)
        #expect(PluginTemplate.body("text={{text}}", text: "글", values: [:]) == nil)
    }
}

@Suite struct ResultPathTests {
    private let answer = Data("""
    { "result": { "choices": [ { "message": "  요약이에요.  " }, { "message": "" } ], "lines": ["하나", "둘"], "count": 3 } }
    """.utf8)

    @Test func readsKeysAndIndexes() throws {
        #expect(try #require(ResultPath("result.choices[0].message")).summary(in: answer) == "요약이에요.")
        #expect(try #require(ResultPath("$.result.choices[0].message")).summary(in: answer) == "요약이에요.")
        #expect(try #require(ResultPath("result.lines")).summary(in: answer) == "하나\n둘")
    }

    @Test func nothingThereIsNoSummary() throws {
        for path in ["result.choices[1].message", "result.choices[2].message", "result.count", "result", "summary", ""] {
            #expect(try #require(ResultPath(path)).summary(in: answer) == nil)
        }
    }

    @Test func anAnswerThatIsTextIsTheSummary() throws {
        let path = try #require(ResultPath(""))
        #expect(path.summary(in: Data("그냥 글".utf8)) == "그냥 글")
        #expect(path.summary(in: Data("\"따옴표 안의 글\"".utf8)) == "따옴표 안의 글")
        #expect(try #require(ResultPath("a")).summary(in: Data("그냥 글".utf8)) == nil)
    }

    @Test func pathsThatCannotBeReadAreRefused() {
        for path in ["a..b", "a[b]", "a[", "a]", "a[-1]", "a[0]b", ".", "a."] {
            #expect(ResultPath(path) == nil, "\(path)")
        }
    }
}

@Suite struct PluginClientTests {
    private func connection(_ url: String) -> APIConnection {
        APIConnection(url: url, headers: ["API-KEY", "X-Empty", " "], text: PluginTemplate.standardText(.korean),
                      body: "{ \"inputs\": { \"input\": {{text}} }, \"mode\": \"sync\" }", resultPath: "result.choices[0].message")
    }

    @Test func makesTheRequestTheUserDescribed() throws {
        let made = PluginClient.request(connection(" https://backend.example.com/webapi/apps/abc/run "),
                                        secrets: ["API-KEY": "secret", "X-Empty": "", "Other": "not sent"],
                                        values: PluginSample.values(.korean), timeout: 30)
        let request = try made.get()
        #expect(request.url?.absoluteString == "https://backend.example.com/webapi/apps/abc/run")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "API-KEY") == "secret")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.value(forHTTPHeaderField: "X-Empty") == nil)
        #expect(request.value(forHTTPHeaderField: "Other") == nil)
        let sent = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: sent) as? [String: Any])
        let input = try #require((json["inputs"] as? [String: String])?["input"])
        #expect(input.hasPrefix("제목: 주간 회의 (샘플)\n참여자: 민지, 준호\n날짜: 2026-01-05\n대화:\n민지: "))
    }

    @Test func plainHTTPIsOnlyForThisMac() {
        func failure(_ url: String) -> PluginFailure? {
            if case .failure(let failure) = PluginClient.request(connection(url), secrets: [:], values: [:], timeout: 30) {
                return failure
            }
            return nil
        }
        #expect(failure("http://backend.example.com/run") == .insecureAddress)
        #expect(failure("http://localhost:11434/api") == nil)
        #expect(failure("http://127.0.0.1:8080/run") == nil)
        #expect(failure("") == .invalidAddress)
        #expect(failure("backend.example.com/run") == .invalidAddress)
        #expect(failure("ftp://backend.example.com/run") == .invalidAddress)
        #expect(failure("file:///etc/passwd") == .invalidAddress)
    }

    @Test func refusesWhatItCannotSend() {
        var bad = connection("https://backend.example.com/run")
        bad.body = "{ \"text\": "
        #expect(PluginClient.request(bad, secrets: [:], values: [:], timeout: 30) == .failure(.invalidBody))
        bad = connection("https://backend.example.com/run")
        bad.resultPath = "a..b"
        #expect(PluginClient.request(bad, secrets: [:], values: [:], timeout: 30) == .failure(.invalidResultPath))
    }

    @Test func readsWhatAnAnswerMeans() {
        let good = Data("{ \"result\": { \"choices\": [ { \"message\": \"요약\" } ] } }".utf8)
        let path = "result.choices[0].message"
        #expect(PluginClient.summary(status: 200, answer: good, resultPath: path) == .success("요약"))
        #expect(PluginClient.summary(status: 200, answer: Data("{\"ok\":true}".utf8), resultPath: path) == .failure(.noSummary("{\"ok\":true}")))
        #expect(PluginClient.summary(status: 401, answer: good, resultPath: path) == .failure(.refused))
        #expect(PluginClient.summary(status: 403, answer: Data(), resultPath: path) == .failure(.forbidden))
        #expect(PluginClient.summary(status: 403, answer: Data("Blocked".utf8), resultPath: path) == .failure(.said(.forbidden, "Blocked")))
        #expect(PluginClient.summary(status: 404, answer: good, resultPath: path) == .failure(.notFound))
        #expect(PluginClient.summary(status: 302, answer: good, resultPath: path) == .failure(.redirected))
        let error = Data("{\"error\":\"busy\"}".utf8)
        #expect(PluginClient.summary(status: 500, answer: error, resultPath: path) == .failure(.status(500, "{\"error\":\"busy\"}")))
    }

    @Test func onlyAChangeToWhereOrHowItSendsNeedsANewTest() {
        let old = connection("https://backend.example.com/run")
        var new = old
        new.text = "다른 글 {{transcript}}"
        #expect(!new.needsTest(after: old))
        new.url = "https://other.example.com/run"
        #expect(new.needsTest(after: old))
        new = old
        new.headers.append("Authorization")
        #expect(new.needsTest(after: old))
        new = old
        new.resultPath = "summary"
        #expect(new.needsTest(after: old))
    }

    @Test func aFileWithPartsMissingGetsTheStandardOnes() throws {
        let connection = try JSONDecoder().decode(APIConnection.self, from: Data("{ \"url\": \"https://a.example.com\" }".utf8))
        #expect(connection == APIConnection(url: "https://a.example.com"))
        #expect(connection.body == PluginTemplate.standardBody)
    }
}

@MainActor
@Suite struct PluginLibraryTests {
    @Test func keepsItsConnectionSwitchAndTest() throws {
        let db = try AppDatabase.inMemory()
        let library = Library(db: db)
        var plugin = Plugin(name: "Alli", kind: .api, position: 0,
                            connection: APIConnection(url: "https://backend.example.com/run", headers: ["API-KEY"], text: "{{transcript}}"))
        try library.save(plugin)
        #expect(!library.plugins[0].isReady)
        plugin.isOn = true
        try library.update(plugin)
        #expect(!library.plugins[0].isReady)
        plugin.testedAt = Date(timeIntervalSince1970: 1_000)
        try library.update(plugin)
        #expect(Library(db: db).plugins == [plugin])
        #expect(library.plugins[0].isReady)
    }

    @Test func keepsACodexPluginsModelEffortAndText() throws {
        let db = try AppDatabase.inMemory()
        let library = Library(db: db)
        var plugin = Plugin(name: "Codex", kind: .codex, position: 0, codex: CLIConnection(model: "gpt-6.2-sol", effort: "low"))
        plugin.text = "요약해 주세요 {{transcript}}"
        try library.save(plugin)
        #expect(Library(db: db).plugins == [plugin])
        #expect(Library(db: db).plugins[0].codex.text == "요약해 주세요 {{transcript}}")
        #expect(Library(db: db).plugins[0].connection.text.isEmpty)
    }

    @Test func aCodexChangeNeedsATestButItsTextDoesNot() {
        let old = Plugin(name: "Codex", kind: .codex, position: 0, codex: CLIConnection(model: "gpt-6.2-sol", text: "a"))
        var new = old
        new.text = "b"
        #expect(!new.needsTest(after: old))
        new.codex.model = "gpt-6-luna"
        #expect(new.needsTest(after: old))
    }

    @Test func aCodexPluginSendsToOpenAIWhatItsTextNames() {
        var plugin = Plugin(name: "Codex", kind: .codex, position: 0)
        plugin.text = "{{title}} {{transcript}} {{title}}"
        #expect(plugin.destination == "OpenAI")
        #expect(plugin.sentValues == [.title, .transcript])
    }

    @Test func keepsAClaudeCodePluginApartFromCodex() throws {
        let db = try AppDatabase.inMemory()
        let library = Library(db: db)
        var plugin = Plugin(name: "Claude Code", kind: .claude, position: 0, claude: CLIConnection(model: "sonnet", effort: "high"))
        plugin.text = "{{transcript}}"
        try library.save(plugin)
        let read = Library(db: db).plugins[0]
        #expect(read == plugin)
        #expect(read[.claude] == CLIConnection(model: "sonnet", effort: "high", text: "{{transcript}}"))
        #expect(read[.codex] == CLIConnection())
        #expect(read.destination == "Anthropic")
        #expect(read.sentValues == [.transcript])
        plugin[.claude].model = "opus"
        #expect(plugin.needsTest(after: read))
    }

    @Test func keepsAModelPlugin() throws {
        let db = try AppDatabase.inMemory()
        let library = Library(db: db)
        var plugin = Plugin(name: "Claude", kind: .model, position: 0,
                            model: ModelConnection(service: .claude, model: "claude-opus-5-6", modelName: "Opus"))
        #expect(plugin.sentValues.isEmpty)
        plugin.text = "{{title}} {{transcript}} {{title}}"
        try library.save(plugin)
        let read = try #require(Library(db: db).plugins.first)
        #expect(read == plugin)
        #expect(read.model.text == plugin.text)
        #expect(read.ollama == OllamaConnection())
        #expect(read.destination == "api.anthropic.com")
        #expect(read.sentValues == [.title, .transcript])
        #expect(read.chosenModel == "claude-opus-5-6")
        #expect(!read.staysOnMac)
        #expect(read.tool == nil)
        plugin.text = "{{transcript}}"
        #expect(!plugin.needsTest(after: read))
        plugin.model.service = .openai
        #expect(plugin.needsTest(after: read))
    }

    @Test func keepsAnOllamaPlugin() throws {
        let db = try AppDatabase.inMemory()
        let library = Library(db: db)
        var plugin = Plugin(name: "Ollama", kind: .ollama, position: 0, ollama: OllamaConnection(model: "gemma4:12b", splits: false))
        plugin.text = "할 일을 표로 정리해 주세요"
        try library.save(plugin)
        let read = try #require(Library(db: db).plugins.first)
        #expect(read == plugin)
        #expect(read.ollama.text == plugin.text)
        #expect(read.model == ModelConnection())
        #expect(read.staysOnMac)
        #expect(read.destination == nil)
        #expect(read.sentValues == [.transcript, .title, .date, .attendees, .meeting, .terms])
        #expect(read.chosenModel == "gemma4:12b")
        plugin.ollama.splits = true
        plugin.text = ""
        #expect(!plugin.needsTest(after: read))
        plugin.ollama.model = "gemma4:27b"
        #expect(plugin.needsTest(after: read))
    }

    @Test func aPluginFromBeforeModelsGetsNewSettings() throws {
        let db = try DatabaseQueue()
        try AppDatabase.migrator.migrate(db, upTo: "v22-others")
        try db.write { db in
            try db.execute(sql: "INSERT INTO plugin (id, name, kind, position) VALUES (?, 'Codex', 'codex', 0)", arguments: [UUID()])
        }
        try AppDatabase.migrator.migrate(db)
        let read = try #require(Library(db: db).plugins.first)
        #expect(read.model == ModelConnection())
        #expect(read.ollama == OllamaConnection())
        #expect(read.chosenModel == nil)
    }

    @Test func theKindsAreOfferedInThisOrder() {
        #expect(Plugin.Kind.allCases == [.model, .ollama, .codex, .claude, .alli, .api])
    }

    @Test func secretsAreKeptApartFromThePlugin() {
        let secrets = MemoryPluginSecrets()
        let (first, second) = (UUID(), UUID())
        secrets.set(["API-KEY": "one", "Empty": ""], of: first)
        #expect(secrets.values(of: first) == ["API-KEY": "one"])
        #expect(secrets.values(of: second).isEmpty)
        secrets.set([:], of: first)
        #expect(secrets.values(of: first).isEmpty)
    }
}

/// The real Keychain, so only where it is asked for: `TACT_KEYCHAIN_TESTS=1 swift test`.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["TACT_KEYCHAIN_TESTS"] != nil))
struct KeychainPluginSecretsTests {
    @Test func keepsReplacesAndForgetsAPluginsKeys() throws {
        let secrets = KeychainPluginSecrets(service: "Kryptic.Tact.tests.plugins")
        let (first, second) = (UUID(), UUID())
        defer {
            secrets.set([:], of: first)
            secrets.set([:], of: second)
        }
        #expect(try secrets.values(of: first).isEmpty)
        #expect(secrets.set(["API-KEY": "one", "Empty": ""], of: first))
        #expect(try secrets.values(of: first) == ["API-KEY": "one"])
        #expect(secrets.set(["API-KEY": "two", "Authorization": "Bearer three"], of: first))
        #expect(try secrets.values(of: first) == ["API-KEY": "two", "Authorization": "Bearer three"])
        #expect(try secrets.values(of: second).isEmpty)
        #expect(secrets.set([:], of: first))
        #expect(try secrets.values(of: first).isEmpty)
        // Forgetting what was never kept is fine.
        #expect(secrets.set([:], of: second))
    }
}
