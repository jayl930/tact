import CoreGraphics

/// Whether the row over a scrolled text is folded away. It goes when the user scrolls down to read, and
/// comes back with a small scroll up or at the top.
public struct ScrollFold: Equatable, Sendable {
    /// This close to the top the row is always there.
    private static let top: CGFloat = 8
    /// The text has to be this far down before the row goes.
    private static let least: CGFloat = 30
    /// How far the user scrolls one way before it counts: less is a finger that rests on the trackpad.
    private static let enough: CGFloat = 14

    public private(set) var folded = false
    private var place: CGFloat = 0
    /// How far it went in one direction: down is above 0, up below.
    private var run: CGFloat = 0

    public init() {}

    /// The text is at a place now.
    /// - Parameters:
    ///   - end: The furthest it can be scrolled. Past either end it only bounces, which isn't scrolling.
    ///   - byUser: False when it was sent there, as while it follows what is played.
    public mutating func moved(to place: CGFloat, end: CGFloat, byUser: Bool) {
        let now = min(max(place, 0), max(end, 0))
        let distance = now - self.place
        self.place = now
        guard now >= Self.top else {
            open()
            return
        }
        guard byUser else {
            run = 0
            return
        }
        if run * distance < 0 {
            run = 0
        }
        run += distance
        if run > Self.enough, now > Self.least {
            folded = true
        } else if run < -Self.enough {
            folded = false
        }
    }

    /// Shows the row again. The user has to scroll down anew before it goes.
    public mutating func open() {
        folded = false
        run = 0
    }
}
