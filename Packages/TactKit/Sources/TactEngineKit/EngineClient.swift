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
        /// Cancelled jobs the helper hasn't let go of yet.
        var stopping: Set<UUID> = []
    }

    /// How long the helper has to let go of a cancelled job, in seconds.
    private static let stopWait = 15.0

    private let state = Mutex(State())
    private let isLive: @Sendable () -> Bool
    private let logger = Logger(subsystem: "Kryptic.Tact", category: "EngineClient")

    /// `isLive` says whether a recording has live text now, which the same helper makes.
    public init(isLive: @escaping @Sendable () -> Bool = { false }) {
        self.isLive = isLive
    }

    public func run(
        _ job: EngineJob,
        progress: @escaping @Sendable (EngineProgress) -> Void
    ) async throws -> EngineResult {
        let begun = Mutex(false)
        do {
            return try await send(job) { update in
                begun.withLock { $0 = true }
                progress(update)
            }
        } catch EngineError.crashed where !begun.withLock({ $0 }) && !Task.isCancelled {
            // It went away before it began, most likely quitting for being idle as the job arrived.
            return try await send(job, progress: progress)
        }
    }

    private func send(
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
                        let gone = (error as NSError).domain == NSCocoaErrorDomain
                            && (NSXPCConnectionErrorMinimum...NSXPCConnectionErrorMaximum).contains((error as NSError).code)
                        self?.finish(id, .failure(gone ? EngineError.crashed : .failed(error.localizedDescription)))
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
                    state.withLock { _ = $0.stopping.remove(id) }
                    if let resultData, let result = try? EngineCoding.decode(EngineResult.self, from: resultData) {
                        finish(id, .success(result))
                    } else {
                        finish(id, .failure(EngineError(reply: message)))
                    }
                }
                // Cancelled before the job was registered: `onCancel` had nothing to stop then.
                if Task.isCancelled {
                    cancel(id)
                }
            }
        } onCancel: {
            cancel(id)
        }
    }

    /// Ends one job here at once and asks the helper to stop it. Loading a model can't be
    /// interrupted, so the helper may need a moment; one that is stuck for good is ended.
    private func cancel(_ id: UUID) {
        let connection = state.withLock { state -> NSXPCConnection? in
            guard state.pending[id] != nil else {
                return nil
            }
            state.stopping.insert(id)
            return state.connection
        }
        guard let connection else {
            return
        }
        (connection.remoteObjectProxy as? any EngineServiceProtocol)?.cancel(jobID: id.uuidString)
        finish(id, .failure(EngineError.cancelled))
        endStuckHelper(stillRunning: id, after: Self.stopWait)
    }

    private func endStuckHelper(stillRunning id: UUID, after seconds: Double) {
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { [weak self] in
            self?.endStuckHelper(stillRunning: id)
        }
    }

    /// Only when no other job needs the helper. Live text would end with it, so that comes first: it is
    /// looked at again later.
    private func endStuckHelper(stillRunning id: UUID) {
        guard !isLive() else {
            if state.withLock({ $0.stopping.contains(id) }) {
                endStuckHelper(stillRunning: id, after: Self.stopWait)
            }
            return
        }
        state.withLock { state in
            // The pid is 0 until the helper has answered once, and kill(0) would end Tact itself.
            guard state.stopping.remove(id) != nil, state.pending.isEmpty,
                  let pid = state.connection?.processIdentifier, pid > 0 else {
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
            state.stopping = []
            return all
        }
        for pending in all.values {
            pending.continuation.resume(throwing: error)
        }
    }

    /// The helper's process is gone. It leaves by itself when it has had nothing to do for a while, and that is no
    /// error; with work in flight it crashed.
    private func helperLeft() {
        if state.withLock({ $0.pending.isEmpty }) {
            logger.info("Engine helper left with nothing to do")
        } else {
            logger.error("Engine helper interrupted")
        }
        failAll(.crashed)
    }

    private func makeConnection() -> NSXPCConnection {
        let connection = NSXPCConnection(serviceName: EngineService.name)
        connection.remoteObjectInterface = NSXPCInterface(with: (any EngineServiceProtocol).self)
        connection.exportedInterface = NSXPCInterface(with: (any EngineProgressReceiver).self)
        connection.exportedObject = ProgressSink(client: self)
        connection.interruptionHandler = { [weak self] in
            self?.helperLeft()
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

    /// Live text has a connection of its own, see `LiveEngineClient`.
    func live(_ event: Data, sessionID: String) {}
}
