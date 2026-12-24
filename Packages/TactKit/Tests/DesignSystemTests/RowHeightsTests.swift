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

    /// The first row, made shorter: every row under it starts higher.
    @Test func aRowMadeShorterMovesTheRowsUnderItUp() {
        var list = rows([39, 39, 39])
        let change = list.set(13, of: 0)
        #expect(change == -26)
        #expect(list.top(of: 0) == 18)
        #expect(list.top(of: 1) == 49)
        #expect(list.top(of: 2) == 106)
        #expect(list.top(of: 3) == 163)
        #expect(list.total == 169)
    }

    /// No row is under it: only where the list ends moves.
    @Test func theLastRowGivenAnotherHeightMovesOnlyTheEnd() {
        var list = rows([39, 39])
        let change = list.set(65, of: 1)
        #expect(change == 26)
        #expect(list.top(of: 1) == 75)
        #expect(list.top(of: 2) == 158)
        #expect(list.total == 164)
    }

    @Test func aRowGivenAHeightAndItsOldOneAgainIsAsItWas() {
        var list = rows([39, 39])
        let before = list
        list.set(65.5, of: 0)
        list.set(39, of: 0)
        #expect(list == before)
    }

    @Test func aListOfOneRow() {
        var list = rows([39])
        #expect(list.top(of: 1) == 75)
        #expect(list.total == 81)
        #expect(list.row(at: -100) == 0)
        #expect(list.row(at: 10_000) == 0)
        #expect(list.rows(from: 500, to: 900) == 0..<1)
        list.set(65, of: 0)
        #expect(list.top(of: 1) == 101)
        #expect(list.total == 107)
    }

    /// As a transcript's text is before it knows how wide its column is: every row is there, with no
    /// height yet.
    @Test func rowsWithoutHeightAreOnlyTheirGaps() {
        var list = rows([0, 0, 0])
        #expect(list.total == 78)
        #expect(list.row(at: 35.9) == 0)
        #expect(list.row(at: 36) == 1)
        #expect(list.rows(from: -120, to: 120) == 0..<3)
        list.set(39, of: 0)
        #expect(list.top(of: 1) == 75)
        #expect(list.total == 117)
    }

    @Test func aListMadeWithNothing() {
        let list = RowHeights()
        #expect(list.total == 0)
        #expect(list.row(at: 0) == nil)
        #expect(list.rows(from: 0, to: 100).isEmpty)
        #expect(list.window(from: -150, to: 750) == RowWindow())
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

    /// Wholly over the list or under it, the nearest row; at one place, the row there; and a range
    /// that ends where a slot starts has that slot's row in it.
    @Test func theRowsBetweenTwoPlacesAtTheEdges() {
        let list = rows(Array(repeating: 39, count: 100))
        #expect(list.rows(from: -500, to: -100) == 0..<1)
        #expect(list.rows(from: 9_000, to: 9_600) == 99..<100)
        #expect(list.rows(from: 300, to: 300) == 4..<5)
        #expect(list.rows(from: 588, to: 702) == 10..<13)
    }

    @Test func aPlaceIsFoundAfterARowWasGivenAnotherHeight() {
        var list = rows([39, 39, 39, 39])
        list.set(65, of: 1)
        #expect(list.row(at: 157.9) == 1)
        #expect(list.row(at: 158) == 2)
    }

    // MARK: What is drawn

    /// 100 rows of 39 in slots of 57. With 2,000 to 2,600 in sight and 150 around it: every row with
    /// any of its slot from 1,850 to 2,750, and room for the 32 rows over them and the 52 under.
    @Test func theRowsNearWhatIsInSightAreDrawnBetweenRoomForTheRest() {
        let window = long.window(from: 1_850, to: 2_750)
        #expect(window == RowWindow(rows: 32..<48, over: 1_842, under: 2_970))
        // The room and the rows' slots together are as long as the list.
        let drawn: CGFloat = 16 * 57
        #expect(window.over + drawn + window.under == long.total)
    }

    @Test func atTheListsStartAndEndTheRoomIsOnlyWhatIsAroundTheRows() {
        #expect(long.window(from: -150, to: 750) == RowWindow(rows: 0..<13, over: 18, under: 4_965))
        #expect(long.window(from: 4_974, to: 5_874) == RowWindow(rows: 86..<100, over: 4_920, under: 6))
    }

    /// A row that is typed in stays drawn when it is scrolled away, with room between it and the others.
    @Test func aKeptRowIsDrawnWhereverItIs() {
        let over = long.window(from: 1_850, to: 2_750, keeping: 3)
        #expect(over == RowWindow(rows: 32..<48, kept: 3, over: 189, between: 1_596, under: 2_970))
        let under = long.window(from: 1_850, to: 2_750, keeping: 90)
        #expect(under == RowWindow(rows: 32..<48, kept: 90, over: 1_842, between: 2_394, under: 519))
        let slots: CGFloat = 17 * 57
        #expect(over.over + over.between + slots + over.under == long.total)
        #expect(under.over + under.between + slots + under.under == long.total)
    }

    @Test func aKeptRowNextToTheOthersHasNoRoomBetween() {
        #expect(long.window(from: 1_850, to: 2_750, keeping: 31)
            == RowWindow(rows: 32..<48, kept: 31, over: 1_785, under: 2_970))
        #expect(long.window(from: 1_850, to: 2_750, keeping: 48)
            == RowWindow(rows: 32..<48, kept: 48, over: 1_842, under: 2_913))
        #expect(long.window(from: 1_850, to: 2_750, keeping: 0)
            == RowWindow(rows: 32..<48, kept: 0, over: 18, between: 1_767, under: 2_970))
        #expect(long.window(from: 1_850, to: 2_750, keeping: 99)
            == RowWindow(rows: 32..<48, kept: 99, over: 1_842, between: 2_907, under: 6))
    }

    /// One that is drawn anyway, or that the list doesn't have, changes nothing.
    @Test func aKeptRowAmongTheOthersIsOnlyOneOfThem() {
        let plain = long.window(from: 1_850, to: 2_750)
        #expect(long.window(from: 1_850, to: 2_750, keeping: 40) == plain)
        #expect(long.window(from: 1_850, to: 2_750, keeping: 100) == plain)
        #expect(long.window(from: 1_850, to: 2_750, keeping: -1) == plain)
    }

    // MARK: Rows that stay

    /// Rows have to be drawn from 1,850 to 2,750, and may stay from 1,400 to 3,200.
    @Test func rowsThatAreDrawnStayWhileTheyAreNear() {
        #expect(long.window(from: 1_850, to: 2_750, staying: 20..<40, within: 450)
            == RowWindow(rows: 24..<48, over: 1_386, under: 2_970))
        #expect(long.window(from: 1_850, to: 2_750, staying: 30..<60, within: 450)
            == RowWindow(rows: 30..<56, over: 1_728, under: 2_514))
        #expect(long.window(from: 1_850, to: 2_750, staying: 10..<90, within: 450)
            == RowWindow(rows: 24..<56, over: 1_386, under: 2_514))
    }

    @Test func withoutReachOnlyWhatHasToBeDrawnIs() {
        #expect(long.window(from: 1_850, to: 2_750, staying: 20..<60) == long.window(from: 1_850, to: 2_750))
    }

    /// As after a jump: staying, they would have the rows between them and the place drawn too, or leave a hole there.
    @Test func rowsThatNoneOfHasToBeDrawnDontStay() {
        let plain = long.window(from: 1_850, to: 2_750)
        #expect(long.window(from: 1_850, to: 2_750, staying: 0..<10, within: 450) == plain)
        #expect(long.window(from: 1_850, to: 2_750, staying: 50..<60, within: 450) == plain)
        #expect(long.window(from: 1_850, to: 2_750, staying: 60..<80, within: 450) == plain)
        #expect(long.window(from: 1_850, to: 2_750, staying: 0..<0, within: 450) == plain)
    }

    /// Within any distance every row that is drawn stays, but none that the list no longer has.
    @Test func withinAnyDistanceEveryDrawnRowStays() {
        #expect(long.window(from: 1_850, to: 2_750, staying: 10..<90, within: .infinity)
            == RowWindow(rows: 10..<90, over: 588, under: 576))
        #expect(long.window(from: 4_974, to: 5_874, staying: 80..<120, within: .infinity)
            == RowWindow(rows: 80..<100, over: 4_578, under: 6))
    }

    @Test func aKeptRowIsDrawnBesideTheOnesThatStay() {
        #expect(long.window(from: 1_850, to: 2_750, keeping: 3, staying: 20..<40, within: 450)
            == RowWindow(rows: 24..<48, kept: 3, over: 189, between: 1_140, under: 2_970))
        // One that stays anyway is only one of them.
        #expect(long.window(from: 1_850, to: 2_750, keeping: 26, staying: 20..<40, within: 450)
            == RowWindow(rows: 24..<48, over: 1_386, under: 2_970))
    }

    // MARK: Keeping a place

    /// Rows of 39, 951 and 39: the first ends at 57, the second at 1,026.
    @Test func aRowOverAPlaceThatGrowsIsAnsweredByScrollingAsFar() {
        let list = rows([39, 951, 39])
        #expect(list.end(of: 0) == 57)
        #expect(list.end(of: 1) == 1_026)
        #expect(list.hold(at: 100, when: 0, becomes: 65) == 26)
        #expect(list.hold(at: 1_200, when: 1, becomes: 900) == -51)
        // Ending just where the place is, give or take what a scroll view rounds to.
        #expect(list.hold(at: 56.6, when: 0, becomes: 65) == 26)
    }

    /// It is in sight there: what follows it moves as it grows, as it should.
    @Test func aRowThatReachesUnderThePlaceIsNotAnswered() {
        let list = rows([39, 951, 39])
        #expect(list.hold(at: 56.4, when: 0, becomes: 65) == 0)
        #expect(list.hold(at: 500, when: 1, becomes: 900) == 0)
    }

    @Test func aPlaceIsToldByItsRowAndHowFarUnderTheRowsStartItIs() {
        let list = rows([39, 951, 39])
        #expect(list.anchor(at: 500) == RowAnchor(row: 1, under: 425))
        #expect(list.anchor(at: 1_060) == RowAnchor(row: 2, under: 16))
        // Over the first row, in the room before it.
        #expect(list.anchor(at: -5) == RowAnchor(row: 0, under: -23))
        #expect(rows([]).anchor(at: 40) == nil)
    }

    /// The rows over it grew by 26 and shrank by 51: it is 25 higher, and still 16 into its row.
    @Test func anAnchorIsTheSamePlaceAfterRowsOverItChanged() {
        var list = rows([39, 951, 39])
        let anchor = list.anchor(at: 1_060)
        list.set(65, of: 0)
        list.set(900, of: 1)
        #expect(anchor.flatMap { list.place(of: $0) } == 1_035)
        #expect(list.place(of: RowAnchor(row: 0, under: -8)) == 10)
        #expect(list.place(of: RowAnchor(row: 3, under: 0)) == nil)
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

    /// The middle's edges are half a point wider than 180 to 420, for a place that was brought there.
    @Test func theMiddleEndsHalfAPointPastItsEdges() {
        #expect(long.aim(at: 2_420, from: 2_000, visible: 600, middle: middle) == nil)
        #expect(long.aim(at: 2_420.4, from: 2_000, visible: 600, middle: middle) == nil)
        #expect(long.aim(at: 2_420.5, from: 2_000, visible: 600, middle: middle) == 2_240.5)
        #expect(long.aim(at: 2_179.5, from: 2_000, visible: 600, middle: middle) == nil)
        #expect(long.aim(at: 2_179, from: 2_000, visible: 600, middle: middle) == 1_999)
    }

    /// Told a place past its end, as it can be while it is on its way: it goes to its end.
    @Test func aListPastItsEndGoesBackToIt() {
        #expect(long.aim(at: 5_700, from: 9_000, visible: 600, middle: middle) == 5_124)
    }

    @Test func aListShorterThanWhatIsInSightIsNeverScrolled() {
        #expect(rows([39, 39]).aim(at: 100, from: 0, visible: 600, middle: middle) == nil)
    }
}
