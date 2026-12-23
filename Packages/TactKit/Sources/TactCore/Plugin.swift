import Foundation
import GRDB

/// A connection to something outside Tact that writes a summary of a transcript. Tact has none until
/// the user adds one, and sends nothing to one they didn't add.
public struct Plugin: Codable, Sendable, Identifiable, Hashable, FetchableRecord, PersistableRecord {
    /// How Tact talks to it. Every kind is built into Tact; a plugin is one kind with its settings.
    public enum Kind: String, Codable, Sendable, CaseIterable, DatabaseValueConvertible {
        /// One request to an address the user gives; the summary is in the answer.
        case api
        /// The user's own Codex on this Mac, signed in with their own account.
        case codex
        /// The user's own Claude Code on this Mac, signed in with their own account.
        case claude
        /// An app in the user's Alli, run with Alli's Run App API.
        case alli

        /// The command line tool this kind runs, if it runs one.
        public var tool: CLITool? {
            switch self {
            case .codex: .codex
            case .claude: .claude
            case .api, .alli: nil
            }
        }
    }

    public var id: UUID
    /// What the user calls it. Tact has no names of services of its own.
    public var name: String
    public var kind: Kind
    public var position: Int
    /// How to reach it, for an API connection. Its secrets are in the Keychain, under its id.
    public var connection: APIConnection
    /// How to run it, for Codex.
    public var codex: CLIConnection
    /// How to run it, for Claude Code.
    public var claude: CLIConnection
    /// Which Alli app to run and what it gets, for Alli. Its key is in the Keychain, under its id.
    public var alli: AlliConnection
    /// The user's own switch. It only counts once the connection passed its test.
    public var isOn: Bool
    /// When the connection as it is now last gave a summary in a test; nil before, and after a change
    /// to where or how it sends.
    public var testedAt: Date?

    public init(id: UUID = UUID(), name: String, kind: Kind, position: Int, connection: APIConnection = APIConnection(),
                codex: CLIConnection = CLIConnection(), claude: CLIConnection = CLIConnection(),
                alli: AlliConnection = AlliConnection()) {
        self.id = id
        self.name = name
        self.kind = kind
        self.position = position
        self.connection = connection
        self.codex = codex
        self.claude = claude
        self.alli = alli
        self.isOn = false
    }

    /// How to run `tool`, for the kind that does.
    public subscript(tool: CLITool) -> CLIConnection {
        get {
            switch tool {
            case .codex: codex
            case .claude: claude
            }
        }
        set {
            switch tool {
            case .codex: codex = newValue
            case .claude: claude = newValue
            }
        }
    }

    /// Whether a change from `old` means it has to pass its test again: it would send somewhere else,
    /// in another way, or to another model.
    public func needsTest(after old: Plugin) -> Bool {
        connection.needsTest(after: old.connection) || codex.needsTest(after: old.codex)
            || claude.needsTest(after: old.claude) || alli.needsTest(after: old.alli)
    }

    /// The command line tool it runs; nil for a kind that sends a request itself.
    public var tool: CLITool? { kind.tool }

    /// The text it sends, with `{{title}}` for values.
    public var text: String {
        get {
            switch kind {
            case .api: connection.text
            case .codex: codex.text
            case .claude: claude.text
            case .alli: alli.text
            }
        }
        set {
            switch kind {
            case .api: connection.text = newValue
            case .codex: codex.text = newValue
            case .claude: claude.text = newValue
            case .alli: alli.text = newValue
            }
        }
    }

    /// Summaries can be made with it: it passed its test and is switched on. Until then it shows
    /// nowhere but on the Plugins page.
    public var isReady: Bool { isOn && testedAt != nil }

    /// Where a summary goes to be written, for the user: the server's name, or the company behind Codex or Claude Code.
    public var destination: String? {
        switch kind {
        case .api: connection.host
        case .codex: CLITool.codex.company
        case .claude: CLITool.claude.company
        case .alli: alli.host
        }
    }

    /// The values of a meeting it sends, in the order they first appear.
    public var sentValues: [PluginValue] {
        if kind == .api {
            return connection.sentValues
        }
        if kind == .alli {
            return alli.sentValues
        }
        var values: [PluginValue] = []
        for value in PluginTemplate.tokens(in: text).compactMap(PluginValue.init(rawValue:)) where !values.contains(value) {
            values.append(value)
        }
        return values
    }

    /// Asks it for a summary of these values, the way its kind works. A test, with the made-up meeting,
    /// gets less time and doesn't wait for another summary of the same tool to end.
    public func summarize(secrets: [String: String], values: [PluginValue: String], test: Bool = false) async
        -> Result<String, PluginFailure> {
        switch kind {
        case .api:
            await PluginClient.summarize(connection, secrets: secrets, values: values,
                                         timeout: test ? PluginClient.testTimeout : PluginClient.summaryTimeout)
        case .codex:
            await summarize(with: .codex, codex, values: values, test: test)
        case .claude:
            await summarize(with: .claude, claude, values: values, test: test)
        case .alli:
            await AlliClient.summarize(alli, key: secrets[AlliConnection.keyHeader] ?? "", values: values,
                                       timeout: test ? PluginClient.testTimeout : PluginClient.summaryTimeout)
        }
    }

    private func summarize(with tool: CLITool, _ connection: CLIConnection, values: [PluginValue: String], test: Bool) async
        -> Result<String, PluginFailure> {
        await CLIClient.summarize(tool, connection, values: values, timeout: test ? CLIClient.testTimeout : CLIClient.summaryTimeout,
                                  oneAtATime: !test)
    }

    /// A name for a new plugin that no other has: "API connection", then "API connection 2".
    public static func freeName(_ base: String, among taken: [String]) -> String {
        guard taken.contains(base) else {
            return base
        }
        var number = 2
        while taken.contains("\(base) \(number)") {
            number += 1
        }
        return "\(base) \(number)"
    }
}
