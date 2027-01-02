import Foundation
import Synchronization
import Testing
@testable import TactEngineKit

@Suite(.timeLimit(.minutes(1))) struct EngineTurnsTests {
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

    /// Tells each time someone has begun to wait.
    private func turns(_ inLine: DispatchSemaphore) -> EngineTurns {
        EngineTurns { _ in inLine.signal() }
    }

    @Test func whoIsWaitedForGoesFirstAndWithinAKindWhoCameFirst() {
        let inLine = DispatchSemaphore(value: 0)
        let turns = turns(inLine)
        let log = Log()
        let arrivals: [(String, EngineTurns.Kind)] = [
            ("job 1", .job), ("captions 1", .captions), ("captions 2", .captions), ("job 2", .job),
            ("typing 1", .typing), ("captions 3", .captions), ("typing 2", .typing),
        ]
        var waiting: [DispatchSemaphore] = []
        turns.take(.job) {
            for (name, kind) in arrivals {
                waiting.append(thread { turns.take(kind) { log.add(name) } })
                inLine.wait()
            }
            log.add("first")
        }
        for done in waiting {
            done.wait()
        }
        let expected: [String] = [
            "first", "typing 1", "typing 2", "captions 1", "captions 2", "captions 3", "job 1", "job 2",
        ]
        #expect(log.all == expected)
    }

    /// A transcript asks for its next turn the moment one is over.
    @Test func aTranscriptLetsInWhoCameDuringItsTurn() {
        let inLine = DispatchSemaphore(value: 0)
        let turns = turns(inLine)
        let log = Log()
        var other: DispatchSemaphore?
        turns.take(.job) {
            other = thread { turns.take(.job) { log.add("other") } }
            inLine.wait()
            log.add("part 1")
        }
        turns.take(.job) { log.add("part 2") }
        other?.wait()
        let expected: [String] = ["part 1", "other", "part 2"]
        #expect(log.all == expected)
    }

    // MARK: Pieces that are still to come

    /// One thread does all pieces of a session, so between two of them nobody waits for the next.
    @Test(arguments: [EngineTurns.Kind.typing, .captions])
    func allQueuedPiecesGoBeforeATranscript(kind: EngineTurns.Kind) {
        let inLine = DispatchSemaphore(value: 0)
        let turns = turns(inLine)
        let log = Log()
        turns.expectPiece(kind)
        turns.expectPiece(kind)
        var job: DispatchSemaphore?
        turns.take(kind) {
            job = thread { turns.take(.job) { log.add("job") } }
            inLine.wait()
            log.add("piece 1")
        }
        // Tried again in another language: still the same piece.
        turns.take(kind) { log.add("piece 1 again") }
        turns.pieceIsOver(kind)
        turns.take(kind) { log.add("piece 2") }
        turns.pieceIsOver(kind)
        job?.wait()
        let expected: [String] = ["piece 1", "piece 1 again", "piece 2", "job"]
        #expect(log.all == expected)
    }

    /// Its session was stopped: the turn that was free for it goes on.
    @Test func aPieceThatNeverAsksHoldsNobodyUp() {
        let inLine = DispatchSemaphore(value: 0)
        let turns = turns(inLine)
        let log = Log()
        turns.expectPiece(.captions)
        turns.expectPiece(.captions)
        let jobs = (1...2).map { _ -> DispatchSemaphore in
            let done = thread { turns.take(.job) { log.add("job") } }
            // Nobody has the turn, and it waits all the same.
            inLine.wait()
            return done
        }
        turns.pieceIsOver(.captions)
        #expect(log.all.isEmpty)
        log.add("stopped")
        turns.pieceIsOver(.captions)
        for done in jobs {
            done.wait()
        }
        let expected: [String] = ["stopped", "job", "job"]
        #expect(log.all == expected)
        // More often than it was told to come changes nothing.
        turns.pieceIsOver(.captions)
        #expect(turns.take(.job) { 1 } == 1)
    }

    @Test func aDictationGoesBeforeCaptionsThatAreToCome() {
        let inLine = DispatchSemaphore(value: 0)
        let turns = turns(inLine)
        let log = Log()
        turns.expectPiece(.captions)
        // It need not wait for them.
        turns.take(.typing) { log.add("typing 1") }
        turns.expectPiece(.typing)
        let captions = thread { turns.take(.captions) { log.add("captions") } }
        inLine.wait()
        let job = thread { turns.take(.job) { log.add("job") } }
        inLine.wait()
        turns.take(.typing) { log.add("typing 2") }
        turns.pieceIsOver(.typing)
        captions.wait()
        log.add("captions over")
        turns.pieceIsOver(.captions)
        job.wait()
        let expected: [String] = ["typing 1", "typing 2", "captions", "captions over", "job"]
        #expect(log.all == expected)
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
        let sizes: [Int] = parts.map(\.count)
        #expect(sizes == [8, 8, 3])
        let together: [Int] = parts.flatMap { $0 }
        #expect(together == chunks)
        let whole: [ArraySlice<Int>] = EngineTurns.parts(of: Array(0..<8))
        #expect(whole.count == 1)
        let none: [Int] = []
        #expect(EngineTurns.parts(of: none).isEmpty)
    }
}
