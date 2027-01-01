import Dispatch
import Synchronization
import TactAudio
import TactCore
import TactEngineKit

/// One dictation, from the press of the key until its text is in.
@MainActor
final class Dictation {
    let speech: HeardSpeech
    let begunAt = HostClock.now
    /// What it is heard with; nil when something is missing for that.
    var job: LiveJob?
    /// Why nothing will come of it.
    var problem: TypingPill.Note?
    /// Listening or locked, once the key was held for long enough to show it.
    var stage: TypingPill.Stage?
    /// The loudest level so far.
    var loudest: Float = 0
    /// How long it listened, in seconds.
    var length = 0.0
    /// Hears the end of the last word. `speech` is complete after it.
    var ending: Task<Void, Never>?

    init(engine: any TypingEngine) {
        speech = HeardSpeech(engine: engine)
    }
}

/// The microphone, for one dictation after another. Starting and stopping it takes up to a third of a second, and
/// neither the key nor the pill may wait for that, so it is done on a queue, in the order it was asked for.
final class DictationMicrophone: @unchecked Sendable {
    private let queue = DispatchQueue(label: "Kryptic.Tact.typing", qos: .userInteractive)
    private let microphone = TypingMicrophone()
    /// What it runs for. Only touched on `queue`.
    private var speech: HeardSpeech?

    /// Ends the one before, which gets all that was heard until then.
    func start(
        for speech: HeardSpeech, microphoneID: String?,
        onLevels: @escaping @Sendable ([Float]) -> Void, onFailure: @escaping @Sendable (String) -> Void
    ) {
        queue.async { [self] in
            // Let go, or a shortcut, before it was its turn.
            guard !speech.isClosed else {
                return
            }
            self.speech = speech
            do {
                try microphone.start(microphoneID: microphoneID, onAudio: { samples, _ in speech.add(samples) }, onLevels: onLevels)
            } catch {
                onFailure(error.localizedDescription)
            }
        }
    }

    /// Returns once `speech` has all that was heard. If the microphone runs for another one by now, it goes on.
    func stop(for speech: HeardSpeech) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                if speech === self.speech {
                    microphone.stop()
                    self.speech = nil
                }
                continuation.resume()
            }
        }
    }
}

/// What was heard in one dictation. It goes straight from the microphone's thread to the engine, and is kept
/// for another try. The engine listens to one dictation at a time, so once this is closed nothing late may
/// reach it: it would end up in the next one.
final class HeardSpeech: Sendable {
    private struct State {
        var samples: [Float] = []
        /// The engine has begun, so what comes goes there at once.
        var isSending = false
        var isClosed = false
    }

    private static let sampleRate = 16_000
    /// Samples sent at once when there are many: a second.
    private static let batch = 16_000

    private let engine: any TypingEngine
    private let state = Mutex(State())

    init(engine: any TypingEngine) {
        self.engine = engine
    }

    var isClosed: Bool { state.withLock { $0.isClosed } }
    var isEmpty: Bool { state.withLock { $0.samples.isEmpty } }

    func add(_ samples: [Float]) {
        state.withLock { state in
            guard !state.isClosed else {
                return
            }
            let first = state.samples.count
            state.samples += samples
            if state.isSending {
                send(samples[...], first: first)
            }
        }
    }

    /// The engine has just begun: it gets all there is, and from now on whatever comes.
    func sendToEngine() {
        state.withLock { state in
            state.isSending = true
            for first in stride(from: 0, to: state.samples.count, by: Self.batch) {
                send(state.samples[first..<min(first + Self.batch, state.samples.count)], first: first)
            }
        }
    }

    /// Nothing is added after this returns.
    func close() {
        state.withLock { $0.isClosed = true }
    }

    private func send(_ samples: ArraySlice<Float>, first: Int) {
        engine.send(Array(samples), start: Double(first) / Double(Self.sampleRate))
    }
}
