import Foundation
import GRDB

/// A connection to something outside Tact that writes a summary of a transcript. Tact has none until
/// the user adds one, and sends nothing to one they didn't add.
public struct Plugin: Codable, Sendable, Identifiable, Hashable, FetchableRecord, PersistableRecord {
    /// How Tact talks to it. Every kind is built into Tact; a plugin is one kind with its settings.
    public enum Kind: String, Codable, Sendable, CaseIterable, DatabaseValueConvertible {
        /// One request to an address the user gives; the summary is in the answer.
        case api
    }

    public var id: UUID
    /// What the user calls it. Tact has no names of services of its own.
    public var name: String
    public var kind: Kind
    public var position: Int

    public init(id: UUID = UUID(), name: String, kind: Kind, position: Int) {
        self.id = id
        self.name = name
        self.kind = kind
        self.position = position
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
