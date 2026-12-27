import TactEngineKit

/// How the lines of live text look beside each other. Who is talking is told by strength and distance
/// alone: there are no names yet.
public enum LiveLook {
    /// How strongly a line is drawn: the newest one fully, the other side's a little less, my own quietest.
    public static func strength(of track: TrackKind, isNewest: Bool, knowsSides: Bool) -> Double {
        if isNewest {
            return 0.95
        }
        return track == .mic && knowsSides ? 0.45 : 0.68
    }

    /// Points above a line: closer to a line of the same side.
    public static func gap(from previous: TrackKind?, to track: TrackKind) -> Double {
        guard let previous else {
            return 0
        }
        return previous == track ? 3 : 9
    }

    /// Whether the microphone is one side of the meeting. In person it hears everyone, and in Automatic it
    /// may, until the Mac plays someone.
    public static func knowsSides(mode: MeetingMode, hasOtherSide: Bool) -> Bool {
        switch mode {
        case .inPerson: false
        case .auto: hasOtherSide
        case .online, .hybrid: true
        }
    }

    /// The most lines drawn, and how many stay when there are more: a long meeting must not weigh on the view.
    public static let most = 400
    public static let kept = 300

    /// The first line drawn, out of `count`, when it was `start` before.
    public static func start(of count: Int, from start: Int) -> Int {
        count - start > most ? count - kept : min(start, count)
    }
}

/// What of the live text is in sight, in points from its top.
public struct LiveSight: Equatable, Sendable {
    public var top: Double
    public var height: Double
    public var length: Double

    public init(top: Double, height: Double, length: Double) {
        self.top = top
        self.height = height
        self.length = length
    }

    /// At the newest line, or as good as.
    public var isAtEnd: Bool { top + height >= length - 2 }

    /// Whether the text goes on following what is said, after it went from one sight to another. Only the
    /// user ever moves it back up, and that holds it there until they return to the end. Text that grew or
    /// was shortened moves things too, and says nothing. Nor does anything while it rolls up for a new line
    /// (`isRolling`): when another line comes meanwhile, the way there starts again from a little further up.
    public static func follows(_ follows: Bool, from old: LiveSight, to new: LiveSight, isRolling: Bool = false) -> Bool {
        if new.isAtEnd {
            return true
        }
        guard !isRolling else {
            return follows
        }
        let isSameText = old.length == new.length && old.height == new.height
        return isSameText && new.top < old.top - 0.5 ? false : follows
    }
}
