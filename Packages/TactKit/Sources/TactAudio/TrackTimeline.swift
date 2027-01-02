import Foundation

/// Keeps every track on one shared clock so mic and system audio stay aligned for hours,
/// across device switches, dropouts and pauses.
///
/// Each incoming buffer carries the host time of its first sample. The timeline compares where that
/// buffer *should* land (host time − start − paused time) with how many frames were already written,
/// then pads with silence when audio went missing, or trims overlap when the device ran ahead.
public struct TrackTimeline: Sendable {
    public enum Placement: Equatable, Sendable {
        /// Write `silence` zero frames first, then the buffer.
        case write(silence: Int)
        /// Drop the first `frames` of the buffer (already covered), write the rest.
        case trim(frames: Int)
        /// The whole buffer is in the past or during a pause.
        case drop
    }

    public let sampleRate: Double
    /// Small jitter is left alone to avoid clicks.
    public let tolerance: Double
    public private(set) var framesWritten: Int64 = 0

    private var startHostSeconds: Double?
    private var pausedTotal: Double = 0
    private var pausedSince: Double?

    public init(sampleRate: Double, tolerance: Double = 0.05) {
        self.sampleRate = sampleRate
        self.tolerance = tolerance
    }

    public mutating func start(atHostSeconds time: Double) {
        startHostSeconds = time
    }

    public mutating func pause(atHostSeconds time: Double) {
        if pausedSince == nil {
            pausedSince = time
        }
    }

    public mutating func resume(atHostSeconds time: Double) {
        if let since = pausedSince {
            pausedTotal += max(0, time - since)
            pausedSince = nil
        }
    }

    public var isPaused: Bool { pausedSince != nil }

    /// Active (unpaused) seconds since start at a host time.
    public func activeSeconds(atHostSeconds time: Double) -> Double {
        guard let start = startHostSeconds else {
            return 0
        }
        let pausedNow = pausedSince.map { max(0, time - $0) } ?? 0
        return max(0, time - start - pausedTotal - pausedNow)
    }

    /// Where a buffer of `frames` frames, whose first sample played at `time`, goes.
    public mutating func place(frames: Int, atHostSeconds time: Double) -> Placement {
        guard startHostSeconds != nil, !isPaused, frames > 0 else {
            return .drop
        }
        let expected = Int64((activeSeconds(atHostSeconds: time) * sampleRate).rounded())
        let drift = expected - framesWritten
        let toleranceFrames = Int64(tolerance * sampleRate)

        if drift > toleranceFrames {
            framesWritten += drift + Int64(frames)
            return .write(silence: Int(drift))
        }
        if drift < -toleranceFrames {
            let overlap = Int(-drift)
            guard overlap < frames else {
                return .drop
            }
            framesWritten += Int64(frames - overlap)
            return .trim(frames: overlap)
        }
        framesWritten += Int64(frames)
        return .write(silence: 0)
    }

    /// The silence that is missing up to a time. At Stop it gives every track the same length.
    public mutating func fill(toHostSeconds time: Double) -> Int {
        let expected = Int64((activeSeconds(atHostSeconds: time) * sampleRate).rounded())
        let missing = max(0, expected - framesWritten)
        framesWritten += missing
        return Int(missing)
    }

    public var secondsWritten: Double { Double(framesWritten) / sampleRate }
}
