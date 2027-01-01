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

    @Test func waitsForACallThatTakesAMoment() async throws {
        let done = OSAllocatedUnfairLock(initialState: false)
        try await Patience.wait(5) {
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
            try await Patience.wait(60) {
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
            try await Patience.wait(60) { made.withLock { $0 = true } } late: {}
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

    @Test func oneCallAtATime() {
        var turn = Patience.Turn()
        let taken = [100.0, 101, 160].map { turn.take(at: $0) }
        #expect(taken == [true, false, false])
        turn.giveBack(takenAt: 100)
        let next = turn.take(at: 161)
        #expect(next)
    }

    /// The service is stuck: a call goes to it once a minute, whatever becomes of the ones before.
    @Test func aCallThatIsStuckIsGivenUpAfterAMinute() {
        var turn = Patience.Turn()
        let taken = [100.0, 161].map { turn.take(at: $0) }
        #expect(taken == [true, true])
        // The first one answers after all, and the second is still on its way.
        turn.giveBack(takenAt: 100)
        let whileTheSecondIsOut = turn.take(at: 170)
        #expect(!whileTheSecondIsOut)
        turn.giveBack(takenAt: 161)
        let next = turn.take(at: 171)
        #expect(next)
    }

    /// A late call is undone in a task of its own.
    private func waitUntil(_ flag: OSAllocatedUnfairLock<Bool>) async throws {
        for _ in 0..<500 where !flag.withLock({ $0 }) {
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
