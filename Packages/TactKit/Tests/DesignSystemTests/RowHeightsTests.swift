import CoreGraphics
import Testing
@testable import DesignSystem

/// A list that is told how tall its rows are: where each starts, how long it all is, and which rows are
/// at a place, as a transcript's text has them (18 over the first paragraph and under each, 6 more at the end).
struct RowHeightsTests {
    private func rows(_ heights: [CGFloat]) -> RowHeights {
        RowHeights(heights, lead: 18, gap: 18, trail: 6)
    }

    @Test func aRowStartsUnderTheRowsAndGapsBeforeIt() {
        let list = rows([39, 951, 39])
        #expect(list.count == 3)
        // 18 over the first row, then each row and the 18 under it.
        #expect(list.top(of: 0) == 18)
        #expect(list.top(of: 1) == 75)
        #expect(list.top(of: 2) == 1_044)
        #expect(list[1] == 951)
    }

    /// The room over the first row, every row with its gap, and what follows the last gap.
    @Test func theListIsAsLongAsItsRowsAndTheRoomAroundThem() {
        let list = rows([39, 951, 39])
        #expect(list.top(of: 3) == 1_101)
        #expect(list.total == 1_107)
    }

    @Test func aListWithoutRowsIsOnlyTheRoomAroundThem() {
        let list = rows([])
        #expect(list.isEmpty)
        #expect(list.total == 24)
        #expect(list.row(at: 0) == nil)
        #expect(list.rows(from: -100, to: 500).isEmpty)
    }

    /// The rows under it start lower by what it grew, and the list is longer by as much.
    @Test func aRowGivenAnotherHeightMovesTheRowsUnderIt() {
        var list = rows([39, 39, 39, 39])
        // 18, 75, 132, 189, and 246 where a fifth row would start; 252 long.
        let change = list.set(65, of: 1)
        #expect(change == 26)
        #expect(list[1] == 65)
        #expect(list.top(of: 0) == 18)
        #expect(list.top(of: 1) == 75)
        #expect(list.top(of: 2) == 158)
        #expect(list.top(of: 4) == 272)
        #expect(list.total == 278)
    }

    @Test func aRowGivenTheHeightItHasChangesNothing() {
        var list = rows([39, 39])
        let before = list
        let change = list.set(39, of: 0)
        #expect(change == 0)
        #expect(list == before)
    }

    /// Set row by row, the list is the same as one made with those heights.
    @Test func settingHeightsGivesTheSameListAsStartingWithThem() {
        var list = rows(Array(repeating: 39, count: 40))
        let heights = (0..<40).map { row -> CGFloat in
            row.isMultiple(of: 3) ? 951 : 65
        }
        for (row, height) in heights.enumerated() {
            list.set(height, of: row)
        }
        #expect(list == rows(heights))
    }

    /// A row's slot is the row and the gap under it. The room over the first row is the first row's,
    /// and whatever is under the last row is the last row's.
    @Test func aPlaceIsInTheSlotOfTheRowItIsAtOrUnder() {
        let list = rows([39, 951, 39])
        #expect(list.row(at: -40) == 0)
        #expect(list.row(at: 0) == 0)
        #expect(list.row(at: 18) == 0)
        #expect(list.row(at: 74.5) == 0)
        #expect(list.row(at: 75) == 1)
        #expect(list.row(at: 600) == 1)
        #expect(list.row(at: 1_043.5) == 1)
        #expect(list.row(at: 1_044) == 2)
        #expect(list.row(at: 1_107) == 2)
        #expect(list.row(at: 99_999) == 2)
    }

    @Test func theRowAtAPlaceIsFoundAmongManyRows() {
        let heights = (0..<3_000).map { row -> CGFloat in
            let lines = row % 7
            return CGFloat(39 + lines * 26)
        }
        let list = rows(heights)
        for row in stride(from: 0, to: 3_000, by: 37) {
            let top = list.top(of: row)
            let end: CGFloat = top + heights[row]
            #expect(list.row(at: top) == row)
            // The last point of the gap under it.
            #expect(list.row(at: end + 17) == row)
            #expect(list.row(at: top - 1) == max(0, row - 1))
        }
    }

    /// What is in sight, with some way around it: every row that has any of its slot there.
    @Test func theRowsBetweenTwoPlacesAreThoseWithAnyOfTheirSlotThere() {
        let list = rows(Array(repeating: 39, count: 100))
        // Slots are 57 high, the first from 18: the eleventh row's is from 588 to 645.
        #expect(list.rows(from: 0, to: 75) == 0..<2)
        #expect(list.rows(from: 588, to: 701) == 10..<12)
        #expect(list.rows(from: 618, to: 619) == 10..<11)
        #expect(list.rows(from: -500, to: 100_000) == 0..<100)
        #expect(list.rows(from: 5_723, to: 6_600) == 99..<100)
    }

    @Test func theRowsBetweenTwoPlacesDoNotDependOnTheirOrder() {
        let list = rows(Array(repeating: 39, count: 100))
        #expect(list.rows(from: 900, to: 300) == list.rows(from: 300, to: 900))
    }

    // MARK: Scrolling

    /// 100 rows of 39: 5,724 long. With 600 in sight it can be scrolled from 0 to 5,124.
    private var long: RowHeights { rows(Array(repeating: 39, count: 100)) }
    private let middle: ClosedRange<CGFloat> = 0.3...0.7

    @Test func aListStopsBetweenItsStartAndWhereItsEndIsInSight() {
        #expect(long.stop(-40, visible: 600) == 0)
        #expect(long.stop(2_000, visible: 600) == 2_000)
        #expect(long.stop(9_000, visible: 600) == 5_124)
        // Shorter than what is in sight, it stays at its start.
        #expect(rows([39, 39]).stop(100, visible: 600) == 0)
    }

    /// From 30 to 70 % of what is in sight: 180 to 420 under where the list is scrolled to.
    @Test func aPlaceInTheMiddleOfWhatIsInSightIsLeftAlone() {
        for place in [2_181, 2_300, 2_419] as [CGFloat] {
            #expect(long.aim(at: place, from: 2_000, visible: 600, middle: middle) == nil)
        }
    }

    @Test func aPlaceThatLeftTheMiddleIsBroughtToWhereTheMiddleStarts() {
        // Under the middle, as the line being played is when it gets to the last third.
        #expect(long.aim(at: 2_440, from: 2_000, visible: 600, middle: middle) == 2_260)
        // Over the middle, and over what is in sight.
        #expect(long.aim(at: 2_100, from: 2_000, visible: 600, middle: middle) == 1_920)
        #expect(long.aim(at: 1_000, from: 2_000, visible: 600, middle: middle) == 820)
        // Far away is no different: the list goes there in the same way.
        #expect(long.aim(at: 4_000, from: 200, visible: 600, middle: middle) == 3_820)
    }

    /// Brought there, it is 180 under the top, give or take what a scroll view rounds a place to.
    @Test func aPlaceBroughtToWhereTheMiddleStartsIsLeftAlone() {
        #expect(long.aim(at: 2_180, from: 2_000, visible: 600, middle: middle) == nil)
        #expect(long.aim(at: 2_180, from: 2_000.4, visible: 600, middle: middle) == nil)
        #expect(long.aim(at: 2_180, from: 1_999.6, visible: 600, middle: middle) == nil)
        #expect(long.aim(at: 2_180, from: 2_001, visible: 600, middle: middle) == 2_000)
    }

    /// Near the list's start or end the place can't be brought to where the middle starts: the list
    /// goes as far as it can, and stays when it is there.
    @Test func aPlaceNearTheStartOrEndBringsTheListAsFarAsItGoes() {
        #expect(long.aim(at: 60, from: 900, visible: 600, middle: middle) == 0)
        #expect(long.aim(at: 60, from: 0, visible: 600, middle: middle) == nil)
        #expect(long.aim(at: 5_700, from: 900, visible: 600, middle: middle) == 5_124)
        #expect(long.aim(at: 5_700, from: 5_124, visible: 600, middle: middle) == nil)
    }

    @Test func nothingIsAimedAtBeforeTheListKnowsHowMuchIsInSight() {
        #expect(long.aim(at: 4_000, from: 0, visible: 0, middle: middle) == nil)
    }
}
