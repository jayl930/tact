import SwiftUI

/// Where `ScrollViewProxy.scrollTo` can stop a view. Its anchor lines up the same point of the view and
/// of the scroll view, so the view's top can be put where it is wanted only while the view is wholly in
/// sight, or fills what is in sight. A view that would be cut off at one edge only can't be stopped
/// there: the nearest an anchor gets it is with that edge at the scroll view's.
public struct ScrollStop: Equatable, Sendable {
    /// The anchor to scroll with.
    public let anchor: UnitPoint
    /// Whether the view stops where it was asked to, and not only as near to it as an anchor gets it.
    public let exact: Bool

    /// - Parameters:
    ///   - top: How far under the scroll view's top the view's top should stop.
    ///   - height: The view's height.
    ///   - visible: The scroll view's height.
    public init(top: CGFloat, of height: CGFloat, in visible: CGFloat) {
        // Lined up at `y` of both heights, the view's top stops `y * room` under the scroll view's.
        let room = visible - height
        guard abs(room) >= 1 else {
            // As tall as what is in sight: every anchor puts it top to top.
            anchor = UnitPoint(x: 0, y: 0.5)
            exact = abs(top) < 1
            return
        }
        let y = min(max(top / room, 0), 1)
        anchor = UnitPoint(x: 0, y: y)
        exact = abs(y * room - top) < 1
    }

    /// Where the view's top stops with this anchor, under the scroll view's.
    public func top(of height: CGFloat, in visible: CGFloat) -> CGFloat {
        anchor.y * (visible - height)
    }
}
