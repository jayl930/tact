import Foundation
import TactEngineKit

/// Where one speaker talks, for playing only that.
public extension Transcript {
    /// The times of a speaker's lines, in any of their voices, in order and apart from each other. Lines
    /// closer than `gap` seconds are one stretch, so a breath between two sentences isn't cut out. Not when
    /// someone else says something in it: that is what playing one speaker leaves out.
    static func stretches(of group: SpeakerGroup, in result: MeetingResult, closerThan gap: Double = 0.5) -> [ClosedRange<Double>] {
        let lines = result.segments
            .filter { $0.end > $0.start && !$0.text.allSatisfy(\.isWhitespace) }
            .sorted { $0.start < $1.start }
        let others = lines.filter { !group.contains($0.speaker) }
        var next = 0
        /// Until when the others who have started by then talk.
        var othersEnd = -Double.infinity
        var stretches: [ClosedRange<Double>] = []
        for line in lines where group.contains(line.speaker) {
            while next < others.count, others[next].start < line.start {
                othersEnd = max(othersEnd, others[next].end)
                next += 1
            }
            if let last = stretches.last,
               line.start <= last.upperBound || line.start - last.upperBound < gap && othersEnd <= last.upperBound {
                stretches[stretches.count - 1] = last.lowerBound...max(last.upperBound, line.end)
            } else {
                stretches.append(line.start...line.end)
            }
        }
        return stretches
    }

    /// The line being said at `time` while only this speaker is played: theirs, also when someone else has
    /// begun one over it. Where they don't talk, the same as for everyone.
    static func line(at time: Double, of group: SpeakerGroup, in segments: [Segment]) -> Int? {
        let theirs = segments.indices.last { index in
            let line = segments[index]
            return line.start <= time && time < line.end && group.contains(line.speaker) && !line.text.allSatisfy(\.isWhitespace)
        }
        return theirs ?? line(at: time, in: segments)
    }
}
