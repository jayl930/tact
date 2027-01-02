import Foundation
import Synchronization

/// Who uses the model next. It does one thing at a time: a dictation, which someone waits for, goes before
/// captions, and those before the next part of a transcript. Within a kind it goes by who came first, and what
/// has begun is never interrupted.
public final class EngineTurns: Sendable {
    /// The most urgent first.
    public enum Kind: Sendable, CaseIterable {
        case typing
        case captions
        case job
    }

    /// Chunks of a transcript per turn: as many as the engine decodes together, so taking turns costs a
    /// transcript next to nothing.
    public static let chunksPerTurn = 8

    private struct State {
        var isTaken = false
        /// Each waits for its own signal, in the order they came.
        var waiting: [Kind: [DispatchSemaphore]] = [:]
        /// Pieces that are to come, see `expectPiece`.
        var expected: [Kind: Int] = [:]

        /// Whether the turn is free for this kind: nobody has it, and nothing more urgent is to come.
        func isFree(for kind: Kind) -> Bool {
            guard !isTaken else {
                return false
            }
            let moreUrgent = Kind.allCases.prefix { $0 != kind }
            return !moreUrgent.contains { expects($0) }
        }

        /// Gives the turn to the most urgent one who waits. Nobody gets it while a piece at least as urgent is
        /// to come: the turn is free for that one then.
        mutating func passOn() -> DispatchSemaphore? {
            isTaken = false
            for kind in Kind.allCases {
                if var line = waiting[kind], !line.isEmpty {
                    let next = line.removeFirst()
                    waiting[kind] = line
                    // It stays taken meanwhile, so nobody who comes just then gets in between.
                    isTaken = true
                    return next
                }
                if expects(kind) {
                    return nil
                }
            }
            return nil
        }

        func expects(_ kind: Kind) -> Bool { expected[kind, default: 0] > 0 }
    }

    private let state = Mutex(State())
    private let onWait: @Sendable (Kind) -> Void

    public init() {
        onWait = { _ in }
    }

    /// `onWait` is called when someone has begun to wait, for tests to know the order.
    init(onWait: @escaping @Sendable (Kind) -> Void) {
        self.onWait = onWait
    }

    /// Waits for a turn and runs `work` in it. Blocks the thread; not to be called from inside `work`.
    public func take<Result>(_ kind: Kind, _ work: () throws -> Result) rethrows -> Result {
        begin(kind)
        defer { end() }
        return try work()
    }

    /// A piece of this kind is queued somewhere and will ask for a turn soon. Until `pieceIsOver` nothing less urgent
    /// begins: one thread does all pieces of a session, so between two of them it isn't waiting here yet.
    public func expectPiece(_ kind: Kind) {
        state.withLock { $0.expected[kind, default: 0] += 1 }
    }

    /// Once for each `expectPiece`, however the piece went: transcribed, left out, or never begun because its session
    /// was stopped. After the last one the turn goes on to whoever waits.
    public func pieceIsOver(_ kind: Kind) {
        let next = state.withLock { state -> DispatchSemaphore? in
            let left = max(0, state.expected[kind, default: 0] - 1)
            state.expected[kind] = left
            return left == 0 && !state.isTaken ? state.passOn() : nil
        }
        next?.signal()
    }

    private func begin(_ kind: Kind) {
        let turn = state.withLock { state -> DispatchSemaphore? in
            if state.isFree(for: kind) {
                state.isTaken = true
                return nil
            }
            let turn = DispatchSemaphore(value: 0)
            state.waiting[kind, default: []].append(turn)
            return turn
        }
        guard let turn else {
            return
        }
        onWait(kind)
        turn.wait()
    }

    private func end() {
        let next = state.withLock { $0.passOn() }
        next?.signal()
    }

    /// The parts a transcript is made in, a turn each: dictations and captions can begin at any moment, and get
    /// theirs in between.
    public static func parts<Chunk>(of chunks: [Chunk]) -> [ArraySlice<Chunk>] {
        stride(from: 0, to: chunks.count, by: chunksPerTurn).map {
            chunks[$0..<min($0 + chunksPerTurn, chunks.count)]
        }
    }
}
