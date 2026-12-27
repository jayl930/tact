import Foundation

/// Who uses the model next. It does one thing at a time: a piece of live text, which someone waits for,
/// goes before the next part of a transcript, and what has begun is never interrupted.
public final class EngineTurns: @unchecked Sendable {
    public enum Kind: Sendable {
        case live
        case job
    }

    /// Chunks of a transcript per turn: as many as the engine decodes together, so taking turns costs a
    /// transcript next to nothing.
    public static let chunksPerTurn = 8

    private let condition = NSCondition()
    private var isTaken = false
    private var liveWaiting = 0

    public init() {}

    /// Waits for a turn and runs `work` in it. Blocks the thread; not to be called from inside `work`.
    public func take<Result>(_ kind: Kind, _ work: () throws -> Result) rethrows -> Result {
        begin(kind)
        defer { end() }
        return try work()
    }

    private func begin(_ kind: Kind) {
        condition.lock()
        defer { condition.unlock() }
        switch kind {
        case .live:
            liveWaiting += 1
            while isTaken {
                condition.wait()
            }
            liveWaiting -= 1
        case .job:
            while isTaken || liveWaiting > 0 {
                condition.wait()
            }
        }
        isTaken = true
    }

    private func end() {
        condition.lock()
        isTaken = false
        // All of them: one alone could be a job that has to let live text go first.
        condition.broadcast()
        condition.unlock()
    }

    /// The parts a transcript is made in: all chunks at once, unless live text may want turns in between.
    public static func parts<Chunk>(of chunks: [Chunk], shared: Bool) -> [ArraySlice<Chunk>] {
        guard shared, !chunks.isEmpty else {
            return [chunks[...]]
        }
        return stride(from: 0, to: chunks.count, by: chunksPerTurn).map {
            chunks[$0..<min($0 + chunksPerTurn, chunks.count)]
        }
    }
}
