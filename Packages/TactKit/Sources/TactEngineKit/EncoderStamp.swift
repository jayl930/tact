import Foundation

/// What macOS prepared the Neural Engine models for. It does so again, for about a minute, when any of
/// these changes, so Tact prepares them itself then and meetings use the GPU until that is done.
public struct EncoderStamp: Codable, Sendable, Equatable {
    /// The helper's build: its version and the date of its program file.
    public var engine: String
    /// The macOS build.
    public var system: String
    public var directory: String
    /// The checksum of the installed encoder.
    public var encoder: String

    public init(engine: String, system: String, directory: String, encoder: String) {
        self.engine = engine
        self.system = system
        self.directory = directory
        self.encoder = encoder
    }

    /// Read from what was stored after the last time; anything unreadable counts as never prepared.
    public init?(stored: Data?) {
        guard let stored, let stamp = try? JSONDecoder().decode(Self.self, from: stored) else {
            return nil
        }
        self = stamp
    }

    public var stored: Data? { try? JSONEncoder().encode(self) }
}
