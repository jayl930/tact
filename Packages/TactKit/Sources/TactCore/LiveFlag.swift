import Foundation
import Observation
import Synchronization

/// A yes or no that tells when it changes: whoever needs the other answer waits for it instead of asking again and again.
public final class LiveFlag: Sendable {
    private struct Waiter {
        let wanted: Bool
        let continuation: CheckedContinuation<Void, Never>
    }

    private struct State {
        var isOn: Bool
        var waiting: [UUID: Waiter] = [:]
    }

    private let state: Mutex<State>

    public init(_ isOn: Bool) {
        state = Mutex(State(isOn: isOn))
    }

    /// Follows what `read` says, for as long as someone holds the flag. All that `read` goes by has to be observable.
    @MainActor
    public convenience init(following read: @escaping @MainActor () -> Bool) {
        self.init(true)
        follow(read)
    }

    /// Looks once more at the next change, and no more once the flag is gone.
    @MainActor
    private func follow(_ read: @escaping @MainActor () -> Bool) {
        let isOn = withObservationTracking { read() } onChange: { [weak self] in
            // Told just before it changes, and on whatever thread changes it.
            Task { @MainActor [weak self] in self?.follow(read) }
        }
        set(isOn)
    }

    public var isOn: Bool { state.withLock { $0.isOn } }

    /// Lets everyone go on who waits for this answer.
    public func set(_ isOn: Bool) {
        let met = state.withLock { state in
            state.isOn = isOn
            let met = state.waiting.filter { $0.value.wanted == isOn }
            for id in met.keys {
                state.waiting[id] = nil
            }
            return met.values.map(\.continuation)
        }
        met.forEach { $0.resume() }
    }

    /// Returns once the flag is `wanted`, also when that is over again at once, or as soon as the task is cancelled.
    public func wait(for wanted: Bool) async {
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let waits = state.withLock { state in
                    // Cancelled before it was in here, `leave` finds nobody.
                    guard state.isOn != wanted, !Task.isCancelled else {
                        return false
                    }
                    state.waiting[id] = Waiter(wanted: wanted, continuation: continuation)
                    return true
                }
                if !waits {
                    continuation.resume()
                }
            }
        } onCancel: {
            leave(id)
        }
    }

    private func leave(_ id: UUID) {
        let waiter = state.withLock { $0.waiting.removeValue(forKey: id) }
        waiter?.continuation.resume()
    }
}
