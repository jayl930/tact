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

    /// What to draw of the list from `start` to `end`, which is what is in sight and some way around
    /// it, so that a row is there before it is seen: the rows there, and room for the rest.
    ///
    /// A row that comes in is made from nothing, and a tall one takes most of a frame. One that stays
    /// is left as it is. So a row that is drawn already may stay for some way beyond where rows have to
    /// be drawn (`drawn`, `reach`). With rows drawn that far, a scroll makes none until it comes to the
    /// last of them.
    /// - Parameters:
    ///   - kept: A row to draw wherever it is, like one that is being typed in.
    ///   - drawn: The rows that are drawn now. They stay only if some of them have to be drawn anyway,
    ///     which none has to after a jump to another place.
    ///   - reach: How far over `start` and under `end` they stay.
    public func window(from start: CGFloat, to end: CGFloat, keeping kept: Int? = nil,
                       staying drawn: Range<Int> = 0..<0, within reach: CGFloat = 0) -> RowWindow {
        guard !isEmpty else {
            return RowWindow()
        }
        var rows = self.rows(from: start, to: end)
        let near = drawn.clamped(to: self.rows(from: start - reach, to: end + reach))
        if near.overlaps(rows) {
            rows = min(near.lowerBound, rows.lowerBound)..<max(near.upperBound, rows.upperBound)
        }
        var window = RowWindow(rows: rows, over: top(of: rows.lowerBound), under: total - top(of: rows.upperBound))
        guard let kept, kept >= 0, kept < count, !rows.contains(kept) else {
            return window
        }
        window.kept = kept
        if kept < rows.lowerBound {
            window.over = top(of: kept)
            window.between = top(of: rows.lowerBound) - top(of: kept + 1)
        } else {
            window.between = top(of: kept) - top(of: rows.upperBound)
            window.under = total - top(of: kept + 1)
        }
        return window
    }

    // MARK: Keeping a place

    /// Where a row ends, without the gap under it.
    public func end(of row: Int) -> CGFloat { tops[row] + heights[row] }

    /// How far to scroll the list for what is at `place` to stay where it is when a row is given
    /// another height: as far as the row grows, if the row ends at or over the place. A row that
    /// reaches under the place is in sight there, and what follows it moves with it as it should.
    public func hold(at place: CGFloat, when row: Int, becomes height: CGFloat) -> CGFloat {
        end(of: row) <= place + 0.5 ? height - heights[row] : 0
    }

    /// A place as the row whose slot it is in and how far under that row's start it is. Told so, it
    /// is the same place after rows over it were given other heights. Nil in a list without rows.
    public func anchor(at place: CGFloat) -> RowAnchor? {
        row(at: place).map { RowAnchor(row: $0, under: place - tops[$0]) }
    }

    /// Where an anchor's place is now. Nil for a row the list no longer has.
    public func place(of anchor: RowAnchor) -> CGFloat? {
        anchor.row >= 0 && anchor.row < count ? tops[anchor.row] + anchor.under : nil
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

/// What a list that is told its rows' heights draws: the rows near what is in sight, and room as tall
/// as the rows it leaves out.
public struct RowWindow: Equatable, Sendable {
    /// The rows near what is in sight.
    public var rows: Range<Int>
    /// A row outside them that is drawn all the same.
    public var kept: Int?
    /// Room for the rows over the first one that is drawn.
    public var over: CGFloat
    /// Room between the kept row and the others.
    public var between: CGFloat
    /// Room for the rows under the last one that is drawn.
    public var under: CGFloat

    public init(rows: Range<Int> = 0..<0, kept: Int? = nil, over: CGFloat = 0, between: CGFloat = 0, under: CGFloat = 0) {
        self.rows = rows
        self.kept = kept
        self.over = over
        self.between = between
        self.under = under
    }
}

/// A place in a list, told by a row and how far under the row's start it is.
public struct RowAnchor: Equatable, Sendable {
    public var row: Int
    public var under: CGFloat

    public init(row: Int, under: CGFloat) {
        self.row = row
        self.under = under
    }
}
