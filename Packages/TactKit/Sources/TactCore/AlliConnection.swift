import Foundation

/// How Tact asks an Alli app for a summary, through Alli's Run App API. The key is a secret: it is in
/// the Keychain (`PluginSecrets`, under `AlliConnection.keyHeader`), never here, so this can be saved,
/// shown and shared as it is.
public struct AlliConnection: Codable, Sendable, Hashable {
    /// One of the app's variables and what Tact puts in it.
    public struct Variable: Codable, Sendable, Hashable {
        /// The name the app gave it, such as "input".
        public var name: String
        /// What goes in it, with `{{text}}` for the text to send and `{{title}}` for values. See `PluginTemplate`.
        public var value: String

        public init(name: String, value: String) {
            self.name = name
            self.value = value
        }
    }

    /// The header the key goes in.
    public static let keyHeader = "API-KEY"
    /// The header the account's email goes in. Alli takes a run without it, but then it can't say whose
    /// run it was, so Tact asks for it.
    public static let emailHeader = "AGENT-EMAIL"

    /// The server's address, without the part Tact adds. Empty until the user types it: Tact names no
    /// server of its own, so nothing is sent before the user says where.
    public var server: String
    /// The email of the Alli account the runs are made as. Sent with every run; a run is not made without it.
    public var agentEmail: String
    /// The app's id, as Alli gives it.
    public var appID: String
    /// What the app is called in Alli, to show which one this is. Not sent.
    public var appName: String
    /// The app's variables and what Tact puts in each.
    public var variables: [Variable]
    /// What goes in the app's chat box (the run's "chat.message"), with values as in `text`. Empty sends
    /// no chat at all, for an app that only takes variables.
    public var message: String
    /// Whether Alli keeps the run in its conversation history ("isStateful"). Off unless the user
    /// turns it on, so a meeting leaves no record there by default.
    public var keepsHistory: Bool
    /// The text to send, with `{{title}}` for values. See `PluginTemplate`.
    public var text: String

    public init(server: String = "", agentEmail: String = "", appID: String = "", appName: String = "",
                variables: [Variable] = [Variable(name: "input", value: "{{\(PluginTemplate.text)}}")], message: String = "",
                keepsHistory: Bool = false, text: String = "") {
        self.server = server
        self.agentEmail = agentEmail
        self.appID = appID
        self.appName = appName
        self.variables = variables
        self.message = message
        self.keepsHistory = keepsHistory
        self.text = text
    }

    /// A part that is missing, as in a plugin's file written by hand, is the one a new connection has.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let new = AlliConnection()
        server = try values.decodeIfPresent(String.self, forKey: .server) ?? ""
        agentEmail = try values.decodeIfPresent(String.self, forKey: .agentEmail) ?? ""
        appID = try values.decodeIfPresent(String.self, forKey: .appID) ?? ""
        appName = try values.decodeIfPresent(String.self, forKey: .appName) ?? ""
        variables = try values.decodeIfPresent([Variable].self, forKey: .variables) ?? new.variables
        message = try values.decodeIfPresent(String.self, forKey: .message) ?? ""
        keepsHistory = try values.decodeIfPresent(Bool.self, forKey: .keepsHistory) ?? false
        text = try values.decodeIfPresent(String.self, forKey: .text) ?? ""
    }

    /// The server it sends to: "alli.example.com".
    public var host: String? {
        (try? base().get())?.host?.lowercased()
    }

    /// The values of a meeting it sends, in the order they come up: the ones in the message and the
    /// variables, and the ones in the text where one of those takes the text. Nothing else about a
    /// meeting leaves the Mac.
    public var sentValues: [PluginValue] {
        var values: [PluginValue] = []
        for template in [message] + variables.map(\.value) {
            for token in PluginTemplate.tokens(in: template) {
                let found = token == PluginTemplate.text ? PluginTemplate.tokens(in: text) : [token]
                for value in found.compactMap(PluginValue.init(rawValue:)) where !values.contains(value) {
                    values.append(value)
                }
            }
        }
        return values
    }

    /// Whether a change from `old` means it has to pass its test again: another server, account, app or
    /// variable may not answer, and so may an app that gets a chat where it had none, or the other way round. The
    /// text, the message's words, what goes in each variable and the app's shown name can change freely.
    public func needsTest(after old: AlliConnection) -> Bool {
        server.trimmingCharacters(in: .whitespacesAndNewlines) != old.server.trimmingCharacters(in: .whitespacesAndNewlines)
            || email != old.email
            || appID.trimmingCharacters(in: .whitespaces) != old.appID.trimmingCharacters(in: .whitespaces)
            || variables.map(\.name) != old.variables.map(\.name)
            || sendsChat != old.sendsChat
    }

    /// The account's email as it is sent, or nil while it isn't one: one "@" with something on both
    /// sides, a dot in the domain, and no spaces or other characters a header can't carry.
    public var email: String? {
        let email = agentEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        guard email.count <= 254, parts.count == 2, !parts[0].isEmpty, parts[1].contains("."),
              !parts[1].hasPrefix("."), !parts[1].hasSuffix("."),
              email.unicodeScalars.allSatisfy({ (33..<127).contains($0.value) })
        else {
            return nil
        }
        return email
    }

    /// Whether a run has a chat message.
    public var sendsChat: Bool {
        !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// What a new Alli plugin sends: the standard request for minutes, then the meeting.
    public static func standardText(_ language: AppLanguage) -> String {
        SummaryPrompt.instructions + "\n\n" + SummaryPrompt.meeting(language)
    }

    /// The server's address, checked: https, or plain http to this Mac; no user, password, query or
    /// fragment, which would let what Tact adds be read as something else.
    func base() -> Result<URL, PluginFailure> {
        let address = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: address), let scheme = parts.scheme?.lowercased(),
              let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else {
            return .failure(.invalidAddress)
        }
        guard scheme == "https" || scheme == "http" && PluginClient.isThisMac(host) else {
            return .failure(scheme == "http" ? .insecureAddress : .invalidAddress)
        }
        while parts.path.hasSuffix("/") {
            parts.path.removeLast()
        }
        guard let url = parts.url else {
            return .failure(.invalidAddress)
        }
        return .success(url)
    }

    /// An app id is base64, as Alli gives them ("TExNQXBwOj…=="): ASCII letters, digits and "-", "_",
    /// "=", "+", "/" only. Nothing else, so with its "/" escaped it can't reach another path on the server.
    static func isAppID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 200 && id.allSatisfy { ($0.isASCII && ($0.isLetter || $0.isNumber)) || "-_=+/".contains($0) }
    }

    /// The address of a run of the app: the server, then "/webapi/apps/<id>/run".
    func runURL() -> Result<URL, PluginFailure> {
        // The server first: with none, the app can't be found anyway.
        let base: URL
        switch self.base() {
        case .success(let found): base = found
        case .failure(let failure): return .failure(failure)
        }
        let id = appID.trimmingCharacters(in: .whitespaces)
        guard Self.isAppID(id) else {
            return .failure(.invalidAppID)
        }
        // One part of the path: a "/" in the id is sent as %2F, so it is never a step to another path.
        guard var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            return .failure(.invalidAddress)
        }
        parts.percentEncodedPath += "/webapi/apps/" + id.replacingOccurrences(of: "/", with: "%2F") + "/run"
        guard let url = parts.url else {
            return .failure(.invalidAddress)
        }
        return .success(url)
    }

    /// The address of a page of the list of apps the key can see: "/webapi/v2/apps", or "/webapi/apps"
    /// on an older server, which has no pages.
    func appsURL(cursor: String? = nil, older: Bool = false) -> Result<URL, PluginFailure> {
        base().flatMap { base in
            guard !older else {
                return .success(base.appendingPathComponent("webapi").appendingPathComponent("apps"))
            }
            let list = base.appendingPathComponent("webapi").appendingPathComponent("v2").appendingPathComponent("apps")
            guard var parts = URLComponents(url: list, resolvingAgainstBaseURL: false) else {
                return .failure(.invalidAddress)
            }
            // The cursor is the server's own text: every character but the plain ones is escaped, "&" too.
            let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
            parts.percentEncodedQuery = "pageSize=100"
                + (cursor?.addingPercentEncoding(withAllowedCharacters: plain).map { "&cursor=" + $0 } ?? "")
            guard let url = parts.url else {
                return .failure(.invalidAddress)
            }
            return .success(url)
        }
    }
}
