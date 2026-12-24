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

/// Which row of a stack to scroll to, and with which anchor, for one of its rows to stop with its top at
/// a wanted place where some of that row is in sight. A row that would be cut off at one edge only can't
/// be stopped there itself (see `ScrollStop`), but the gap at its other edge can: the stack has a gap row
/// under every row, low enough to be wholly in sight where the rows around it are cut off.
///
/// What is left is a gap that is itself cut off, by less than its height. The row then stops lower than
/// asked by that much, never higher.
public struct RowStop: Equatable, Sendable {
    public enum Row: Equatable, Sendable {
        case itself
        /// The gap row over it, which is the one under the row before it.
        case gapOver
        /// The gap row under it.
        case gapUnder
    }

    /// The row to scroll to.
    public let row: Row
    /// The anchor to scroll with.
    public let anchor: UnitPoint

    /// - Parameters:
    ///   - top: How far under the scroll view's top the row's top should stop.
    ///   - height: The row's height.
    ///   - visible: The scroll view's height.
    ///   - gap: The height of the gap rows.
    public init(top: CGFloat, of height: CGFloat, in visible: CGFloat, gap: CGFloat) {
        let own = ScrollStop(top: top, of: height, in: visible)
        if own.exact {
            row = .itself
            anchor = own.anchor
        } else if top > 0 {
            // It starts in sight and ends below. Nearer the top than a gap is high, the gap stops at the top.
            row = .gapOver
            anchor = ScrollStop(top: top - gap, of: gap, in: visible).anchor
        } else {
            // It starts above and ends in sight. Nearer the end than a gap is high, the row's own end stops there.
            let under = ScrollStop(top: top + height, of: gap, in: visible)
            row = under.exact ? .gapUnder : .itself
            anchor = under.exact ? under.anchor : own.anchor
        }
    }

    /// Where the row's top stops, under the scroll view's.
    public func top(of height: CGFloat, in visible: CGFloat, gap: CGFloat) -> CGFloat {
        switch row {
        case .itself: anchor.y * (visible - height)
        case .gapOver: anchor.y * (visible - gap) + gap
        case .gapUnder: anchor.y * (visible - gap) - height
        }
    }
}
