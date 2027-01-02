import Dispatch
import Synchronization
import TactAudio
import TactCore
import TactEngineKit

/// One dictation, from the press of the key until its text is in.
@MainActor
final class Dictation {
    let speech = HeardSpeech()
    /// When the key went down.
    let begunAt: Double
    /// What it is heard with; nil when something is missing for that.
    var job: LiveJob?
    /// Why nothing will come of it.
    var problem: TypingPill.Note?
    /// Listening or locked, once the key was held for long enough to show it.
    var stage: TypingPill.Stage?
    /// The microphone went away in the middle of it: what was said after that is missing.
    var isCutShort = false
    /// The helper went away once, and was started again with all that was heard.
    var wasStartedAgain = false
    /// The loudest level so far.
    var loudest: Float = 0
    /// How long it listened, in seconds.
    var length = 0.0
    /// Hears the end of the last word. `speech` is complete after it.
    var ending: Task<Void, Never>?

    init(begunAt: Double) {
        self.begunAt = begunAt
    }
}

/// The microphone, for one dictation after another. Starting and stopping it takes up to a third of a second, and
/// neither the key nor the pill may wait for that, so it is done on a queue, in the order it was asked for.
final class DictationMicrophone: @unchecked Sendable {
    private let queue = DispatchQueue(label: "Kryptic.Tact.typing", qos: .userInteractive)
    private let microphone = TypingMicrophone()
    /// What it runs for. Only touched on `queue`.
    private var speech: HeardSpeech?

    /// Ends the one before, which gets all that was heard until then. `onFailure`: it didn't start, or went away.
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
            let listener = TypingMicrophone.Listener(
                onAudio: { samples, _ in speech.add(samples) },
                onLevels: onLevels,
                onLost: { onFailure($0.localizedDescription) }
            )
            do {
                try microphone.start(microphoneID: microphoneID, for: listener)
            } catch {
                onFailure(error.localizedDescription)
            }
        }
    }

    /// Returns once `speech` has all that was said up to `time`, on `HostClock`, and the microphone is done with it.
    /// True when it stopped giving sound before that.
    func finish(_ speech: HeardSpeech, at time: Double) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            queue.async { [self] in
                guard speech === self.speech else {
                    continuation.resume(returning: false)
                    return
                }
                microphone.finish(at: time) { continuation.resume(returning: $0) }
            }
        }
    }

    /// Nothing more is wanted for it. If the microphone runs for another one by now, it goes on.
    func stop(for speech: HeardSpeech) {
        queue.async { [self] in
            if speech === self.speech {
                microphone.stop()
                self.speech = nil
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
        /// It has begun, so what comes goes there at once.
        var engine: (any TypingEngine)?
        var isClosed = false
    }

    private static let sampleRate = 16_000
    /// Samples sent at once when there are many: a second.
    private static let batch = 16_000

    private let state = Mutex(State())

    var isClosed: Bool { state.withLock { $0.isClosed } }
    var isEmpty: Bool { state.withLock { $0.samples.isEmpty } }

    func add(_ samples: [Float]) {
        state.withLock { state in
            guard !state.isClosed else {
                return
            }
            let first = state.samples.count
            state.samples += samples
            if let engine = state.engine {
                Self.send(samples[...], first: first, to: engine)
            }
        }
    }

    /// Has the engine begin. It gets all there is, and from now on whatever comes.
    func send(to engine: any TypingEngine, as job: LiveJob, onEvent: @escaping @Sendable (TypingEvent) -> Void) {
        state.withLock { state in
            // In here: what is heard at this moment may not get there before what belongs in front of it.
            engine.start(job, onEvent: onEvent)
            state.engine = engine
            for first in stride(from: 0, to: state.samples.count, by: Self.batch) {
                Self.send(state.samples[first..<min(first + Self.batch, state.samples.count)], first: first, to: engine)
            }
        }
    }

    /// Nothing is added after this returns.
    func close() {
        state.withLock { $0.isClosed = true }
    }

    private static func send(_ samples: ArraySlice<Float>, first: Int, to engine: any TypingEngine) {
        engine.send(Array(samples), start: Double(first) / Double(sampleRate))
    }
}
