import Foundation
import Testing
@testable import TactCore

@Suite struct AlliConnectionTests {
    private func connection(server: String = "https://backend.alli.ai", appID: String = "6720b1c4e9a31f") -> AlliConnection {
        AlliConnection(server: server, agentEmail: "jay@example.com", appID: appID, appName: "회의록 요약",
                       variables: [.init(name: "input", value: "{{text}}"), .init(name: "lang", value: "언어: {{language}}")],
                       text: "제목: {{title}}\n{{transcript}}")
    }

    @Test func standardTextAsksForMinutesThenGivesTheMeeting() {
        for language in AppLanguage.allCases {
            let text = AlliConnection.standardText(language)
            #expect(text.hasPrefix(SummaryPrompt.instructions))
            #expect(text.contains("{{language}}"))
            #expect(text.hasSuffix("<transcript>\n{{transcript}}\n</transcript>"))
        }
        #expect(SummaryPrompt.instructions.contains("## 이 회의는"))
        #expect(SummaryPrompt.instructions.contains("{{language}}"))
    }

    @Test func runsTheAppOnTheServerItNames() throws {
        let request = try AlliClient.request(connection(), key: "secret", values: [.title: "주간 회의", .transcript: "민지: 안녕하세요", .language: "한국어"],
                                             timeout: 30).get()
        #expect(request.url?.absoluteString == "https://backend.alli.ai/webapi/apps/6720b1c4e9a31f/run")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "API-KEY") == "secret")
        #expect(request.value(forHTTPHeaderField: "AGENT-EMAIL") == "jay@example.com")
        let sent = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: sent) as? [String: Any])
        #expect(json["mode"] as? String == "sync")
        let inputs = try #require(json["inputs"] as? [String: String])
        #expect(inputs == ["input": "제목: 주간 회의\n민지: 안녕하세요", "lang": "언어: 한국어"])
        #expect(json["chat"] == nil)
        #expect(json["isStateful"] as? Bool == false)
    }

    @Test func keepsAHistoryInAlliOnlyWhenAsked() throws {
        var alli = connection()
        #expect(!alli.keepsHistory)
        alli.keepsHistory = true
        let request = try AlliClient.request(alli, key: "k", values: [:], timeout: 30).get()
        let sent = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: sent) as? [String: Any])
        #expect(json["isStateful"] as? Bool == true)
        var changed = alli
        changed.keepsHistory = false
        #expect(!changed.needsTest(after: alli))
    }

    @Test func sendsTheChatMessageNextToTheVariables() throws {
        var alli = connection()
        alli.message = "{{title}} · {{date}}"
        alli.variables = [.init(name: "meeting", value: "{{text}}")]
        let request = try AlliClient.request(alli, key: "k", values: [.title: "주간 회의", .date: "12월 16일", .transcript: "민지: 안녕하세요"],
                                             timeout: 30).get()
        let sent = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: sent) as? [String: Any])
        #expect(json["chat"] as? [String: String] == ["message": "주간 회의 · 12월 16일"])
        #expect(json["inputs"] as? [String: String] == ["meeting": "제목: 주간 회의\n민지: 안녕하세요"])
        #expect(json["mode"] as? String == "sync")
    }

    @Test func aChatAloneIsEnough() throws {
        var alli = connection()
        alli.variables = []
        alli.message = "{{text}}"
        let request = try AlliClient.request(alli, key: "k", values: [.title: "주간 회의"], timeout: 30).get()
        let sent = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: sent) as? [String: Any])
        #expect(json["inputs"] as? [String: String] == [:])
        #expect((json["chat"] as? [String: String])?["message"]?.hasPrefix("제목: 주간 회의") == true)
    }

    @Test func keepsAServersOwnPathAndDropsTheLastSlash() throws {
        let request = try AlliClient.request(connection(server: " https://alli.example.com/api/ "), key: "", values: [:], timeout: 30).get()
        #expect(request.url?.absoluteString == "https://alli.example.com/api/webapi/apps/6720b1c4e9a31f/run")
        #expect(request.value(forHTTPHeaderField: "API-KEY") == nil)
    }

    @Test func refusesAddressesThatCouldGoElsewhere() {
        func failure(_ server: String, _ appID: String = "app_1") -> PluginFailure? {
            if case .failure(let failure) = AlliClient.request(connection(server: server, appID: appID), key: "k", values: [:], timeout: 30) {
                return failure
            }
            return nil
        }
        #expect(failure("http://backend.alli.ai") == .insecureAddress)
        #expect(failure("http://localhost:8765") == nil)
        #expect(failure("backend.alli.ai") == .invalidAddress)
        #expect(failure("ftp://backend.alli.ai") == .invalidAddress)
        #expect(failure("https://user:pw@backend.alli.ai") == .invalidAddress)
        #expect(failure("https://backend.alli.ai/?next=evil.com") == .invalidAddress)
        #expect(failure("https://backend.alli.ai/#x") == .invalidAddress)
        for id in ["", "../../other", "a?b", "a#b", "a%2Fb", "앱", "a b", "a.b"] {
            #expect(failure("https://backend.alli.ai", id) == .invalidAppID)
        }
    }

    @Test func sendsNoRunWithoutTheAccountsEmail() throws {
        var alli = connection()
        for email in ["", " ", "jay", "jay@", "@example.com", "jay@example", "jay@@example.com", "jay @example.com",
                      "jay@example.com\r\nX-Other: 1", "제이@example.com", "jay@.com", "jay@example."] {
            alli.agentEmail = email
            #expect(alli.email == nil)
            #expect(throws: PluginFailure.invalidAgentEmail) { try AlliClient.request(alli, key: "k", values: [:], timeout: 30).get() }
        }
        alli.agentEmail = " jay.lee+tact@sub.example.co.kr "
        let request = try AlliClient.request(alli, key: "k", values: [:], timeout: 30).get()
        #expect(request.value(forHTTPHeaderField: "AGENT-EMAIL") == "jay.lee+tact@sub.example.co.kr")
        // Another account may not run the app: the test runs again.
        var other = alli
        other.agentEmail = "minji@example.com"
        #expect(other.needsTest(after: alli))
        other.agentEmail = "jay.lee+tact@sub.example.co.kr"
        #expect(!other.needsTest(after: alli))
    }

    @Test func takesAllisBase64AppIDsAndKeepsThemOnePart() throws {
        let id = "TExNQXBwOjY3MjBiMWM0ZTlhMzFm+/=="
        let request = try AlliClient.request(connection(appID: id), key: "k", values: [:], timeout: 30).get()
        #expect(request.url?.absoluteString == "https://backend.alli.ai/webapi/apps/TExNQXBwOjY3MjBiMWM0ZTlhMzFm+%2F==/run")
    }

    @Test func variablesNeedNamesThatDiffer() {
        var alli = connection()
        alli.variables = [.init(name: "input", value: "{{text}}"), .init(name: " input", value: "x")]
        #expect(throws: PluginFailure.self) { try AlliClient.request(alli, key: "k", values: [:], timeout: 30).get() }
        alli.variables = []
        #expect(throws: PluginFailure.self) { try AlliClient.request(alli, key: "k", values: [:], timeout: 30).get() }
    }

    @Test func testAgainOnlyWhenWhereOrWhatItTakesChanges() {
        let old = connection()
        var new = old
        new.text = "다른 글"
        new.appName = "다른 이름"
        new.variables[1].value = "{{title}}"
        #expect(!new.needsTest(after: old))
        new.message = "{{title}}"
        #expect(new.needsTest(after: old))
        var chatting = old
        chatting.message = "{{title}}"
        new = chatting
        new.message = "{{date}}"
        #expect(!new.needsTest(after: chatting))
        new = old
        new.variables[1].name = "language"
        #expect(new.needsTest(after: old))
        new = old
        new.appID = "other"
        #expect(new.needsTest(after: old))
        new = old
        new.server = "https://alli.example.com"
        #expect(new.needsTest(after: old))
    }

    @Test func saysWhichValuesLeaveTheMac() {
        #expect(connection().sentValues == [.title, .transcript, .language])
        var alli = connection()
        alli.message = "{{date}} {{title}}"
        #expect(alli.sentValues == [.date, .title, .transcript, .language])
        #expect(connection().host == "backend.alli.ai")
    }

    @Test func aFileWrittenByHandGetsWhatIsMissing() throws {
        let alli = try JSONDecoder().decode(AlliConnection.self, from: Data(#"{ "appID": "abc" }"#.utf8))
        #expect(alli.server.isEmpty)
        #expect(alli.agentEmail.isEmpty)
        #expect(alli.message.isEmpty)
        #expect(!alli.keepsHistory)
        #expect(alli.variables == [.init(name: "input", value: "{{text}}")])
        let saved = try JSONEncoder().encode(alli)
        #expect(String(bytes: saved, encoding: .utf8)?.contains("API-KEY") == false)
    }
}

@Suite struct AlliAnswerTests {
    @Test func readsTheMessageOfARun() {
        let answer = Data(#"{"result":{"id":"1","type":"single_action","choices":[{"id":"c","type":"llm","message":"  ## 요약\n- 결제 오류 수정  "}]}}"#.utf8)
        #expect(AlliClient.summary(status: 200, answer: answer) == .success("## 요약\n- 결제 오류 수정"))
    }

    @Test func readsTheResponsesOfANewerServerButNotWhatWasSent() {
        let answer = Data(#"{"result":{"type":"agent","responses":[{"sender":"USER","message":"주간 회의"},"#.utf8)
            + Data(###"{"sender":"BOT","message":"## 요약","completed":true},{"message":"- 다음 회의 금요일"}]}}"###.utf8)
        #expect(AlliClient.summary(status: 200, answer: answer) == .success("## 요약\n\n- 다음 회의 금요일"))
    }

    @Test func readsASkillsBlocksAsMarkdown() throws {
        let blocks = #"{"blocks":[{"type":"header","data":{"text":"회의 요약","level":2}},"#
            + #"{"type":"paragraph","data":{"text":"결제 <b>오류</b>를 고쳐요 &amp; 배포해요"}},"#
            + #"{"type":"list","data":{"style":"ordered","items":["시안 공유","인터뷰"]}}]}"#
        let body = try JSONSerialization.data(withJSONObject: ["result": ["type": "skill", "choices": [["message": blocks]]]])
        #expect(AlliClient.summary(status: 200, answer: body) == .success("## 회의 요약\n\n결제 오류를 고쳐요 & 배포해요\n\n1. 시안 공유\n2. 인터뷰"))
    }

    @Test func aMessageThatOnlyLooksLikeJSONStaysText() {
        #expect(AlliClient.blocks("{ 회의 }") == nil)
        #expect(AlliClient.blocks("{\"a\":1}") == nil)
    }

    @Test func noMessageIsNoSummary() {
        let empty = Data(#"{"result":{"choices":[{"message":"   "}]}}"#.utf8)
        if case .failure(.noSummary) = AlliClient.summary(status: 200, answer: empty) {} else {
            Issue.record("expected noSummary")
        }
    }

    @Test func readsAllisErrorCodes() {
        func failure(_ status: Int, _ body: String) -> PluginFailure? {
            if case .failure(let failure) = AlliClient.summary(status: status, answer: Data(body.utf8)) {
                return failure
            }
            return nil
        }
        #expect(failure(403, #"{"type":"APIError","code":7001,"message":"API-KEY is not valid"}"#) == .refused)
        #expect(failure(403, "") == .forbidden)
        #expect(failure(403, "Blocked") == .said(.forbidden, "Blocked"))
        let said = "Requested parameters are not valid."
        #expect(failure(400, #"{"code":7003,"message":"\#(said)"}"#) == .invalidInputs(said))
        #expect(failure(403, #"{"code":7004,"message":"Billing error"}"#) == .status(403, "Billing error"))
        #expect(failure(302, "") == .redirected)
        #expect(failure(404, "") == .notFound)
        #expect(failure(429, #"{"error":"Too many requests"}"#) == .status(429, "Too many requests"))
        let wrong = "wrongvar isn't valid variable name"
        #expect(failure(400, #"{"result": [], "errors": "\#(wrong)"}"#) == .invalidInputs(wrong))
        #expect(failure(400, #"{"errors": "bad mode"}"#) == .status(400, "bad mode"))
        // Alli answers a missing key with 200.
        #expect(failure(200, #"{"error":"valid api-key required"}"#) == .refused)
        #expect(failure(200, #"{"error":"Something else"}"#) == .status(200, "Something else"))
        #expect(throws: PluginFailure.refused) {
            try AlliClient.appsPage(status: 200, answer: Data(#"{"error":"valid api-key required"}"#.utf8)).get()
        }
        #expect(failure(500, #"{"code":7000,"message":"Something went wrong."}"#) == .status(500, "Something went wrong."))
    }

    @Test func listsAppsByNameAndDropsIdsThatCantBeOne() throws {
        let body = #"{"result":[{"id":"b2","name":"주간 보고","type":"single_action"},"#
            + #"{"id":"a1","name":"회의록 요약","type":"single_action","description":"요약"},"#
            + #"{"id":"../x","name":"이상한 앱"},{"id":"c3","name":""}]}"#
        let apps = try AlliClient.apps(status: 200, answer: Data(body.utf8)).get()
        // By name in the Mac's own order, which depends on its language.
        #expect(Set(apps.map(\.id)) == ["a1", "b2", "c3"])
        #expect(apps.map(\.name) == apps.map(\.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending })
        #expect(!apps.contains { $0.id == "../x" })
        #expect(apps.first { $0.id == "c3" }?.name == "c3")
    }

    @Test func readsTodaysListWithItsCursor() throws {
        let body = #"{"apps":[{"id":"m1","name":"기본 회의록","type":"agent","category":"x","published":true}],"cursor":"next-1"}"#
        let page = try AlliClient.appsPage(status: 200, answer: Data(body.utf8)).get()
        #expect(page.apps == [AlliApp(id: "m1", name: "기본 회의록", type: "agent")])
        #expect(page.cursor == "next-1")
        let last = try AlliClient.appsPage(status: 200, answer: Data(#"{"apps":[],"cursor":null}"#.utf8)).get()
        #expect(last.apps.isEmpty)
        #expect(last.cursor == nil)
    }

    /// A list in pages: each page's place says where the next one is.
    private func list(_ pages: [String: String]) async -> Result<[AlliApp], PluginFailure> {
        await AlliClient.apps(AlliConnection(server: "https://alli.example.com"), key: "k") { request in
            guard let url = request.url, url.path.hasSuffix("/v2/apps") else {
                return .success((status: 500, data: Data()))
            }
            let place = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "cursor" }?.value ?? ""
            guard let page = pages[place] else {
                return .success((status: 404, data: Data()))
            }
            return .success((status: 200, data: Data(page.utf8)))
        }
    }

    private func page(_ ids: [String], next: String?) -> String {
        let apps = ids.map { #"{"id":"\#($0)","name":"\#($0)"}"# }.joined(separator: ",")
        let cursor = next.map { "\"\($0)\"" } ?? "null"
        return #"{"apps":[\#(apps)],"cursor":\#(cursor)}"#
    }

    @Test func readsTheListToItsEnd() async throws {
        var pages: [String: String] = [:]
        for index in 0..<40 {
            pages[index == 0 ? "" : "c\(index)"] = page(["a\(index)", "b\(index)"], next: index == 39 ? nil : "c\(index + 1)")
        }
        let apps = try await list(pages).get()
        #expect(apps.count == 80)
        #expect(apps.contains { $0.id == "b39" })
    }

    /// Apps can move between pages while they are read, and a server can send one that was there already.
    @Test func anAppOrAPageThatComesTwiceIsReadOnce() async throws {
        let pages = ["": page(["a", "b"], next: "c1"), "c1": page(["b", "c"], next: "c2"), "c2": page(["d"], next: "c1")]
        #expect(try await list(pages).get().map(\.id).sorted() == ["a", "b", "c", "d"])
    }

    @Test func aPageThatFailsIsNoShorterList() async {
        #expect(await list(["": page(["a"], next: "c1")]) == .failure(.notFound))
    }

    @Test func aServerWithoutTodaysListIsAskedTheOlderWay() async throws {
        let apps = await AlliClient.apps(AlliConnection(server: "https://alli.example.com"), key: "k") { request in
            guard request.url?.path == "/webapi/apps" else {
                return .success((status: 404, data: Data()))
            }
            return .success((status: 200, data: Data(#"{"result":[{"id":"a1","name":"A"}]}"#.utf8)))
        }
        #expect(try apps.get().map(\.id) == ["a1"])
    }

    @Test func aNewConnectionSendsNowhere() {
        #expect(AlliConnection().server.isEmpty)
        #expect(AlliConnection().host == nil)
        #expect(throws: PluginFailure.self) { try AlliClient.request(AlliConnection(appID: "a1"), key: "k", values: [:], timeout: 30).get() }
        #expect(throws: PluginFailure.self) { try AlliClient.appsRequest(AlliConnection(), key: "k").get() }
    }

    @Test func appListAsksTheSameServerWithTheKeyOnly() throws {
        let request = try AlliClient.appsRequest(AlliConnection(server: "https://alli.example.com/"), key: "k").get()
        #expect(request.url?.absoluteString == "https://alli.example.com/webapi/v2/apps?pageSize=100")
        let next = try AlliClient.appsRequest(AlliConnection(server: "https://alli.example.com/"), key: "k", cursor: "a b&c").get()
        #expect(next.url?.absoluteString == "https://alli.example.com/webapi/v2/apps?pageSize=100&cursor=a%20b%26c")
        let older = try AlliClient.appsRequest(AlliConnection(server: "https://alli.example.com/"), key: "k", older: true).get()
        #expect(older.url?.absoluteString == "https://alli.example.com/webapi/apps")
        #expect(request.httpMethod == "GET")
        #expect(request.httpBody == nil)
        #expect(request.value(forHTTPHeaderField: "API-KEY") == "k")
        #expect(request.value(forHTTPHeaderField: "AGENT-EMAIL") == nil)
        let signed = try AlliClient.appsRequest(AlliConnection(server: "https://alli.example.com/", agentEmail: "jay@example.com"), key: "k").get()
        #expect(signed.value(forHTTPHeaderField: "AGENT-EMAIL") == "jay@example.com")
    }
}

@MainActor
@Suite struct AlliPluginTests {
    @Test func keepsAnAlliPluginsAppVariablesAndText() throws {
        let db = try AppDatabase.inMemory()
        let library = Library(db: db)
        var plugin = Plugin(name: "Alli", kind: .alli, position: 0,
                            alli: AlliConnection(server: "https://alli.example.com", appID: "a1", appName: "회의록 요약"))
        plugin.text = "회의록: {{transcript}}"
        try library.save(plugin)
        let saved = try #require(Library(db: db).plugins.first)
        #expect(saved == plugin)
        #expect(saved.alli.text == "회의록: {{transcript}}")
        #expect(saved.connection.text.isEmpty)
    }

    @Test func aNewAlliPluginSendsNowhereUntilItHasAServer() async {
        let plugin = Plugin(name: "Alli", kind: .alli, position: 0)
        #expect(plugin.destination == nil)
        let result = await plugin.summarize(secrets: ["API-KEY": "k"], values: [:], run: .test)
        #expect(result == .failure(.invalidAddress))
    }

    @Test func anAlliPluginNamesItsServerAndWhatItSends() {
        var plugin = Plugin(name: "Alli", kind: .alli, position: 0, alli: AlliConnection(server: "https://alli.example.com", appID: "a1"))
        plugin.text = "{{title}} {{transcript}}"
        plugin.alli.variables.append(.init(name: "date", value: "{{date}}"))
        #expect(plugin.destination == "alli.example.com")
        #expect(plugin.sentValues == [.title, .transcript, .date])
        var moved = plugin
        moved.alli.appID = "b2"
        #expect(moved.needsTest(after: plugin))
        moved = plugin
        moved.text = "{{transcript}}"
        #expect(!moved.needsTest(after: plugin))
    }
}
