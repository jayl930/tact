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
    }

    public var id: UUID
    /// What the user calls it. Tact has no names of services of its own.
    public var name: String
    public var kind: Kind
    public var position: Int
    /// How to reach it, for an API connection. Its secrets are in the Keychain, under its id.
    public var connection: APIConnection
    /// How to run it, for Codex.
    public var codex: CodexConnection
    /// The user's own switch. It only counts once the connection passed its test.
    public var isOn: Bool
    /// When the connection as it is now last gave a summary in a test; nil before, and after a change
    /// to where or how it sends.
    public var testedAt: Date?

    public init(id: UUID = UUID(), name: String, kind: Kind, position: Int, connection: APIConnection = APIConnection(),
                codex: CodexConnection = CodexConnection()) {
        self.id = id
        self.name = name
        self.kind = kind
        self.position = position
        self.connection = connection
        self.codex = codex
        self.isOn = false
    }

    /// Whether a change from `old` means it has to pass its test again: it would send somewhere else,
    /// in another way, or to another model.
    public func needsTest(after old: Plugin) -> Bool {
        connection.needsTest(after: old.connection) || codex.needsTest(after: old.codex)
    }

    /// The text it sends, with `{{title}}` for values.
    public var text: String {
        get { kind == .codex ? codex.text : connection.text }
        set {
            if kind == .codex {
                codex.text = newValue
            } else {
                connection.text = newValue
            }
        }
    }

    /// Summaries can be made with it: it passed its test and is switched on. Until then it shows
    /// nowhere but on the Plugins page.
    public var isReady: Bool { isOn && testedAt != nil }

    /// Where a summary goes to be written, for the user: the server's name, or OpenAI for Codex.
    public var destination: String? {
        kind == .codex ? "OpenAI" : connection.host
    }

    /// The values of a meeting it sends, in the order they first appear.
    public var sentValues: [PluginValue] {
        guard kind == .codex else {
            return connection.sentValues
        }
        var values: [PluginValue] = []
        for value in PluginTemplate.tokens(in: codex.text).compactMap(PluginValue.init(rawValue:)) where !values.contains(value) {
            values.append(value)
        }
        return values
    }

    /// Asks it for a summary of these values, the way its kind works. A test, with the made-up meeting,
    /// gets less time and doesn't wait for another Codex summary to end.
    public func summarize(secrets: [String: String], values: [PluginValue: String], test: Bool = false) async
        -> Result<String, PluginFailure> {
        switch kind {
        case .api:
            await PluginClient.summarize(connection, secrets: secrets, values: values,
                                         timeout: test ? PluginClient.testTimeout : PluginClient.summaryTimeout)
        case .codex:
            await CodexClient.summarize(codex, values: values, timeout: test ? CodexClient.testTimeout : CodexClient.summaryTimeout,
                                        oneAtATime: !test)
        }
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
