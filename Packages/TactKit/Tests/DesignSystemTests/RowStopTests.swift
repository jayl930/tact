import SwiftUI
import Testing
@testable import DesignSystem

/// Which row to scroll to for a row to stop where it is asked to. The row itself can only stop wholly in
/// sight or filling what is in sight; cut off at one edge, the gap row at its other edge is scrolled to.
struct RowStopTests {
    private let visible: CGFloat = 600
    private let gap: CGFloat = 18

    private func stop(top: CGFloat, of height: CGFloat) -> (stop: RowStop, top: CGFloat) {
        let stop = RowStop(top: top, of: height, in: visible, gap: gap)
        return (stop, stop.top(of: height, in: visible, gap: gap))
    }

    /// Wholly in sight, or filling what is in sight, the row is scrolled to itself.
    @Test func aRowThatCanStopThereIsScrolledToItself() {
        let short = stop(top: 120, of: 100)
        #expect(short.stop.row == .itself)
        #expect(abs(short.top - 120) < 0.0001)
        let tall = stop(top: -300, of: 1500)
        #expect(tall.stop.row == .itself)
        #expect(abs(tall.top + 300) < 0.0001)
    }

    /// Starting in sight and ending below it, the gap over it is wholly in sight.
    @Test func aRowCutOffBelowStopsByTheGapOverIt() {
        for height in [500, 900, 1500] as [CGFloat] {
            let cut = stop(top: 200, of: height)
            #expect(cut.stop.row == .gapOver)
            #expect(abs(cut.stop.anchor.y - 182 / 582) < 0.0001)
            #expect(abs(cut.top - 200) < 0.0001)
        }
    }

    /// Starting above what is in sight and ending in it, the gap under it is wholly in sight.
    @Test func aRowCutOffAboveStopsByTheGapUnderIt() {
        for height in [300, 900, 1500] as [CGFloat] {
            let cut = stop(top: 250 - height, of: height)
            #expect(cut.stop.row == .gapUnder)
            #expect(abs(cut.stop.anchor.y - 250 / 582) < 0.0001)
            #expect(abs(cut.top - (250 - height)) < 0.0001)
        }
    }

    /// The gap over a row that starts nearer the top than a gap is high is cut off too: it stops at the top.
    @Test func aRowStartingJustUnderTheTopStopsAGapsHeightUnderIt() {
        let cut = stop(top: 10, of: 900)
        #expect(cut.stop.row == .gapOver)
        #expect(cut.stop.anchor.y == 0)
        #expect(cut.top == 18)
    }

    /// The gap under a row that ends nearer the end than a gap is high is cut off too: the row's end stops there.
    @Test func aRowEndingJustOverTheEndStopsWithItsEndThere() {
        let tall = stop(top: -310, of: 900)
        #expect(tall.stop.row == .itself)
        #expect(tall.top == -300)
        let short = stop(top: -5, of: 595)
        #expect(short.stop.row == .itself)
        #expect(short.top == 0)
    }

    /// Wherever some of the row is in sight, it stops where asked or lower by less than a gap, never higher.
    @Test func aRowNeverStopsHigherThanAskedOrAGapLower() {
        for height in stride(from: 20, through: 2000, by: 37) as StrideThrough<CGFloat> {
            for top in stride(from: 1 - height, through: visible - 1, by: 7) {
                let low = stop(top: top, of: height).top - top
                #expect(low > -0.0001 && low < gap, "top \(top), height \(height): \(low) lower")
            }
        }
    }

    /// A row as tall as what is in sight has one place, and the gaps beside it take the others.
    @Test func aRowAsTallAsWhatIsInSightStopsByItsGaps() {
        #expect(stop(top: 0, of: 600).stop.row == .itself)
        let lower = stop(top: 30, of: 600)
        #expect(lower.stop.row == .gapOver)
        #expect(abs(lower.top - 30) < 0.0001)
        let higher = stop(top: -30, of: 600)
        #expect(higher.stop.row == .gapUnder)
        #expect(abs(higher.top + 30) < 0.0001)
    }
}
