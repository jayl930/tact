import Foundation

/// Transcription chunks that follow speaker turns, so a line of the transcript rarely mixes two
/// speakers.
public enum TurnChunking {
    /// Where the speaker changes: the middle of the gap (or overlap) between one speaker's turn
    /// and the next speaker's.
    public static func changePoints(_ turns: [SpeakerTurn], bridge: Double = 1.0) -> [Double] {
        let merged = merge(turns, bridge: bridge)
        return zip(merged, merged.dropFirst()).map { ($0.end + $1.start) / 2 }
    }

    /// Moves each change point to the quietest 20 ms within `reach` seconds, so a cut falls
    /// between words rather than through one (the diarizer's boundaries are only roughly placed).
    public static func snapToQuiet(
        _ points: [Double],
        samples: [Float],
        sampleRate: Double = AudioSamples.sampleRate,
        reach: Double = 0.6
    ) -> [Double] {
        let frame = Int(sampleRate * 0.02)
        guard frame > 0, !samples.isEmpty else {
            return points
        }
        return points.map { point in
            let low = max(0, Int((point - reach) * sampleRate))
            let high = min(samples.count - frame, Int((point + reach) * sampleRate))
            guard low < high else {
                return point
            }
            var best = point
            var bestEnergy = Float.infinity
            var start = low
            while start <= high {
                var energy: Float = 0
                for i in start..<(start + frame) {
                    energy += samples[i] * samples[i]
                }
                if energy < bestEnergy {
                    bestEnergy = energy
                    best = (Double(start) + Double(frame) / 2) / sampleRate
                }
                start += frame / 2
            }
            return best
        }
    }

    /// Cuts speech chunks (from VAD) at speaker changes. Speech the diarizer missed stays in a
    /// chunk, so nothing is dropped. A cut that would leave a piece shorter than `minPiece` seconds
    /// is skipped: a very short chunk transcribes badly, and the line is still matched to the
    /// speaker who talks most of it.
    public static func split(
        _ chunks: [ClosedRange<Double>],
        at points: [Double],
        minPiece: Double = 1.5
    ) -> [ClosedRange<Double>] {
        let points = points.sorted()
        var result: [ClosedRange<Double>] = []
        for chunk in chunks {
            var start = chunk.lowerBound
            for point in points where point > chunk.lowerBound && point < chunk.upperBound {
                if point - start >= minPiece, chunk.upperBound - point >= minPiece {
                    result.append(start...point)
                    start = point
                }
            }
            result.append(start...chunk.upperBound)
        }
        return result
    }

    private static func merge(_ turns: [SpeakerTurn], bridge: Double) -> [SpeakerTurn] {
        var merged: [SpeakerTurn] = []
        for turn in turns.sorted(by: { $0.start < $1.start }) where turn.end > turn.start {
            if let last = merged.last, last.speaker == turn.speaker, turn.start - last.end < bridge {
                merged[merged.count - 1].end = max(last.end, turn.end)
            } else {
                merged.append(turn)
            }
        }
        return merged
    }
}
