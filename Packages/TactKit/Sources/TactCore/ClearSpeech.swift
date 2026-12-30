import Foundation
import TactEngineKit

/// How much clear speech each voice of a transcript has: what `VoiceParts` finds clear, in seconds. The lines
/// alone decide it, so one measure is good for as long as they stay, whoever the voices are named as.
public struct ClearSpeech: Sendable, Equatable {
    private let seconds: [Int: Double]

    /// Comparing each line with every other took too long for a page that is drawn often. In order of their
    /// starts, a line only has to be held against the few around it.
    public init(_ segments: [Segment]) {
        let lines = segments.sorted { $0.start < $1.start }
        let longest = lines.map { $0.end - $0.start }.max() ?? 0
        var seconds: [Int: Double] = [:]
        // The first line that may still reach into the one being looked at. It only moves on.
        var first = 0
        for line in lines {
            while lines[first].start + longest < line.start {
                first += 1
            }
            let range = TimeRange(start: line.start, end: line.end, quality: line.quality)
            guard VoiceParts.problem(range, overlapping: nil) == nil else {
                continue
            }
            let near = lines[first...].prefix { $0.start < line.end }
            if !near.contains(where: { $0.speaker != line.speaker && VoiceParts.overlap(line, $0) }) {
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
