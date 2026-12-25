import CoreGraphics
import DesignSystem
import Testing

struct GroupHeightsTests {
    /// 0-136: a heading and two rows; 136-204: a heading and one low row; 204-396: a heading and three rows.
    private let list = GroupHeights([[50, 50], [32], [50, 50, 56]], heading: 36, trail: 12)

    @Test func theListIsAsLongAsItsHeadingsAndRows() {
        #expect(list.total == CGFloat(136 + 68 + 192 + 12))
        #expect(list.top(of: 0, in: 0) == 36)
        #expect(list.top(of: 1, in: 0) == 86)
        #expect(list.top(of: 0, in: 1) == 172)
        #expect(list.top(of: 2, in: 2) == 340)
    }

    @Test func onlyTheGroupsAndRowsNearAPlaceAreDrawn() {
        #expect(list.slices(from: 90, to: 180) == [GroupSlice(group: 0, rows: 1..<2), GroupSlice(group: 1, rows: 0..<1)])
        #expect(list.slices(from: 300, to: 330) == [GroupSlice(group: 2, rows: 1..<2)])
        #expect(list.slices(from: -500, to: 5_000).map(\.rows) == [0..<2, 0..<1, 0..<3])
        #expect(GroupHeights([], heading: 36).slices(from: 0, to: 500).isEmpty)
    }

    @Test func aRowInSightIsLeftWhereItIs() {
        #expect(list.reveal(1, in: 0, from: 50, visible: 200) == nil)
        #expect(list.reveal(0, in: 1, from: 4, visible: 200) == nil)
    }

    @Test func aRowAboveGoesUnderTheHeading() {
        #expect(list.reveal(0, in: 1, from: 150, visible: 200) == 136)
        #expect(list.reveal(0, in: 0, from: 150, visible: 200) == 0)
    }

    @Test func aRowBelowGoesToTheBottomOrTheListsEnd() {
        #expect(list.reveal(0, in: 2, from: 0, visible: 200) == 90)
        #expect(list.reveal(2, in: 2, from: 0, visible: 200) == 196)
        #expect(list.reveal(2, in: 2, from: 0, visible: 60) == 304)
    }

    @Test func thousandsOfRowsAreFoundByTheirPlace() {
        let long = GroupHeights(Array(repeating: Array(repeating: 52, count: 100), count: 50), heading: 36)
        for (group, row) in [(0, 0), (7, 99), (31, 42), (49, 99)] {
            let top = long.top(of: row, in: group)
            #expect(long.slices(from: top + 1, to: top + 2) == [GroupSlice(group: group, rows: row..<row + 1)])
        }
    }
}
