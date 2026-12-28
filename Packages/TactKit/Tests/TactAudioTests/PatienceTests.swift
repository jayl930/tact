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
        for _ in 0..<500 where !undone.withLock({ $0 }) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(undone.withLock { $0 })
    }
}
