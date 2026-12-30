import Foundation

/// How far learning a speaker's voice from a transcript is. The chip under its title, the panel that opens
/// from it and the menu of a name all say this.
public enum LessonState: Sendable, Equatable {
    /// Nobody said who it is yet.
    case unnamed
    /// Can be learned.
    case ready
    /// Being learned, or waiting for its turn.
    case learning
    /// Learned from this transcript, or known so well that there is nothing to add.
    case learned
    /// Too little clear speech to learn from.
    case unclear
    /// It went wrong, and is worth another try.
    case failed

    /// Why the last try to learn a voice came to nothing.
    public enum Trouble: Sendable {
        case unclear, failed
    }

    init(isNamed: Bool, isLearnedHere: Bool, isLearning: Bool, isStrong: Bool, hasEnough: Bool, trouble: Trouble?) {
        self = if !isNamed {
            .unnamed
        } else if isLearnedHere {
            .learned
        } else if isLearning {
            .learning
        } else if isStrong {
            .learned
        } else if !hasEnough || trouble == .unclear {
            .unclear
        } else {
            trouble == .failed ? .failed : .ready
        }
    }

    /// Left to learn: what "Learn all" takes.
    public var isLeft: Bool { self == .ready || self == .failed }
}

/// One speaker of a transcript, and how far learning their voice is.
public struct Lesson: Sendable, Identifiable {
    public let group: SpeakerGroup
    /// The one of their voices that is learned from.
    public let speaker: Int
    public let state: LessonState

    public var id: Int { group.main.index }
}

public extension [Lesson] {
    /// How many voices are left to learn.
    var left: Int { count { $0.state.isLeft } }

    /// Nothing is left to do: everyone has a name, and what can be learned is.
    var areDone: Bool { allSatisfy { $0.state == .learned || $0.state == .unclear } }
}

public extension Recording {
    /// Whether voices can be learned from it now: it has speakers and its audio, and isn't about to change.
    var teachesVoices: Bool {
        guard !audioDeleted, let result, !result.speakers.isEmpty else {
            return false
        }
        return status != .recording && status != .queued && status != .processing
    }
}
