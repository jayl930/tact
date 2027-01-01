import Foundation

/// What voice typing depends on. Tests inject a fake.
public protocol TypingEngine: Sendable {
    /// Begins listening, in place of a session that is running. The model loads meanwhile.
    func start(_ job: LiveJob)
    /// 16 kHz mono, `start` seconds after the first sample.
    func send(_ samples: [Float], start: Double)
    /// Everything said, once the last of it is transcribed. Throws `EngineError` when it can't be: nothing is
    /// left out without a word. `cancel` ends the wait, with `EngineError.cancelled`.
    func finish() async throws -> [LiveLine]
    func cancel()
    var isRunning: Bool { get }
}

/// Voice typing through the XPC helper: a live session that keeps its lines to the end. It has a connection
/// of its own, so the live text of a recording goes on beside it.
public final class TypingEngineClient: TypingEngine {
    private let live: LiveEngineClient

    public init() {
        live = LiveEngineClient()
    }

    /// See `LiveEngineClient`.
    init(connect: @escaping @Sendable () -> NSXPCConnection) {
        live = LiveEngineClient(connect: connect)
    }

    /// From `start` until `finish` has its answer, or it is over some other way.
    public var isRunning: Bool { live.isRunning }

    public func start(_ job: LiveJob) {
        var job = job
        // A new one each time: another try with the same job isn't taken for the one that went wrong.
        job.id = UUID()
        // Whatever ends it early is told by `finish`.
        live.start(job) { _ in }
    }

    public func send(_ samples: [Float], start: Double) {
        live.send(LiveAudio(track: .mic, start: start, samples: samples)) {}
    }

    public func finish() async throws -> [LiveLine] {
        try await withCheckedThrowingContinuation { continuation in
            live.finish { continuation.resume(with: $0) }
        }
    }

    public func cancel() {
        live.end()
    }
}
