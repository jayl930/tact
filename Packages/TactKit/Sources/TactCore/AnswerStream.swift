import Foundation
import Synchronization

/// Reads an answer line by line while it is written. It may take as long as it needs: only one that falls silent in
/// the middle is given up.
struct AnswerStream: Sendable {
    /// How long nothing may come once the model writes. A server that got stuck in the middle of an answer keeps the
    /// connection open and says nothing of it, so its silence is the only sign there is.
    static let longestPause: TimeInterval = 120

    /// Nothing came for the longest pause.
    struct FellSilent: Error {}

    var pause = AnswerStream.longestPause
    /// Whether a line has some of the text the model was asked for. A sign of life or a thought doesn't count: the
    /// model can still be reading or thinking then, which takes longer than any pause in the middle of writing.
    let isText: @Sendable (Data) -> Bool

    /// The whole answer, once it has ended. `stop` has to end `bytes`: it is called when the answer fell silent.
    func read<Bytes: AsyncSequence>(_ bytes: Bytes, stop: @escaping @Sendable () -> Void) async throws -> Data
        where Bytes.Element == UInt8 {
        let newLine = UInt8(ascii: "\n")
        let silence = Silence(pause)
        var watch: Task<Void, Never>?
        defer { watch?.cancel() }
        var answer = Data()
        var line = Data()
        do {
            for try await byte in bytes {
                line.append(byte)
                guard byte == newLine else {
                    continue
                }
                answer.append(line)
                silence.isBroken()
                if watch == nil, isText(line) {
                    watch = Task {
                        if await silence.lasted() {
                            stop()
                        }
                    }
                }
                line.removeAll(keepingCapacity: true)
            }
        } catch where silence.isOver {
            throw FellSilent()
        }
        guard !silence.isOver else {
            throw FellSilent()
        }
        return answer + line
    }
}

/// The time since something was last heard. It doesn't count while the Mac sleeps.
final class Silence: Sendable {
    private struct State {
        var end: SuspendingClock.Instant
        var isOver = false
    }

    private let limit: Duration
    private let state: Mutex<State>

    init(_ limit: TimeInterval, from now: SuspendingClock.Instant = SuspendingClock().now) {
        self.limit = .seconds(limit)
        state = Mutex(State(end: now.advanced(by: .seconds(limit))))
    }

    /// It lasted for the whole limit.
    var isOver: Bool { state.withLock { $0.isOver } }

    /// Something was heard.
    func isBroken(at now: SuspendingClock.Instant = SuspendingClock().now) {
        let end = now.advanced(by: limit)
        state.withLock { $0.end = end }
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
