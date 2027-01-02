import Foundation
import os
import Synchronization

/// What a track writer reports after it dealt with a buffer, on its own queue.
public enum WrittenAudio: Sendable, Equatable {
    /// 48 kHz mono samples that are in the file now, the first one `start` seconds into the recording.
    case samples([Float], start: Double)
    /// Nothing more comes until the recording goes on.
    case paused
}

/// Passes what is being recorded on for live text: 16 kHz mono in batches of half a second.
/// The recording comes first. All a track writer does here is hand its samples over; the work is done on
/// a queue of its own. The receiver is another process that can hang, so what waits for it has a limit.
public final class LiveTap: Sendable {
    public struct Batch: Sendable, Equatable {
        public var source: RecordingSession.Source
        /// Seconds into the recording.
        public var start: Double
        public var samples: [Float]
    }

    /// Seconds of audio of each track on their way before more is dropped: at most 4 MB. As long as live text
    /// waits for the model (`LiveBacklog`), so a receiver that is only slow to start loses nothing.
    public static let limit = 60.0

    /// The audio of one track that is on its way.
    private struct Waiting {
        /// At 48 kHz.
        var frames = 0
        /// The last of it was dropped.
        var isFull = false
    }

    private let queue = DispatchQueue(label: "Kryptic.Tact.live", qos: .utility)
    private let batchers = Mutex<[RecordingSession.Source: LiveBatcher]>([:])
    /// Handed over and not taken in yet, on `queue` or by the receiver.
    private let waiting = Mutex<[RecordingSession.Source: Waiting]>([:])
    private let isClosed = Mutex(false)
    private let logger = Logger(subsystem: "Kryptic.Tact", category: "LiveTap")
    private let onBatch: @Sendable (Batch, @escaping @Sendable () -> Void) -> Void
    private let onPause: @Sendable (RecordingSession.Source) -> Void

    /// Both are called in order on the tap's queue. `onBatch` gets a function to call once the batch is
    /// taken in or given up.
    public init(
        onBatch: @escaping @Sendable (Batch, @escaping @Sendable () -> Void) -> Void,
        onPause: @escaping @Sendable (RecordingSession.Source) -> Void
    ) {
        self.onBatch = onBatch
        self.onPause = onPause
    }

    /// Never waits for the receiver.
    public func take(_ audio: WrittenAudio, from source: RecordingSession.Source) {
        guard !isClosed.withLock({ $0 }) else {
            return
        }
        guard case .samples(let samples, let start) = audio else {
            queue.async { self.pause(source) }
            return
        }
        let (fits, wasFull) = waiting.withLock { waiting in
            var track = waiting[source, default: Waiting()]
            let fits = Double(track.frames + samples.count) <= Self.limit * LiveBatcher.inputRate
            let wasFull = track.isFull
            track.isFull = !fits
            track.frames += fits ? samples.count : 0
            waiting[source] = track
            return (fits, wasFull)
        }
        guard fits else {
            if !wasFull {
                logger.error("Live text doesn't take in its audio: what \(String(describing: source), privacy: .public) hears is left out")
            }
            return
        }
        queue.async { self.add(samples, start: start, from: source) }
    }

    /// The recording is over: devices that are still stopping aren't heard any more.
    public func close() {
        isClosed.withLock { $0 = true }
    }

    private func add(_ samples: [Float], start: Double, from source: RecordingSession.Source) {
        let batches = batchers.withLock { $0[source, default: LiveBatcher()].add(samples, start: start) }
        send(batches, from: source, madeOf: samples.count)
    }

    private func pause(_ source: RecordingSession.Source) {
        let rest = batchers.withLock { $0[source]?.finish() }
        send(rest.map { [$0] } ?? [], from: source)
        if !isClosed.withLock({ $0 }) {
            onPause(source)
        }
    }

    /// `frames`: what was handed over for them, and waits as batches from now on. Counted in one step, so nothing
    /// counts twice meanwhile.
    private func send(_ batches: [LiveBatcher.Batch], from source: RecordingSession.Source, madeOf frames: Int = 0) {
        guard !isClosed.withLock({ $0 }) else {
            return
        }
        let samples = batches.reduce(0) { $0 + $1.samples.count }
        takenIn(frames - samples * LiveBatcher.factor, from: source)
        for batch in batches {
            let frames = batch.samples.count * LiveBatcher.factor
            onBatch(Batch(source: source, start: batch.start, samples: batch.samples)) { [weak self] in
                self?.takenIn(frames, from: source)
            }
        }
    }

    private func takenIn(_ frames: Int, from source: RecordingSession.Source) {
        waiting.withLock { $0[source, default: Waiting()].frames -= frames }
    }
}

/// Turns the buffers of one track, of any length, into 16 kHz batches of half a second.
struct LiveBatcher: Sendable {
    struct Batch: Sendable, Equatable {
        var start: Double
        var samples: [Float]
    }

    static let inputRate = 48_000.0
    static let factor = 3
    private static let outputRate = 16_000.0
    private static let size = 8_000
    /// A shorter gap is filled with silence, like in the file; after a longer one a new batch begins.
    private static let longestFill = 1.0

    private var decimator = Decimator()
    private var batch: Batch?
    /// Where the next buffer starts if nothing is missing.
    private var next: Double?

    mutating func add(_ samples: [Float], start: Double) -> [Batch] {
        var finished: [Batch] = []
        var input = samples
        if let next {
            let missing = Int(((start - next) * Self.inputRate).rounded())
            if missing > 0, start - next <= Self.longestFill {
                input = [Float](repeating: 0, count: missing) + samples
            } else if missing != 0 {
                finished += finish().map { [$0] } ?? []
            }
        }
        next = start + Double(samples.count) / Self.inputRate
        var current = batch ?? Batch(start: start, samples: [])
        current.samples += decimator.add(input)
        while current.samples.count >= Self.size {
            finished.append(Batch(start: current.start, samples: Array(current.samples.prefix(Self.size))))
            current.samples.removeFirst(Self.size)
            current.start += Double(Self.size) / Self.outputRate
        }
        batch = current
        return finished
    }

    /// What is left, before a pause or a gap. The next buffer starts afresh.
    mutating func finish() -> Batch? {
        let rest = batch
        self = LiveBatcher()
        return rest.flatMap { $0.samples.isEmpty ? nil : $0 }
    }
}

/// 48 kHz to 16 kHz: a low-pass that keeps speech and leaves nothing to fold back into it, then every
/// third sample. Carries its state from one buffer to the next, so there is no seam.
struct Decimator: Sendable {
    /// A windowed sinc with its edge at 7.2 kHz, symmetric, so it delays everything by the same 0.6 ms.
    private static let taps: [Float] = {
        let count = 63
        let cutoff = 7_200.0 / 48_000
        let middle = Double(count - 1) / 2
        let raw = (0..<count).map { index -> Double in
            let x = Double(index) - middle
            let sinc = x == 0 ? 2 * cutoff : sin(2 * .pi * cutoff * x) / (.pi * x)
            let phase = 2 * .pi * Double(index) / Double(count - 1)
            return sinc * (0.42 - 0.5 * cos(phase) + 0.08 * cos(2 * phase))
        }
        let sum = raw.reduce(0, +)
        return raw.map { Float($0 / sum) }
    }()

    /// The end of the last buffer, and what wasn't enough for another output sample.
    private var held = [Float](repeating: 0, count: Decimator.taps.count - LiveBatcher.factor)

    mutating func add(_ samples: [Float]) -> [Float] {
        held += samples
        let taps = Self.taps
        let count = held.count < taps.count ? 0 : (held.count - taps.count) / LiveBatcher.factor + 1
        let output = held.withUnsafeBufferPointer { input in
            taps.withUnsafeBufferPointer { taps in
                (0..<count).map { index -> Float in
                    let first = index * LiveBatcher.factor
                    var sum: Float = 0
                    for tap in 0..<taps.count {
                        sum += input[first + tap] * taps[tap]
                    }
                    return sum
                }
            }
        }
        held.removeFirst(count * LiveBatcher.factor)
        return output
    }
}
