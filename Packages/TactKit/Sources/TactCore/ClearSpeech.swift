import Foundation
import TactEngineKit

/// How much clear speech each voice of a transcript has: what `VoiceParts` finds clear, in seconds. The lines
/// alone decide it, so one measure is good for as long as they stay, whoever the voices are named as.
public struct ClearSpeech: Sendable, Equatable {
    private let seconds: [Int: Double]

    public init(_ segments: [Segment]) {
        let over = VoiceParts.overlaps(segments)
        var seconds: [Int: Double] = [:]
        for (position, line) in segments.enumerated() where over[position] == nil {
            let range = TimeRange(start: line.start, end: line.end, quality: line.quality)
            if VoiceParts.problem(range, overlapping: nil) == nil {
                seconds[line.speaker, default: 0] += range.duration
            }
        }
        self.seconds = seconds
    }

    public func seconds(of speaker: Int) -> Double { seconds[speaker] ?? 0 }

    /// Whether a voice can be learned from this.
    public func isEnough(of speaker: Int) -> Bool { seconds(of: speaker) >= VoiceParts.minimumToLearn }

    /// The voice with the most of it, the first one if there are several: the one that is learned from.
    public func clearest(among voices: [Speaker]) -> Speaker? {
        voices.max { seconds(of: $0.index) < seconds(of: $1.index) }
    }
}
