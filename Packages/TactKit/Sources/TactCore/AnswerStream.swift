import Foundation
import Synchronization

/// What a line of an answer that comes while it is written says of how far the model is.
enum AnswerLine: Sendable {
    /// Only that the connection is open, or nothing Tact knows. A server can say that forever over a model that hangs.
    case nothing
    /// The model works, but not yet on what it was asked for: it thinks.
    case thought
    /// Some of the text the model was asked for.
    case text
    /// The last there is: the service's own word that the answer is over, or what went wrong.
    case end
}

/// Reads an answer line by line while it is written. It may take as long as it needs, if only the model gets on with it.
struct AnswerStream: Sendable {
    /// How long a model may get no further once it writes. It bounds a server that got stuck in the middle of an answer:
    /// that keeps the connection open and says nothing of it, or goes on saying that it is there. A model that writes has
    /// the next words within seconds, also on a slow Mac.
    static let longestPause: TimeInterval = 120

    /// The model got no further for too long.
    struct FellSilent: Error {
        /// It had begun to write.
        let isHalfway: Bool
    }

    var pause = AnswerStream.longestPause
    let line: @Sendable (Data) -> AnswerLine

    /// The whole answer, up to its last event: a server can leave the connection open after it. `silence` is how long the
    /// model may take to get to its first thought or text, and from one to the next until it writes. `stop` has to end
    /// `bytes`: it is called when that took too long.
    func read<Bytes: AsyncSequence>(_ bytes: Bytes, silence: Silence, stop: @escaping @Sendable () -> Void) async throws -> Data
        where Bytes.Element == UInt8 {
        let newLine = UInt8(ascii: "\n")
        var watch = Self.watch(silence, stop)
        defer { watch.cancel() }
        var writes = false
        var answer = Data()
        var start = answer.startIndex
        do {
            for try await byte in bytes {
                answer.append(byte)
                guard byte == newLine else {
                    continue
                }
                let said = line(Data(answer[start...]))
                start = answer.endIndex
                switch said {
                case .nothing:
                    break
                case .thought:
                    silence.isBroken()
                case .text where writes:
                    silence.isBroken()
                case .text:
                    writes = true
                    silence.isBroken(for: pause)
                    // The first one waits for an end that may be much later than the new one.
                    watch.cancel()
                    watch = Self.watch(silence, stop)
                case .end:
                    return answer
                }
            }
        } catch where silence.isOver {
            throw FellSilent(isHalfway: writes)
        }
        guard !silence.isOver else {
            throw FellSilent(isHalfway: writes)
        }
        return answer
    }

    private static func watch(_ silence: Silence, _ stop: @escaping @Sendable () -> Void) -> Task<Void, Never> {
        Task {
            if await silence.lasted() {
                stop()
            }
        }
    }
}

/// The time since a model last got any further. It doesn't count while the Mac sleeps.
final class Silence: Sendable {
    private struct State {
        var limit: Duration
        var end: SuspendingClock.Instant
        var isOver = false
    }

    private let state: Mutex<State>

    init(_ limit: TimeInterval, from now: SuspendingClock.Instant = SuspendingClock().now) {
        let limit = Duration.seconds(limit)
        state = Mutex(State(limit: limit, end: now.advanced(by: limit)))
    }

    /// It lasted for the whole limit.
    var isOver: Bool { state.withLock { $0.isOver } }

    /// The model got further. The next silence may last as long as this one, or for another `limit`.
    func isBroken(for limit: TimeInterval? = nil, at now: SuspendingClock.Instant = SuspendingClock().now) {
        state.withLock { state in
            if let limit {
                state.limit = .seconds(limit)
            }
            state.end = now.advanced(by: state.limit)
        }
    }

    /// Waits until it has lasted for the whole limit. False when nobody listens any more.
    func lasted() async -> Bool {
        while let end = nextEnd() {
            do {
                try await Task.sleep(until: end, clock: SuspendingClock())
            } catch {
                return false
            }
        }
        return true
    }

    /// When it will have lasted long enough, as things are now; nil when it has.
    func nextEnd(at now: SuspendingClock.Instant = SuspendingClock().now) -> SuspendingClock.Instant? {
        state.withLock { state in
            guard state.end <= now else {
                return state.end
            }
            state.isOver = true
            return nil
        }
    }
}
