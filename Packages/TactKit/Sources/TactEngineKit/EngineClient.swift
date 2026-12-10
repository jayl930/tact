import Foundation
import os
import Synchronization

/// What the app's queue depends on. Tests inject a fake.
public protocol Engine: Sendable {
    func run(_ job: EngineJob, progress: @escaping @Sendable (EngineProgress) -> Void) async throws -> EngineResult
}

/// Talks to the XPC helper. Jobs are tracked by id: a voice clip or the model install can run while
/// a meeting transcribes, and the helper serialises the heavy work itself.
public final class EngineClient: Engine {
    private struct Pending {
        var continuation: CheckedContinuation<EngineResult, any Error>
        var progress: @Sendable (EngineProgress) -> Void
    }

    private struct State {
        var connection: NSXPCConnection?
        var pending: [UUID: Pending] = [:]
    }

    private let state = Mutex(State())
    private let logger = Logger(subsystem: "Kryptic.Tact", category: "EngineClient")

    public init() {}

    public func run(
        _ job: EngineJob,
        progress: @escaping @Sendable (EngineProgress) -> Void
    ) async throws -> EngineResult {
        let id = job.id
        let data = try EngineCoding.encode(job)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let proxy = state.withLock { state -> (any EngineServiceProtocol)? in
                    state.pending[id] = Pending(continuation: continuation, progress: progress)
                    let connection = state.connection ?? makeConnection()
                    state.connection = connection
                    return connection.remoteObjectProxyWithErrorHandler { [weak self] error in
                        self?.finish(id, .failure(EngineError.failed(error.localizedDescription)))
                    } as? any EngineServiceProtocol
                }
                guard let proxy else {
                    finish(id, .failure(EngineError.failed("Could not reach the transcription engine.")))
                    return
                }
                proxy.run(data) { [weak self] resultData, message in
                    guard let self else {
                        return
                    }
                    if let resultData, let result = try? EngineCoding.decode(EngineResult.self, from: resultData) {
                        finish(id, .success(result))
                    } else if message == EngineError.cancelledReply {
                        finish(id, .failure(EngineError.cancelled))
                    } else if message == EngineError.unreadableReply {
                        finish(id, .failure(EngineError.unreadableAudio))
                    } else {
                        finish(id, .failure(EngineError.failed(message ?? "The engine returned no result.")))
                    }
                }
            }
        } onCancel: {
            cancel(id)
        }
    }

    /// Asks the helper to stop one job; kills the helper if that job is still running two seconds later.
    private func cancel(_ id: UUID) {
        let connection = state.withLock { $0.connection }
        guard let connection else {
            return
        }
        (connection.remoteObjectProxy as? any EngineServiceProtocol)?.cancel(jobID: id.uuidString)
        let pid = connection.processIdentifier
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, state.withLock({ $0.pending[id] != nil }) else {
                return
            }
            logger.warning("Engine did not stop after cancel; terminating pid \(pid)")
            kill(pid, SIGKILL)
        }
    }

    fileprivate func report(_ progress: EngineProgress, jobID: String) {
        guard let id = UUID(uuidString: jobID) else {
            return
        }
        let handler = state.withLock { $0.pending[id]?.progress }
        handler?(progress)
    }

    /// Resumes a waiting job exactly once, whichever path gets here first.
    private func finish(_ id: UUID, _ result: Result<EngineResult, any Error>) {
        let pending = state.withLock { $0.pending.removeValue(forKey: id) }
        pending?.continuation.resume(with: result)
    }

    /// The helper crashed or went away: every job in flight fails.
    private func failAll(_ error: EngineError) {
        let all = state.withLock { state in
            let all = state.pending
            state.pending = [:]
            return all
        }
        for pending in all.values {
            pending.continuation.resume(throwing: error)
        }
    }

    private func makeConnection() -> NSXPCConnection {
        let connection = NSXPCConnection(serviceName: EngineService.name)
        connection.remoteObjectInterface = NSXPCInterface(with: (any EngineServiceProtocol).self)
        connection.exportedInterface = NSXPCInterface(with: (any EngineProgressReceiver).self)
        connection.exportedObject = ProgressSink(client: self)
        connection.interruptionHandler = { [weak self] in
            self?.logger.error("Engine helper interrupted")
            self?.failAll(.crashed)
        }
        connection.invalidationHandler = { [weak self] in
            self?.state.withLock { $0.connection = nil }
            self?.failAll(.crashed)
        }
        connection.resume()
        return connection
    }
}

private final class ProgressSink: NSObject, EngineProgressReceiver, @unchecked Sendable {
    private weak var client: EngineClient?

    init(client: EngineClient) {
        self.client = client
    }

    func progress(jobID: String, stage: String, fraction: Double) {
        guard let stage = EngineProgress.Stage(rawValue: stage) else {
            return
        }
        client?.report(EngineProgress(stage: stage, fraction: fraction), jobID: jobID)
    }
}
