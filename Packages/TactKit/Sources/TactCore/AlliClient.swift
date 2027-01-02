import Foundation

/// An app in the user's Alli, as the list of apps gives it.
public struct AlliApp: Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    /// Alli's word for it: "single_action", "skill", …
    public var type: String
    public var description: String

    public init(id: String, name: String, type: String = "", description: String = "") {
        self.id = id
        self.name = name
        self.type = type
        self.description = description
    }
}

/// Asks an Alli app for a summary with the Run App API, and reads the user's list of apps. It talks to
/// the one server the user named and no other, with the rules of `PluginClient`.
public enum AlliClient {
    /// The request for one meeting, or why it can't be made.
    public static func request(_ connection: AlliConnection, key: String, values: [PluginValue: String],
                               timeout: TimeInterval) -> Result<URLRequest, PluginFailure> {
        let url: URL
        switch connection.runURL() {
        case .success(let found): url = found
        case .failure(let failure): return .failure(failure)
        }
        // Whose run it is: Tact sends none without it.
        guard let email = connection.email else {
            return .failure(.invalidAgentEmail)
        }
        let names = connection.variables.map { $0.name.trimmingCharacters(in: .whitespaces) }
        // A run needs something to work on: a variable or a chat message.
        guard !names.isEmpty || connection.sendsChat, !names.contains(""), Set(names).count == names.count else {
            return .failure(.invalidInputs(""))
        }
        let text = PluginTemplate.fill(connection.text, with: values)
        var inputs: [String: String] = [:]
        for (name, variable) in zip(names, connection.variables) {
            inputs[name] = PluginTemplate.fill(variable.value, with: values, text: text)
        }
        var body: [String: Any] = ["inputs": inputs, "mode": "sync", "isStateful": connection.keepsHistory]
        if connection.sendsChat {
            body["chat"] = ["message": PluginTemplate.fill(connection.message, with: values, text: text)]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            return .failure(.invalidBody)
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.httpBody = data
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !key.isEmpty {
            request.setValue(key, forHTTPHeaderField: AlliConnection.keyHeader)
        }
        request.setValue(email, forHTTPHeaderField: AlliConnection.emailHeader)
        return .success(request)
    }

    /// What a run's answer means: the summary, or why there is none.
    public static func summary(status: Int, answer: Data) -> Result<String, PluginFailure> {
        switch status {
        case 200..<300:
            if let summary = summary(in: answer) {
                return .success(summary)
            }
            return .failure(said(answer) ?? .noSummary(PluginClient.start(of: answer)))
        default:
            return .failure(failure(status: status, answer: answer))
        }
    }

    /// Makes the request for one meeting and sends it.
    public static func summarize(_ connection: AlliConnection, key: String, values: [PluginValue: String],
                                 timeout: TimeInterval = PluginClient.summaryTimeout) async -> Result<String, PluginFailure> {
        switch request(connection, key: key, values: values, timeout: timeout) {
        case .success(let request):
            return await PluginClient.exchange(request).flatMap { summary(status: $0.status, answer: $0.data) }
        case .failure(let failure):
            return .failure(failure)
        }
    }

    /// The request for a page of the list of apps the key can see. Only the key is sent, and the
    /// account's email once it is one.
    public static func appsRequest(_ connection: AlliConnection, key: String, cursor: String? = nil,
                                   older: Bool = false) -> Result<URLRequest, PluginFailure> {
        connection.appsURL(cursor: cursor, older: older).map { url in
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: PluginClient.testTimeout)
            request.httpMethod = "GET"
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            if !key.isEmpty {
                request.setValue(key, forHTTPHeaderField: AlliConnection.keyHeader)
            }
            if let email = connection.email {
                request.setValue(email, forHTTPHeaderField: AlliConnection.emailHeader)
            }
            return request
        }
    }

    /// The apps in one answer to the list request, and where the next page starts. Today's list has
    /// "apps" and a cursor; an older server's has "result" and no pages.
    public static func appsPage(status: Int, answer: Data) -> Result<(apps: [AlliApp], cursor: String?), PluginFailure> {
        guard (200..<300).contains(status) else {
            return .failure(failure(status: status, answer: answer))
        }
        guard let json = try? JSONSerialization.jsonObject(with: answer) as? [String: Any],
              let list = json["apps"] as? [[String: Any]] ?? json["result"] as? [[String: Any]] else {
            return .failure(said(answer) ?? .noSummary(PluginClient.start(of: answer)))
        }
        let apps = list.compactMap { item -> AlliApp? in
            guard let id = item["id"] as? String, AlliConnection.isAppID(id) else {
                return nil
            }
            let name = (item["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? id
            return AlliApp(id: id, name: name, type: item["type"] as? String ?? "", description: item["description"] as? String ?? "")
        }
        let cursor = (json["cursor"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return .success((apps, cursor))
    }

    /// The apps in an answer to the list request, by name.
    public static func apps(status: Int, answer: Data) -> Result<[AlliApp], PluginFailure> {
        appsPage(status: status, answer: answer).map { sorted($0.apps) }
    }

    typealias Fetch = @Sendable (URLRequest) async -> Result<(status: Int, data: Data), PluginFailure>

    /// Reads the user's list of apps, page by page to its end, from today's list or, where the server
    /// doesn't give it, the older one.
    public static func apps(_ connection: AlliConnection, key: String) async -> Result<[AlliApp], PluginFailure> {
        await apps(connection, key: key) { await PluginClient.exchange($0) }
    }

    static func apps(_ connection: AlliConnection, key: String, fetch: Fetch) async -> Result<[AlliApp], PluginFailure> {
        func ask(_ request: Result<URLRequest, PluginFailure>) async -> Result<(status: Int, data: Data), PluginFailure> {
            switch request {
            case .success(let request): await fetch(request)
            case .failure(let failure): .failure(failure)
            }
        }
        var found: [AlliApp] = []
        var ids: Set<String> = []
        var cursor: String?
        // The pages asked for so far, by where they start.
        var cursors: Set<String> = []
        while true {
            let answer: (status: Int, data: Data)
            switch await ask(appsRequest(connection, key: key, cursor: cursor)) {
            case .success(let got): answer = got
            case .failure(let failure): return .failure(failure)
            }
            // A server without today's list, or one that won't show it to this key, is asked the older way.
            if cursor == nil, !(200..<300).contains(answer.status) {
                return await ask(appsRequest(connection, key: key, older: true)).flatMap { apps(status: $0.status, answer: $0.data) }
            }
            switch appsPage(status: answer.status, answer: answer.data) {
            case .success(let page):
                found += page.apps.filter { ids.insert($0.id).inserted }
                // A page that was already read starts the list over.
                guard let next = page.cursor, cursors.insert(next).inserted else {
                    return .success(sorted(found))
                }
                cursor = next
            case .failure(let failure):
                return .failure(failure)
            }
        }
    }

    private static func sorted(_ apps: [AlliApp]) -> [AlliApp] {
        apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: - Reading answers

    /// The text of a run: every response's message, one after another ("responses" today, "choices"
    /// in older servers). What the user sent, if it comes back, is left out. A skill's message is
    /// blocks of an editor as JSON, which are read into Markdown.
    static func summary(in answer: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: answer) as? [String: Any],
              let result = json["result"] as? [String: Any],
              let items = result["responses"] as? [[String: Any]] ?? result["choices"] as? [[String: Any]] else {
            return nil
        }
        let parts = items.compactMap { item -> String? in
            guard let message = item["message"] as? String, (item["sender"] as? String)?.lowercased() != "user" else {
                return nil
            }
            let text = (blocks(message) ?? message).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }

    /// Editor blocks ({"blocks": [{"type": "header", "data": {"text": …, "level": 2}}, …]}) as Markdown;
    /// nil when the message isn't blocks.
    static func blocks(_ message: String) -> String? {
        guard message.first == "{" || message.first == "[",
              let json = try? JSONSerialization.jsonObject(with: Data(message.utf8)) else {
            return nil
        }
        let list = (json as? [String: Any])?["blocks"] as? [[String: Any]] ?? json as? [[String: Any]]
        guard let list else {
            return nil
        }
        var lines: [String] = []
        for block in list {
            let data = block["data"] as? [String: Any] ?? [:]
            let type = (block["type"] as? String ?? "").lowercased()
            if let items = data["items"] as? [Any] {
                let ordered = (data["style"] as? String) == "ordered"
                for (index, item) in items.enumerated() {
                    let text = (item as? String) ?? ((item as? [String: Any])?["content"] as? String) ?? ""
                    lines.append((ordered ? "\(index + 1). " : "- ") + plain(text))
                }
            } else if let text = data["text"] as? String {
                if type == "header" || type == "heading" {
                    let level = min(max(data["level"] as? Int ?? 2, 1), 6)
                    lines.append(String(repeating: "#", count: level) + " " + plain(text))
                } else {
                    lines.append(plain(text))
                }
            } else {
                continue
            }
            lines.append("")
        }
        let markdown = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return markdown.isEmpty ? nil : markdown
    }

    /// Text without the HTML an editor keeps in it.
    private static func plain(_ html: String) -> String {
        var text = html.replacingOccurrences(of: "<br>", with: "\n").replacingOccurrences(of: "<br/>", with: "\n")
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (entity, character) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: entity, with: character)
        }
        return text
    }

    /// Why an answer that isn't a success has no summary. Alli says what was wrong with a code: 7001 a
    /// wrong key, 7003 a variable the app doesn't take. A 403 without a code is no word on the key: something before
    /// Alli may have sent it.
    static func failure(status: Int, answer: Data) -> PluginFailure {
        let said = try? JSONSerialization.jsonObject(with: answer) as? [String: Any]
        let code = said?["code"] as? Int
        let message = said?["message"] as? String ?? said?["error"] as? String ?? said?["errors"] as? String ?? PluginClient.start(of: answer)
        // backend-ja says a wrong variable as 400 {"errors": "x isn't valid variable name"}, with no code.
        let aboutVariable = status == 400 && message.lowercased().contains("variable")
        switch (status, code) {
        case (_, 7001), (401, _): return .refused
        case (_, 7003): return .invalidInputs(message)
        case (400, _) where aboutVariable: return .invalidInputs(message)
        case (300..<400, _): return .redirected
        case (403, nil): return message.isEmpty ? .forbidden : .said(.forbidden, message)
        case (404, _): return .notFound
        default: return .status(status, message)
        }
    }

    /// The error an answer that looks fine carries: Alli says "valid api-key required" with status 200.
    static func said(_ answer: Data) -> PluginFailure? {
        guard let json = try? JSONSerialization.jsonObject(with: answer) as? [String: Any],
              let error = json["error"] as? String, !error.isEmpty else {
            return nil
        }
        let words = error.lowercased()
        return words.contains("api-key") || words.contains("api key") ? .refused : .status(200, error)
    }
}
