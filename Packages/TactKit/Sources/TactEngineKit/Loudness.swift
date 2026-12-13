import Foundation

/// How loud a track is, 50 times a second: small enough to keep for a whole meeting.
/// What the speakers play reaches the mic with the same ups and downs, even where its words don't survive.
struct Loudness: Sendable {
    static let rate = 50.0
    /// Sound takes up to this long from the system track to the speakers and back into the mic.
    private static let longestDelay = 15

    private var levels: [Float]

    init(_ audio: AudioSamples) {
        let size = Int(AudioSamples.sampleRate / Self.rate)
        let frames: [Float] = stride(from: 0, to: audio.samples.count - size + 1, by: size).map { start in
            var energy: Float = 0
            for sample in audio.samples[start..<(start + size)] {
                energy += sample * sample
            }
            // About the loudness 16-bit silence has, so digital silence is quiet instead of minus infinity.
            return 10 * log10(energy / Float(size) + 1e-9)
        }
        levels = frames.indices.map { index in
            let near = frames[max(0, index - 2)...min(frames.count - 1, index + 2)]
            return near.reduce(0, +) / Float(near.count)
        }
    }

    /// How closely this track's loudness follows the other's between two times: 1 is the same sound a
    /// moment later, two people talking at once stay near 0.
    func similarity(to other: Loudness, from start: Double, to end: Double) -> Float {
        // A short word looks like any other short word, so always compare at least 1.5 s.
        let spare = max(0, 1.5 - (end - start)) / 2
        let first = max(Self.longestDelay, Int((start - spare) * Self.rate))
        let last = min(levels.count, other.levels.count, Int((end + spare) * Self.rate))
        guard last - first >= Int(Self.rate) else {
            return 0
        }
        return (0...Self.longestDelay).map { delay in
            Self.correlation(levels[first..<last], other.levels[(first - delay)..<(last - delay)])
        }.max() ?? 0
    }

    /// The average loudness between two times, in dB.
    func level(from start: Double, to end: Double) -> Float {
        let first = max(0, Int(start * Self.rate))
        let last = min(levels.count, Int(end * Self.rate))
        guard last > first else {
            return -90
        }
        return levels[first..<last].reduce(0, +) / Float(last - first)
    }

    private static func correlation(_ a: ArraySlice<Float>, _ b: ArraySlice<Float>) -> Float {
        let meanA = a.reduce(0, +) / Float(a.count)
        let meanB = b.reduce(0, +) / Float(b.count)
        var both: Float = 0
        var squaresA: Float = 0
        var squaresB: Float = 0
        for (x, y) in zip(a, b) {
            both += (x - meanA) * (y - meanB)
            squaresA += (x - meanA) * (x - meanA)
            squaresB += (y - meanB) * (y - meanB)
        }
        let scale = (squaresA * squaresB).squareRoot()
        return scale > 0 ? both / scale : 0
    }
}
