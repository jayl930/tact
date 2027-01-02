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

    @Test func whoIsWaitedForGoesFirstAndWithinAKindWhoCameFirst() {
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
        let arrivals: [(String, EngineTurns.Kind)] = [
            ("job 1", .job), ("captions 1", .captions), ("captions 2", .captions), ("job 2", .job),
            ("typing 1", .typing), ("captions 3", .captions), ("typing 2", .typing),
        ]
        let waiting = arrivals.map { name, kind in
            let done = thread { turns.take(kind) { log.add(name) } }
            // Nothing tells when a thread has begun to wait.
            Thread.sleep(forTimeInterval: 0.1)
            return done
        }
        #expect(log.all.isEmpty)
        letGo.signal()
        for done in [first] + waiting {
            done.wait()
        }
        #expect(log.all == ["first", "typing 1", "typing 2", "captions 1", "captions 2", "captions 3", "job 1", "job 2"])
    }

    /// A transcript asks for its next turn the moment one is over.
    @Test func aTranscriptLetsInWhoCameDuringItsTurn() {
        let turns = EngineTurns()
        let log = Log()
        let holds = DispatchSemaphore(value: 0)
        let letGo = DispatchSemaphore(value: 0)
        let transcript = thread {
            turns.take(.job) {
                holds.signal()
                letGo.wait()
                log.add("part 1")
            }
            turns.take(.job) { log.add("part 2") }
        }
        holds.wait()
        let other = thread { turns.take(.job) { log.add("other") } }
        Thread.sleep(forTimeInterval: 0.1)
        letGo.signal()
        for done in [transcript, other] {
            done.wait()
        }
        #expect(log.all == ["part 1", "other", "part 2"])
    }

    @Test func onlyOneIsInAtATimeAndEveryoneGetsIn() {
        let turns = EngineTurns()
        let inside = Mutex(0)
        let most = Mutex(0)
        let total = Mutex(0)
        let kinds = EngineTurns.Kind.allCases
        DispatchQueue.concurrentPerform(iterations: 8) { number in
            for _ in 0..<200 {
                turns.take(kinds[number % kinds.count]) {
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
        #expect(turns.take(.captions) { 1 } == 1)
    }

    @Test func aTranscriptIsAlwaysDivided() {
        let chunks = Array(0..<19)
        let parts = EngineTurns.parts(of: chunks)
        #expect(parts.map(\.count) == [8, 8, 3])
        #expect(parts.flatMap(Array.init) == chunks)
        #expect(EngineTurns.parts(of: Array(0..<8)).map(\.count) == [8])
        #expect(EngineTurns.parts(of: [Int]()).isEmpty)
    }
}
