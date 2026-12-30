import Foundation
import TactEngineKit

/// How well a voice is known. About two minutes of clear speech from a few meetings is plenty.
public enum VoiceStrength: Int, Sendable, Comparable {
    case none
    case learning
    case good
    case strong

    public init(seconds: Double) {
        switch seconds {
        case ..<1: self = .none
        case ..<30: self = .learning
        case ..<90: self = .good
        default: self = .strong
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// One stretch of one speaker that can be heard, kept or left out when teaching a voice.
public struct VoicePart: Sendable, Hashable, Identifiable {
    public enum Problem: Sendable, Hashable {
        case tooShort
        case noisy
        /// Someone else talks at the same time; their label, when known.
        case overlapping(String)

        public func title(_ language: AppLanguage) -> String {
            switch self {
            case .tooShort: language.pick("Too short", "분량 짧음")
            case .noisy: language.pick("Noisy", "잡음 많음")
            case .overlapping(let who): language.pick("Talking over \(who)", "\(who)님과 겹침")
            }
        }
    }

    public var id: Int
    public var range: TimeRange
    public var text: String?
    public var problem: Problem?

    public var isClear: Bool { problem == nil }
}

public enum VoiceParts {
    /// Shorter parts carry too little voice to be worth keeping.
    public static let minimumSeconds = 4.0
    /// Below this diarizer confidence a part is likely noise or several voices.
    public static let minimumQuality: Float = 0.5
    /// Learning from less than this isn't reliable.
    public static let minimumToLearn = 10.0
    /// What the parts screen suggests keeping.
    public static let recommended = 20.0

    /// A transcript speaker's lines as parts. Lines that overlap another speaker's are flagged.
    public static func parts(of speaker: Int, in result: MeetingResult, label: (Int) -> String) -> [VoicePart] {
        let over = overlaps(result.segments)
        return result.segments.enumerated()
            .filter { $0.element.speaker == speaker }
            .map { position, line in
                let range = TimeRange(start: line.start, end: line.end, quality: line.quality)
                return VoicePart(
                    id: position,
                    range: range,
                    text: line.text,
                    problem: problem(range, overlapping: over[position].map { label(result.segments[$0].speaker) })
                )
            }
    }

    /// For each line that someone else talks over, the first of those lines: positions among the segments.
    /// Holding each line against every other takes too long for a page that is drawn often. In order of their
    /// starts, it only has to be held against the few around it.
    static func overlaps(_ segments: [Segment]) -> [Int: Int] {
        let order = segments.indices.sorted { segments[$0].start < segments[$1].start }
        let longest = segments.map { $0.end - $0.start }.max() ?? 0
        var over: [Int: Int] = [:]
        // The first line that may still reach into the one being looked at. It only moves on.
        var first = 0
        for position in order {
            let line = segments[position]
            while segments[order[first]].start + longest < line.start {
                first += 1
            }
            over[position] = order[first...]
                .prefix { segments[$0].start < line.end }
                .filter { segments[$0].speaker != line.speaker && overlap(line, segments[$0]) }
                .min()
        }
        return over
    }

    /// Whether two lines are said at the same time for long enough to hear both voices.
    static func overlap(_ line: Segment, _ other: Segment) -> Bool {
        min(line.end, other.end) - max(line.start, other.start) > 0.5
    }

    /// A speaker found in an audio file, turn by turn.
    public static func parts(of speaker: ClipSpeaker) -> [VoicePart] {
        speaker.turns.enumerated().map { position, turn in
            VoicePart(id: position, range: turn, text: nil, problem: problem(turn, overlapping: nil))
        }
    }

    static func problem(_ range: TimeRange, overlapping: String?) -> VoicePart.Problem? {
        if let overlapping {
            return .overlapping(overlapping)
        }
        if range.duration < minimumSeconds {
            return .tooShort
        }
        if let quality = range.quality, quality < minimumQuality {
            return .noisy
        }
        return nil
    }

    public static func seconds(_ parts: [VoicePart]) -> Double {
        parts.reduce(0) { $0 + $1.range.duration }
    }

    /// About this much clear speech is picked for a voice: well past `recommended`, far from all of it.
    public static let picked = 45.0
    /// And no more parts than this, so the list stays short enough to check by ear.
    public static let pickedParts = 6

    /// The clear parts a voice learns from unless the user picks others: the longest first, until there
    /// is `picked` seconds or `pickedParts` of them. Every clear part was kept before, over a hundred
    /// for someone who spoke a lot.
    public static func pick(_ parts: [VoicePart]) -> Set<Int> {
        var chosen = Set<Int>()
        var seconds = 0.0
        for part in parts.filter(\.isClear).sorted(by: { $0.range.duration > $1.range.duration }) {
            guard seconds < picked, chosen.count < pickedParts else {
                break
            }
            chosen.insert(part.id)
            seconds += part.range.duration
        }
        return chosen
    }

    /// The parts the user keeps, and the others. Both stay in order of time, so one that is ticked moves up to
    /// where it was said.
    public static func split(_ parts: [VoicePart], keeping kept: Set<Int>) -> (kept: [VoicePart], others: [VoicePart]) {
        (parts.filter { kept.contains($0.id) }, parts.filter { !kept.contains($0.id) })
    }
}
