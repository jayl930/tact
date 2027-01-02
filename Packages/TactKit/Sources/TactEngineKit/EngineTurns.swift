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
    }

    private let state = Mutex(State())

    public init() {}

    /// Waits for a turn and runs `work` in it. Blocks the thread; not to be called from inside `work`.
    public func take<Result>(_ kind: Kind, _ work: () throws -> Result) rethrows -> Result {
        begin(kind)
        defer { end() }
        return try work()
    }

    private func begin(_ kind: Kind) {
        let turn = state.withLock { state -> DispatchSemaphore? in
            guard state.isTaken else {
                state.isTaken = true
                return nil
            }
            let turn = DispatchSemaphore(value: 0)
            state.waiting[kind, default: []].append(turn)
            return turn
        }
        turn?.wait()
    }

    /// Hands the turn to the next one. It stays taken meanwhile, so nobody who comes just then gets in between.
    private func end() {
        let next = state.withLock { state -> DispatchSemaphore? in
            for kind in Kind.allCases where state.waiting[kind]?.isEmpty == false {
                return state.waiting[kind]?.removeFirst()
            }
            state.isTaken = false
            return nil
        }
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
