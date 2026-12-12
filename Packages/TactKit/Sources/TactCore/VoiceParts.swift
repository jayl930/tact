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

    /// Nil when nothing was learned: there is nothing to say about the voice then.
    public func title(_ language: AppLanguage) -> String? {
        switch self {
        case .none: nil
        case .learning: language.pick("Learning", "학습 중")
        case .good: language.pick("Good", "좋음")
        case .strong: language.pick("Strong", "충분함")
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
            case .tooShort: language.pick("Too short", "너무 짧음")
            case .noisy: language.pick("Noisy", "잡음")
            case .overlapping(let who): language.pick("Talking over \(who)", "\(who)와(과) 겹침")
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
        let others = result.segments.filter { $0.speaker != speaker }
        return result.segments.enumerated()
            .filter { $0.element.speaker == speaker }
            .map { position, line in
                let over = others.first { other in
                    min(line.end, other.end) - max(line.start, other.start) > 0.5
                }
                return VoicePart(
                    id: position,
                    range: TimeRange(start: line.start, end: line.end, quality: line.quality),
                    text: line.text,
                    problem: problem(TimeRange(start: line.start, end: line.end, quality: line.quality), overlapping: over.map { label($0.speaker) })
                )
            }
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
}
