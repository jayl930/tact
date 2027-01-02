import Foundation
import Synchronization

/// What is told of a dictation while it is heard.
public enum TypingEvent: Equatable, Sendable {
    /// Somebody began to talk, or nobody does any more. At first nobody does.
    case speaking(Bool)
    /// It ended by itself, and nothing is told after this. `finish` throws the same.
    case ended(EngineError)
}

/// What voice typing depends on. Tests inject a fake.
public protocol TypingEngine: Sendable {
    /// Begins listening, in place of a session that is running. The model loads meanwhile. `onEvent` is called in
    /// order, from any thread. The id of the job names the session, so it has to be a new one each time: another try
    /// isn't taken for the one that went wrong. Nothing is told any more after `cancel` or the answer of `finish`.
    func start(_ job: LiveJob, onEvent: @escaping @Sendable (TypingEvent) -> Void)
    /// 16 kHz mono, `start` seconds after the first sample.
    func send(_ samples: [Float], start: Double)
    /// Everything said in this session, once the last of it is transcribed. Throws `EngineError` when it can't be:
    /// nothing is left out without a word. `cancel` ends the wait, with `EngineError.cancelled`, which is also thrown
    /// when another session has begun since: that one goes on.
    func finish(_ session: UUID) async throws -> [LiveLine]
    func cancel()
    var isRunning: Bool { get }
}

/// Voice typing through the XPC helper: a live session that keeps its lines to the end. It has a connection
/// of its own, so the live text of a recording goes on beside it.
public final class TypingEngineClient: TypingEngine {
    private let live: LiveEngineClient
    /// The id of the last session that began.
    private let latest = Mutex<UUID?>(nil)

    public init() {
        live = LiveEngineClient()
    }

    /// See `LiveEngineClient`.
    init(connect: @escaping @Sendable () -> NSXPCConnection) {
        live = LiveEngineClient(connect: connect)
    }

    /// From `start` until `finish` has its answer, or it is over some other way.
    public var isRunning: Bool { live.isRunning }

    /// Whether a dictation can be why the helper crashed just now.
    public var explainsCrash: Bool { live.explainsCrash }

    public func start(_ job: LiveJob, onEvent: @escaping @Sendable (TypingEvent) -> Void) {
        // Before it begins: a late `finish` of the one before finds itself out of date, or has had its answer.
        latest.withLock { $0 = job.id }
        live.start(job) { event in
            switch event {
            case .speaking(_, let isSpeaking): onEvent(.speaking(isSpeaking))
            case .failed(let reason): onEvent(.ended(.failed(reason)))
            case .crashed: onEvent(.ended(.crashed))
            // For captions: a dictation's text comes with `finish`.
            case .ready, .coming, .line, .speaker, .person: break
            }
        }
    }

    public func send(_ samples: [Float], start: Double) {
        live.send(LiveAudio(track: .mic, start: start, samples: samples)) {}
    }

    public func finish(_ session: UUID) async throws -> [LiveLine] {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[LiveLine], any Error>) in
            let isLatest = latest.withLock { latest -> Bool in
                guard latest == session else {
                    return false
                }
                // In here: no other one can begin between the question and this.
                live.finish { continuation.resume(with: $0) }
                return true
            }
            if !isLatest {
                continuation.resume(throwing: EngineError.cancelled)
            }
        }
    }

    public func cancel() {
        live.end()
    }
}
