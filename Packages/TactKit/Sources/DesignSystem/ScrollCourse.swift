import CoreGraphics

/// Where a scrolled list was sent, for as long as it is on its way there.
///
/// A list that follows something, like a transcript following what is played, is sent to a place and
/// takes a moment to get there. What it is asked next has to be judged from where it is going: where
/// it is on the way says nothing. The course ends when the list says that it is there, when the user
/// takes the list or it is put somewhere else, and at the latest when the scroll's time is up: a
/// scroll that was cut short never says that it is there.
///
/// It keeps no clock of its own: every call is told when it is made.
public struct ScrollCourse: Sendable {
    public typealias Instant = ContinuousClock.Instant

    /// How long after the time a scroll is given it still counts as playing, and how long a list
    /// that was put somewhere may take to say that it is there: a scroll view may say where the
    /// list is a frame or two after it was moved.
    public static let grace: Duration = .milliseconds(100)

    private var place: CGFloat?
    private var until: Instant?

    public init() {}

    /// Where the list is on its way to. Nil when it isn't.
    public func going(at now: Instant) -> CGFloat? {
        guard let place, let until, now < until else {
            return nil
        }
        return place
    }

    /// The list was asked to scroll to a place, in a movement that takes `lasting`: none for a list
    /// that is put there at once.
    public mutating func sent(to place: CGFloat, lasting: Duration, at now: Instant) {
        self.place = place
        until = now + lasting + Self.grace
    }

    /// The list is no longer on its way: the user took it, or it was put somewhere else.
    public mutating func ended() {
        place = nil
        until = nil
    }

    /// The list says where it is. True when that is where it was sent, give or take half a point: it
    /// is then no longer on its way. What the list is asked next is judged to half a point too, so one
    /// that was said to be there from further away would be sent the last of the way again, as a new
    /// scroll.
    public mutating func reached(_ place: CGFloat, at now: Instant) -> Bool {
        guard let sent = going(at: now) else {
            ended()
            return false
        }
        guard abs(place - sent) <= 0.5 else {
            return false
        }
        ended()
        return true
    }
}
