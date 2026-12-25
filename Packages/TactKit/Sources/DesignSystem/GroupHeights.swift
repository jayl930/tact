import CoreGraphics

/// `RowHeights` for a list in groups: each group is a heading and its rows, and the groups follow each
/// other without room between. Says where any row is, and what to draw of the list for what is in sight.
public struct GroupHeights: Equatable, Sendable {
    public let heading: CGFloat
    /// Each group's rows, under room for its heading.
    public let groups: [RowHeights]
    /// The groups themselves, each as tall as its heading and all its rows.
    public let table: RowHeights

    /// - Parameters:
    ///   - rows: How tall the rows of each group are.
    ///   - trail: Room under the last group.
    public init(_ rows: [[CGFloat]], heading: CGFloat, trail: CGFloat = 0) {
        self.heading = heading
        groups = rows.map { RowHeights($0, lead: heading) }
        table = RowHeights(groups.map(\.total), trail: trail)
    }

    /// How long the whole list is.
    public var total: CGFloat { table.total }

    /// Where a row starts in the list.
    public func top(of row: Int, in group: Int) -> CGFloat {
        table.top(of: group) + groups[group].top(of: row)
    }

    /// What to draw of the list from `start` to `end`: the groups there, and of each the rows there.
    /// A group is there with its heading alone, too.
    public func slices(from start: CGFloat, to end: CGFloat) -> [GroupSlice] {
        table.rows(from: start, to: end).map { group in
            let top = table.top(of: group)
            return GroupSlice(group: group, rows: groups[group].rows(from: start - top, to: end - top))
        }
    }

    /// Where to scroll the list so that a row is in sight: nil when it is. One that is above, or under the
    /// heading that stays at the top, goes right under that heading; one below goes to the bottom.
    /// - Parameters:
    ///   - from: Where the list is scrolled to.
    ///   - visible: How much of it is in sight.
    public func reveal(_ row: Int, in group: Int, from: CGFloat, visible: CGFloat) -> CGFloat? {
        let top = top(of: row, in: group)
        let bottom = top + groups[group][row]
        if top < from + heading {
            return table.stop(top - heading, visible: visible)
        }
        guard bottom > from + visible else {
            return nil
        }
        // In an area too low for the row and the heading, the row's start counts.
        return table.stop(min(bottom - visible, top - heading), visible: visible)
    }
}

/// A group to draw, and which of its rows.
public struct GroupSlice: Equatable, Sendable {
    public let group: Int
    public let rows: Range<Int>

    public init(group: Int, rows: Range<Int>) {
        self.group = group
        self.rows = rows
    }
}
