import Foundation
import os
import Testing
@testable import TactAudio

@Suite struct PatienceTests {
    private struct Refused: Error {}

    @Test func givesWhatTheCallGives() async throws {
        let undone = OSAllocatedUnfairLock(initialState: false)
        try await Patience.wait(5) {} late: { undone.withLock { $0 = true } }
        await #expect(throws: Refused.self) {
            try await Patience.wait(5) { throw Refused() } late: { undone.withLock { $0 = true } }
        }
        #expect(!undone.withLock { $0 })
    }

    /// The call doesn't hear that it is cancelled, as one that is stuck in macOS.
    @Test func leavesAStuckCallBehindAndUndoesItWhenItSucceedsLate() async throws {
        let undone = OSAllocatedUnfairLock(initialState: false)
        let (gate, opening) = AsyncStream<Void>.makeStream()
        await #expect(throws: Patience.Lost.self) {
            try await Patience.wait(0.1) {
                for await _ in gate {}
            } late: {
                undone.withLock { $0 = true }
            }
        }
        #expect(!undone.withLock { $0 })
        opening.finish()
        try await waitUntil(undone)
        #expect(undone.withLock { $0 })
    }

    @Test func withoutALimitItWaitsForTheCall() async throws {
        let done = OSAllocatedUnfairLock(initialState: false)
        try await Patience.wait(nil) {
            try await Task.sleep(for: .milliseconds(50))
            done.withLock { $0 = true }
        } late: {}
        #expect(done.withLock { $0 })
    }

    @Test func cancelledItLeavesTheCallBehindToo() async throws {
        let undone = OSAllocatedUnfairLock(initialState: false)
        let (gate, opening) = AsyncStream<Void>.makeStream()
        let (begun, beginning) = AsyncStream<Void>.makeStream()
        let waiting = Task {
            try await Patience.wait(nil) {
                beginning.finish()
                for await _ in gate {}
            } late: {
                undone.withLock { $0 = true }
            }
        }
        for await _ in begun {}
        waiting.cancel()
        await #expect(throws: CancellationError.self) {
            try await waiting.value
        }
        #expect(!undone.withLock { $0 })
        opening.finish()
        try await waitUntil(undone)
        #expect(undone.withLock { $0 })
    }

    @Test func cancelledBeforeItDoesNotMakeTheCall() async {
        let made = OSAllocatedUnfairLock(initialState: false)
        let waiting = Task {
            while !Task.isCancelled {
                await Task.yield()
            }
            try await Patience.wait(nil) { made.withLock { $0 = true } } late: {}
        }
        waiting.cancel()
        await #expect(throws: CancellationError.self) {
            try await waiting.value
        }
        #expect(!made.withLock { $0 })
    }

    /// Answering twice would crash, and not at all would hang.
    @Test func answersOnceWheneverItIsCancelled() async {
        for _ in 0..<1_000 {
            let waiting = Task {
                try await Patience.wait(5) { await Task.yield() } late: {}
            }
            waiting.cancel()
            _ = await waiting.result
        }
    }

    /// A late call is undone in a task of its own.
    private func waitUntil(_ flag: OSAllocatedUnfairLock<Bool>) async throws {
        for _ in 0..<500 where !flag.withLock({ $0 }) {
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
