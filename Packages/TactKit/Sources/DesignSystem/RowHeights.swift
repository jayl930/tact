import CoreGraphics

/// How tall the rows of a list are and where each one starts, for a list that is told its rows' heights
/// instead of laying all of them out. What is far from sight is then only room as tall as the rows it
/// stands for, the list is as long as it will ever be from the start, and any place in it can be gone
/// to before the rows there are drawn.
///
/// Under every row, the last one too, is `gap` of room that belongs to the row: a row and its gap are
/// its slot. `lead` is the room over the first row and `trail` what follows the last row's gap.
public struct RowHeights: Equatable, Sendable {
    public let lead: CGFloat
    public let gap: CGFloat
    public let trail: CGFloat
    private var heights: [CGFloat]
    /// Where each row starts, and after them where a row under the last one would.
    private var tops: [CGFloat]

    public init(_ heights: [CGFloat] = [], lead: CGFloat = 0, gap: CGFloat = 0, trail: CGFloat = 0) {
        self.lead = lead
        self.gap = gap
        self.trail = trail
        self.heights = heights
        var tops: [CGFloat] = []
        tops.reserveCapacity(heights.count + 1)
        var top = lead
        for height in heights {
            tops.append(top)
            top += height + gap
        }
        tops.append(top)
        self.tops = tops
    }

    public var count: Int { heights.count }

    public var isEmpty: Bool { heights.isEmpty }

    /// How long the whole list is.
    public var total: CGFloat { tops[count] + trail }

    /// A row's height, without the gap under it.
    public subscript(row: Int) -> CGFloat { heights[row] }

    /// Where a row starts. For the number of rows, where one under the last row would.
    public func top(of row: Int) -> CGFloat { tops[row] }

    /// Gives a row another height. Says how much taller it is now: every row under it starts that much lower.
    @discardableResult
    public mutating func set(_ height: CGFloat, of row: Int) -> CGFloat {
        let change = height - heights[row]
        guard change != 0 else {
            return 0
        }
        heights[row] = height
        for under in (row + 1)...count {
            tops[under] += change
        }
        return change
    }

    /// The row whose slot a place is in: the first row for a place over it, the last one for a place
    /// under it. Nil in a list without rows.
    public func row(at place: CGFloat) -> Int? {
        guard !isEmpty else {
            return nil
        }
        // The last row that starts at or over the place.
        var low = 0
        var high = count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if tops[middle] <= place {
                low = middle
            } else {
                high = middle - 1
            }
        }
        return low
    }

    /// The rows whose slots are between two places, wholly or in part.
    public func rows(from start: CGFloat, to end: CGFloat) -> Range<Int> {
        guard let first = row(at: min(start, end)), let last = row(at: max(start, end)) else {
            return 0..<0
        }
        return first..<(last + 1)
    }

    // MARK: Scrolling

    /// A place the list can be scrolled to while `visible` of it is in sight: not over its start, nor
    /// past its end.
    public func stop(_ place: CGFloat, visible: CGFloat) -> CGFloat {
        min(max(0, place), max(0, total - visible))
    }

    /// Where to scroll the list for a place in it to be read, as a list that follows something does:
    /// only when the place leaves the middle of what is in sight, and then so far that it is where
    /// the middle starts. Following every step would never let the list rest.
    /// - Parameters:
    ///   - place: How far down the list the place is.
    ///   - from: Where the list is scrolled to, or is on its way to.
    ///   - visible: How much of the list is in sight.
    ///   - middle: The middle of what is in sight, as shares of it.
    /// - Returns: Nil for a place that is in the middle, give or take half a point for one that was
    ///   brought to where the middle starts, and when the list can't be scrolled any nearer.
    public func aim(at place: CGFloat, from: CGFloat, visible: CGFloat, middle: ClosedRange<CGFloat>) -> CGFloat? {
        guard visible > 0 else {
            return nil
        }
        let under = place - from
        guard under <= visible * middle.lowerBound - 0.5 || under >= visible * middle.upperBound + 0.5 else {
            return nil
        }
        let nearest = stop(place - visible * middle.lowerBound, visible: visible)
        return abs(nearest - from) > 0.5 ? nearest : nil
    }
}
