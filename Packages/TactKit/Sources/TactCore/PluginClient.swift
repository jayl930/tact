import Foundation

/// What an API connection needs to ask for a summary. Header values are secrets: they are in the
/// Keychain (`PluginSecrets`), never here, so this can be saved, shown and shared as it is.
public struct APIConnection: Codable, Sendable, Hashable {
    public enum Method: String, Codable, Sendable, CaseIterable {
        case post = "POST"
        case put = "PUT"
    }

    public var method: Method
    /// The whole address, with whatever the service puts after its server's name.
    public var url: String
    /// Header names, in the order shown.
    public var headers: [String]
    /// The text to send, with `{{title}}` for values. See `PluginTemplate`.
    public var text: String
    /// The JSON to send, with `{{text}}` where the text goes.
    public var body: String
    /// Where the summary is in the answer. See `ResultPath`.
    public var resultPath: String

    public init(method: Method = .post, url: String = "", headers: [String] = [], text: String = "",
                body: String = PluginTemplate.standardBody, resultPath: String = "") {
        self.method = method
        self.url = url
        self.headers = headers
        self.text = text
        self.body = body
        self.resultPath = resultPath
    }

    /// A part that is missing, as in a plugin's file written by hand, is the one a new connection has.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        method = try values.decodeIfPresent(Method.self, forKey: .method) ?? .post
        url = try values.decodeIfPresent(String.self, forKey: .url) ?? ""
        headers = try values.decodeIfPresent([String].self, forKey: .headers) ?? []
        text = try values.decodeIfPresent(String.self, forKey: .text) ?? ""
        body = try values.decodeIfPresent(String.self, forKey: .body) ?? PluginTemplate.standardBody
        resultPath = try values.decodeIfPresent(String.self, forKey: .resultPath) ?? ""
    }

    /// The values of a meeting it sends, in the order they come up: the ones in the JSON, and the
    /// ones in the text where the JSON has the text. Nothing else about a meeting leaves the Mac.
    public var sentValues: [PluginValue] {
        var values: [PluginValue] = []
        for token in PluginTemplate.tokens(in: body) {
            let found = token == PluginTemplate.text ? PluginTemplate.tokens(in: text) : [token]
            for value in found.compactMap(PluginValue.init(rawValue:)) where !values.contains(value) {
                values.append(value)
            }
        }
        return values
    }

    /// The server it sends to: "backend.example.com".
    public var host: String? {
        let host = URLComponents(string: url.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased()
        return host?.isEmpty == false ? host : nil
    }

    /// Whether a change from `old` means the connection has to pass its test again. The text to send
    /// can change freely: it goes to the same place in the same way.
    public func needsTest(after old: APIConnection) -> Bool {
        var same = old
        same.text = text
        return same != self
    }
}

/// Why a plugin gave no summary.
public enum PluginFailure: Error, Equatable, Sendable {
    /// The address is empty or can't be read.
    case invalidAddress
    /// Not https, and not this Mac.
    case insecureAddress
    /// What is sent is not JSON once the values are in.
    case invalidBody
    /// The place of the summary can't be read.
    case invalidResultPath
    /// 401: the key is wrong or missing.
    case refused
    /// 403: whoever has this key may not do that, or not from here.
    case forbidden
    /// 404.
    case notFound
    /// Another status that isn't a success, with the start of what the server said about it.
    case status(Int, String)
    /// It sent Tact on to another server, which Tact doesn't follow.
    case redirected
    case timedOut
    /// The server couldn't be reached, or hung up. The system's own words.
    case network(String)
    /// This Mac had no way to the server, or lost it on the way. The system's own words.
    case offline(String)
    /// The answer stopped before its end, or ended in a way that is no end Tact knows. Holds the service's word for it,
    /// "" when it gave none. Half a summary reads like a whole one, so it is never kept.
    case interrupted(String)
    /// It answered, but there is no text where the summary should be. Holds the start of the answer.
    case noSummary(String)
    /// An Alli app's id that can't be one: only letters, digits, "-" and "_".
    case invalidAppID
    /// An Alli plugin has no account email, or one that can't be an email.
    case invalidAgentEmail
    /// An Alli app didn't take the variables it was sent. Holds what Alli said.
    case invalidInputs(String)
    /// The user's own Codex or Claude Code gave no summary.
    case cli(CLITool, CLIFailure)
    /// A model, asked directly, gave no summary.
    case model(ModelFailure)
    /// The summary came, but the library couldn't be written: the disk is full, say.
    case notSaved
    /// The Keychain has the plugin's keys, or may have them, and didn't give them out. Nothing was sent.
    case keysUnreadable
    /// One of the others, with what the server said about it.
    indirect case said(PluginFailure, String)

    /// The network, a limit, the time or this Mac was in the way. That says nothing against a connection that worked.
    public var isTemporary: Bool {
        switch self {
        case .network, .offline, .interrupted, .keysUnreadable, .timedOut, .status(429, _), .cli(_, .limit), .cli(_, .timedOut),
             .cli(_, .shellSilent), .model(.busy), .model(.noCredit), .model(.timedOut), .model(.ollamaNotRunning):
            true
        case .said(let failure, _):
            failure.isTemporary
        default:
            false
        }
    }

    /// This Mac had no way to the server, or lost it: the same request is worth sending once the network is back. A server
    /// that hangs up halfway looks the same, so whether the Mac is online has to be asked elsewhere.
    public var isOffline: Bool {
        switch self {
        case .offline: true
        case .said(let failure, _): failure.isOffline
        default: false
        }
    }

    /// The same without these keys in what the server said: some repeat the one they were sent. Of a header such as
    /// "Bearer abc", the key is the last word.
    func hiding(_ keys: [String]) -> PluginFailure {
        func clean(_ text: String) -> String {
            keys.compactMap { $0.split(whereSeparator: \.isWhitespace).last }.reduce(text) { text, key in
                text.replacingOccurrences(of: key, with: "••••")
            }
        }
        return switch self {
        case .status(let code, let text): .status(code, clean(text))
        case .noSummary(let text): .noSummary(clean(text))
        case .said(let failure, let text): .said(failure, clean(text))
        default: self
        }
    }
}

/// Asks an API connection for a summary. It talks to the one server the user named and no other.
public enum PluginClient {
    /// How long a test may take, and a summary of a real meeting.
    public static let testTimeout: TimeInterval = 30
    public static let summaryTimeout: TimeInterval = 300

    /// The request for one meeting, or why it can't be made. `secrets` are the header values, by name.
    public static func request(_ connection: APIConnection, secrets: [String: String], values: [PluginValue: String],
                               timeout: TimeInterval) -> Result<URLRequest, PluginFailure> {
        let address = connection.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: address), let scheme = parts.scheme?.lowercased(),
              let host = parts.host?.lowercased(), !host.isEmpty, let url = parts.url else {
            return .failure(.invalidAddress)
        }
        guard scheme == "https" || scheme == "http" && isThisMac(host) else {
            return .failure(scheme == "http" ? .insecureAddress : .invalidAddress)
        }
        guard ResultPath(connection.resultPath) != nil else {
            return .failure(.invalidResultPath)
        }
        let text = PluginTemplate.fill(connection.text, with: values)
        guard let body = PluginTemplate.body(connection.body, text: text, values: values) else {
            return .failure(.invalidBody)
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: timeout)
        request.httpMethod = connection.method.rawValue
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for name in connection.headers {
            let name = name.trimmingCharacters(in: .whitespaces)
            if !name.isEmpty, let value = secrets[name], !value.isEmpty {
                request.setValue(value, forHTTPHeaderField: name)
            }
        }
        return .success(request)
    }

    /// Plain http is only for a server on this Mac.
    static func isThisMac(_ host: String) -> Bool {
        host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "[::1]" || host.hasSuffix(".localhost")
    }

    /// What an answer means: the summary, or why there is none.
    public static func summary(status: Int, answer: Data, resultPath: String) -> Result<String, PluginFailure> {
        let start = start(of: answer)
        switch status {
        case 200..<300:
            guard let path = ResultPath(resultPath) else {
                return .failure(.invalidResultPath)
            }
            if let summary = path.summary(in: answer) {
                return .success(summary)
            }
            return .failure(.noSummary(start))
        case 300..<400: return .failure(.redirected)
        case 401: return .failure(.refused)
        case 403: return .failure(start.isEmpty ? .forbidden : .said(.forbidden, start))
        case 404: return .failure(.notFound)
        default: return .failure(.status(status, start))
        }
    }

    /// The start of an answer, to show.
    static func start(of answer: Data) -> String {
        String(String(data: answer, encoding: .utf8)?.prefix(2000) ?? "")
    }

    /// Sends the request and reads the summary out of the answer. Nothing is kept: no cookies, no cache.
    public static func send(_ request: URLRequest, resultPath: String) async -> Result<String, PluginFailure> {
        switch await exchange(request) {
        case .success(let answer): return summary(status: answer.status, answer: answer.data, resultPath: resultPath)
        case .failure(let failure): return .failure(failure)
        }
    }

    /// Sends a request and hands back the answer as it came: its status and what it said. The whole of it has to come
    /// within the request's time limit: a server that is only heard from at the end gives no other sign of being stuck.
    /// A redirect to another server is not followed. Nothing is kept: no cookies, no cache.
    public static func exchange(_ request: URLRequest) async -> Result<(status: Int, data: Data), PluginFailure> {
        let session = URLSession(configuration: configuration(for: request))
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(for: request, delegate: SameServer())
            guard let status = (response as? HTTPURLResponse)?.statusCode else {
                return .failure(.network("No HTTP answer"))
            }
            return .success((status: status, data: data))
        } catch {
            return .failure(failure(error, of: request))
        }
    }

    /// As `exchange`, for an answer that comes line by line while it is written. It may take as long as it needs, if only
    /// the model gets on with it: the request's time limit is for the way to its first thought or text, counted from now,
    /// and `pause` for the time from one bit of the text to the next. `line` tells what a line is. The answer is over at
    /// its own last event. Tests give a `setup` that has no network.
    static func stream(_ request: URLRequest, pause: TimeInterval = AnswerStream.longestPause, over setup: URLSessionConfiguration? = nil,
                       line: @escaping @Sendable (Data) -> AnswerLine) async -> Result<(status: Int, data: Data), PluginFailure> {
        let silence = Silence(request.timeoutInterval)
        let session = URLSession(configuration: setup ?? configuration(for: request, streams: true))
        defer { session.finishTasksAndInvalidate() }
        do {
            // Until it begins to answer, the session keeps the request's time limit by itself.
            let (bytes, response) = try await session.bytes(for: request, delegate: SameServer())
            let task = bytes.task
            // Not every server hangs up after the last event.
            defer { task.cancel() }
            guard let status = (response as? HTTPURLResponse)?.statusCode else {
                return .failure(.network("No HTTP answer"))
            }
            let answer = try await withTaskCancellationHandler {
                try await AnswerStream(pause: pause, line: line).read(bytes, silence: silence) { task.cancel() }
            } onCancel: {
                // A model on this Mac stops writing once nobody listens.
                task.cancel()
            }
            return .success((status: status, data: answer))
        } catch let silent as AnswerStream.FellSilent {
            return .failure(silent.isHalfway ? .model(.timedOut(seconds: Int(pause))) : .timedOut)
        } catch {
            return .failure(failure(error, of: request))
        }
    }

    static func configuration(for request: URLRequest, streams: Bool = false) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        if !streams {
            // The whole answer has this long, not only each part of it.
            configuration.timeoutIntervalForResource = request.timeoutInterval
        }
        if isForThisMac(request) {
            // What is for this Mac never goes through a proxy, which would take it off the Mac.
            configuration.connectionProxyDictionary = [:]
        }
        return configuration
    }

    /// What kept an answer from coming.
    static func failure(_ error: any Error, of request: URLRequest) -> PluginFailure {
        let said = error.localizedDescription
        guard let error = error as? URLError else {
            return .network(said)
        }
        switch error.code {
        case .timedOut:
            return .timedOut
        // No network, one that Tact may not use, or one that went away halfway, as when the Mac falls asleep. Nor is the
        // network there when the server's name can't be looked up: a plugin is only asked for summaries once a test has
        // reached its server. A server that is found and refuses the connection is another matter: it is down.
        case .notConnectedToInternet, .dataNotAllowed, .networkConnectionLost, .cannotFindHost, .dnsLookupFailed:
            // No network is needed to reach this Mac.
            return isForThisMac(request) ? .network(said) : .offline(said)
        default:
            return .network(said)
        }
    }

    private static func isForThisMac(_ request: URLRequest) -> Bool {
        request.url?.host.map { isThisMac($0.lowercased()) } ?? false
    }

    /// Makes the request for one meeting and sends it.
    public static func summarize(_ connection: APIConnection, secrets: [String: String], values: [PluginValue: String],
                                 timeout: TimeInterval = summaryTimeout) async -> Result<String, PluginFailure> {
        switch request(connection, secrets: secrets, values: values, timeout: timeout) {
        case .success(let request):
            return await send(request, resultPath: connection.resultPath).mapError { $0.hiding(Array(secrets.values)) }
        case .failure(let failure): return .failure(failure)
        }
    }
}

/// Follows a redirect only to the server the request was for. Sent elsewhere, the request stops and
/// the redirect itself is the answer, so a transcript and its key never reach a server the user didn't name.
private final class SameServer: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        guard let from = task.originalRequest?.url, let to = request.url,
              from.scheme == to.scheme, from.host == to.host, from.port == to.port else {
            return nil
        }
        return request
    }
}

/// A made-up meeting for testing a connection, so a test never sends a real one.
public enum PluginSample {
    private struct Line {
        let time: String
        let name: String
        let text: String
    }

    public static func values(_ language: AppLanguage) -> [PluginValue: String] {
        let (mina, joon) = (language.pick("Mina", "민지"), language.pick("Joon", "준호"))
        let lines = [
            Line(time: "00:00:04", name: mina,
                 text: language.pick("I'll share the draft of the new sign-up screen by Thursday.", "새 가입 화면 시안은 목요일까지 공유할게요.")),
            Line(time: "00:00:11", name: joon,
                 text: language.pick("Good. I have three user interviews on Friday and will write them up on Monday.",
                                     "좋아요. 저는 금요일에 사용자 인터뷰 세 건을 하고 월요일에 정리해서 올릴게요.")),
            Line(time: "00:00:21", name: mina,
                 text: language.pick("We found what caused the payment error. The fix goes out with the next release.",
                                     "결제 오류는 원인을 찾았고, 다음 배포에 수정이 들어가요.")),
            Line(time: "00:00:29", name: joon,
                 text: language.pick("Then let's meet again next Tuesday at 10.", "그럼 다음 회의는 다음 주 화요일 10시에 하죠.")),
        ]
        return [
            .transcript: lines.map { "\($0.name): \($0.text)" }.joined(separator: "\n"),
            .timedTranscript: lines.map { "[\($0.time)] \($0.name): \($0.text)" }.joined(separator: "\n"),
            .title: language.pick("Weekly meeting (sample)", "주간 회의 (샘플)"),
            .date: "2026-01-05",
            .time: "10:00~10:30",
            .attendees: language.pick("Mina, Joon", "민지, 준호"),
            .language: language.pick("English", "한국어"),
            .meeting: language.pick("Weekly meeting", "주간 회의"),
            .terms: language.pick("Tact, RAG", "Tact, RAG"),
        ]
    }
}
