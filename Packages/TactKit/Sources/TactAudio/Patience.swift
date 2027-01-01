import Foundation
import os

/// Waits for a call that may never return.
enum Patience {
    struct Lost: LocalizedError {
        var errorDescription: String? { "It took too long." }
    }

    /// Runs `work` and waits for it, but no longer than `seconds`: then it throws `Lost` and leaves the call
    /// behind, since one that is stuck can't be cancelled. If that succeeds after all, `late` runs, to undo it
    /// if need be. Cancelled, it does the same at once, with a `CancellationError`.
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
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                waiting.withLock { $0 = continuation }
                // Cancelled before that, `onCancel` had nothing to take. Then the call isn't even made.
                guard !Task.isCancelled else {
                    take()?.resume(throwing: CancellationError())
                    return
                }
                let timer: Task<Void, any Error> = Task {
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
        } onCancel: {
            take()?.resume(throwing: CancellationError())
        }
    }

    /// Lets one call at a time go to a service that may never answer. One that is on its way for longer than
    /// `limit` is stuck, and another may be tried: so they don't pile up with every try.
    struct Turn: Sendable {
        /// In seconds.
        static let limit = 60.0

        /// When the call that is on its way began; nil when none is.
        private var takenAt: Double?

        /// False while another call has the turn. `giveBack` ends it, with the same time.
        mutating func take(at now: Double) -> Bool {
            if let takenAt, now - takenAt <= Self.limit {
                return false
            }
            takenAt = now
            return true
        }

        /// One that was stuck and ends after all leaves the turn of the one after it alone.
        mutating func giveBack(takenAt time: Double) {
            if takenAt == time {
                takenAt = nil
            }
        }
    }
}
