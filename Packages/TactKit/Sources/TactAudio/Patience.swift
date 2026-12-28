import Foundation
import os

/// Waits for a call that may never return.
enum Patience {
    struct Lost: LocalizedError {
        var errorDescription: String? { "It took too long." }
    }

    /// Runs `work` and waits for it, but no longer than `seconds`: then it throws `Lost` and leaves the call
    /// behind, since one that is stuck can't be cancelled. If that succeeds after all, `late` undoes it.
    static func wait(
        _ seconds: Double,
        for work: @escaping @Sendable () async throws -> Void,
        late: @escaping @Sendable () async -> Void
    ) async throws {
        let waiting = OSAllocatedUnfairLock<CheckedContinuation<Void, any Error>?>(initialState: nil)
        /// Whoever takes it resumes it, so that happens once.
        @Sendable func take() -> CheckedContinuation<Void, any Error>? {
            waiting.withLock { waiting in
                defer { waiting = nil }
                return waiting
            }
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            waiting.withLock { $0 = continuation }
            let timer = Task {
                try await Task.sleep(for: .seconds(seconds))
                take()?.resume(throwing: Lost())
            }
            Task {
                do {
                    try await work()
                    timer.cancel()
                    if let inTime = take() {
                        inTime.resume()
                    } else {
                        await late()
                    }
                } catch {
                    timer.cancel()
                    take()?.resume(throwing: error)
                }
            }
        }
    }
}
