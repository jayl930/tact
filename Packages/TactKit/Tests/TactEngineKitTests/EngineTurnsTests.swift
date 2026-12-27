import Foundation
import Synchronization
import Testing
@testable import TactEngineKit

@Suite struct EngineTurnsTests {
    /// What happened, in order, from several threads.
    private final class Log: Sendable {
        private let entries = Mutex<[String]>([])
        func add(_ entry: String) { entries.withLock { $0.append(entry) } }
        var all: [String] { entries.withLock { $0 } }
    }

    private func thread(_ work: @escaping @Sendable () -> Void) -> DispatchSemaphore {
        let done = DispatchSemaphore(value: 0)
        Thread {
            work()
            done.signal()
        }.start()
        return done
    }

    @Test func liveTextGoesBeforeAJobThatWaitedLonger() {
        let turns = EngineTurns()
        let log = Log()
        let holds = DispatchSemaphore(value: 0)
        let letGo = DispatchSemaphore(value: 0)
        let first = thread {
            turns.take(.job) {
                holds.signal()
                letGo.wait()
                log.add("first")
            }
        }
        holds.wait()
        let job = thread { turns.take(.job) { log.add("job") } }
        Thread.sleep(forTimeInterval: 0.1)
        let live = thread { turns.take(.live) { log.add("live") } }
        Thread.sleep(forTimeInterval: 0.1)
        #expect(log.all.isEmpty)
        letGo.signal()
        for done in [first, job, live] {
            done.wait()
        }
        #expect(log.all == ["first", "live", "job"])
    }

    @Test func onlyOneIsInAtATimeAndEveryoneGetsIn() {
        let turns = EngineTurns()
        let inside = Mutex(0)
        let most = Mutex(0)
        let total = Mutex(0)
        DispatchQueue.concurrentPerform(iterations: 8) { number in
            for _ in 0..<200 {
                turns.take(number % 2 == 0 ? .live : .job) {
                    let now = inside.withLock { count in
                        count += 1
                        return count
                    }
                    most.withLock { $0 = max($0, now) }
                    total.withLock { $0 += 1 }
                    inside.withLock { $0 -= 1 }
                }
            }
        }
        #expect(most.withLock { $0 } == 1)
        #expect(total.withLock { $0 } == 1_600)
    }

    @Test func aTurnThatFailsIsOver() {
        let turns = EngineTurns()
        #expect(throws: EngineError.cancelled) {
            try turns.take(.job) { throw EngineError.cancelled }
        }
        #expect(turns.take(.live) { 1 } == 1)
    }

    @Test func aTranscriptIsOnlyDividedWhenItShares() {
        let chunks = Array(0..<19)
        #expect(EngineTurns.parts(of: chunks, shared: false).map(Array.init) == [chunks])
        let parts = EngineTurns.parts(of: chunks, shared: true)
        #expect(parts.map(\.count) == [8, 8, 3])
        #expect(parts.flatMap(Array.init) == chunks)
        #expect(EngineTurns.parts(of: [Int](), shared: true).map(\.count) == [0])
    }
}
