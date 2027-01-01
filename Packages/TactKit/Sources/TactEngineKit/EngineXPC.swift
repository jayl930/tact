import Foundation

public enum EngineService {
    /// Bundle identifier of the XPC helper embedded in Tact.app/Contents/XPCServices.
    public static let name = "Kryptic.Tact.Engine"
}

/// What the helper exports. Jobs travel as JSON-encoded `EngineJob` / `EngineResult`.
@objc public protocol EngineServiceProtocol {
    func run(_ job: Data, reply: @escaping @Sendable (Data?, String?) -> Void)
    func cancel(jobID: String)

    /// Live text of the recording that is running, or a dictation, one session per connection. `job` is a
    /// JSON-encoded `LiveJob`; what comes of it is told through `EngineProgressReceiver.live`.
    func startLive(_ job: Data)
    /// `track` is a `TrackKind`, `samples` are `LiveAudio.data`. Replies once the audio is taken in, which
    /// is how the app knows that the helper keeps up.
    func liveAudio(_ samples: Data, track: String, start: Double, sessionID: String, reply: @escaping @Sendable () -> Void)
    /// The recording is paused: what was said so far on this track is a piece.
    func flushLive(track: String, sessionID: String)
    /// Ends a dictation (`LiveJob.Purpose.typing`): what was said so far is transcribed to the last word.
    /// Replies after that with all of it, a JSON-encoded `[LiveLine]`, or with what went wrong.
    func finishLive(sessionID: String, reply: @escaping @Sendable (Data?, String?) -> Void)
    func endLive(sessionID: String)
}

/// What the app exports back to the helper.
@objc public protocol EngineProgressReceiver: Sendable {
    func progress(jobID: String, stage: String, fraction: Double)
    /// `event` is a JSON-encoded `LiveEvent`.
    func live(_ event: Data, sessionID: String)
}

public enum EngineCoding {
    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        try JSONEncoder().encode(value)
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try JSONDecoder().decode(type, from: data)
    }
}
