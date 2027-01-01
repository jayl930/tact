import TactEngineKit

/// A line of live text as it is drawn.
public struct LiveRow: Equatable, Sendable, Identifiable {
    public var line: LiveLine
    public var label: LiveLabel?
    /// Its label stands above it: someone else said the line before.
    public var showsLabel: Bool
    /// Points above it.
    public var gap: Double
    public var strength: Double
    /// One of the last few, see `LiveLook.mostInSight`.
    public var isRecent: Bool

    public var id: LiveLine.ID { line.id }
}

/// How the lines of live text look beside each other. Who is talking is told by the name above their
/// lines, by strength and by distance.
public enum LiveLook {
    /// The lines from `first` on. The first one drawn always has its label.
    public static func rows(_ lines: [LiveLine], from first: Int, names: LiveNames, knowsSides: Bool) -> [LiveRow] {
        var rows: [LiveRow] = []
        for (index, line) in lines.enumerated().dropFirst(first) {
            let label = names.label(of: line)
            let previous = rows.last
            rows.append(LiveRow(
                line: line,
                label: label,
                showsLabel: label != nil && label != previous?.label,
                gap: gap(from: previous, to: line, label),
                strength: strength(of: line.track, isNewest: index == lines.count - 1, knowsSides: knowsSides),
                isRecent: index >= lines.count - mostInSight
            ))
        }
        return rows
    }

    /// Closer to a line of the same speaker, or while nobody is told apart, of the same side.
    private static func gap(from previous: LiveRow?, to line: LiveLine, _ label: LiveLabel?) -> Double {
        guard let previous else {
            return 0
        }
        let isSame = previous.label == label && (label != nil || previous.line.track == line.track)
        return isSame ? 3 : 9
    }

    /// A label with the point under it.
    public static let labelHeight = 15.0

    /// How much of the text's height the labels and gaps make: it changes when a label comes late.
    public static func headroom(_ rows: [LiveRow]) -> Double {
        rows.reduce(0) { $0 + $1.gap + ($1.showsLabel ? labelHeight : 0) }
    }

    /// How strongly a line is drawn: the newest one fully, the other side's a little less, my own quietest.
    static func strength(of track: TrackKind, isNewest: Bool, knowsSides: Bool) -> Double {
        if isNewest {
            return 0.95
        }
        return track == .mic && knowsSides ? 0.45 : 0.68
    }

    /// Whether the microphone is one side of the meeting. In person it hears everyone, and in Automatic it
    /// may, until the Mac plays someone.
    static func knowsSides(mode: MeetingMode, hasOtherSide: Bool) -> Bool {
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

    /// No panel shows more lines than this at its end: at its tallest it has room for 22.
    public static let mostInSight = 30

    /// The first line drawn while the panel is resized at its end: only what can be in sight, because every
    /// new width lays out all lines again.
    public static func recent(of count: Int, from start: Int) -> Int {
        max(start, count - mostInSight)
    }
}

/// What of the live text is in sight, in points from its top.
public struct LiveSight: Equatable, Sendable {
    public var top: Double
    public var height: Double
    public var length: Double
    /// The panel's width: the lines break anew with it.
    public var width: Double

    public init(top: Double, height: Double, length: Double, width: Double) {
        self.top = top
        self.height = height
        self.length = length
        self.width = width
    }

    /// At the newest line, or as good as.
    public var isAtEnd: Bool { top + height >= length - 2 }

    /// The panel is as large as it was in `other`.
    public func hasSize(of other: LiveSight) -> Bool {
        height == other.height && width == other.width
    }

    /// Whether the text goes on following what is said, after it went from one sight to another. Only the
    /// user ever moves it back up, and that holds it there until they return to the end. Text that grew or
    /// was shortened moves things too, and so does a panel of another size: that says nothing. Nor does
    /// anything while it rolls up for a new line (`isRolling`): when another line comes meanwhile, the way
    /// there starts again from a little further up.
    public static func follows(_ follows: Bool, from old: LiveSight, to new: LiveSight, isRolling: Bool = false) -> Bool {
        if new.isAtEnd {
            return true
        }
        guard !isRolling else {
            return follows
        }
        return new.hasSize(of: old) && old.length == new.length && new.top < old.top - 0.5 ? false : follows
    }
}
