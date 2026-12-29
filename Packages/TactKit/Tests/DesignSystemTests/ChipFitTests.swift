import CoreGraphics
import Testing
@testable import DesignSystem

/// Chips on one line, 6 apart, with a "+N" that takes 40.
struct ChipFitTests {
    private func shown(_ widths: [CGFloat], in available: CGFloat, keeping: Int? = nil) -> [Int] {
        ChipFit.shown(widths, in: available, spacing: 6, more: 40, keeping: keeping)
    }

    @Test func allAreShownWhenTheyFit() {
        // 100 + 6 + 100 + 6 + 100.
        #expect(shown([100, 100, 100], in: 312) == [0, 1, 2])
        #expect(shown([100, 100, 100], in: 312, keeping: 2) == [0, 1, 2])
        #expect(shown([], in: 312).isEmpty)
    }

    /// Two and the "+1" take 252.
    @Test func theOnesThatDoNotFitLeaveRoomForTheCount() {
        #expect(shown([100, 100, 100], in: 311) == [0, 1])
        #expect(shown([100, 100, 100], in: 252) == [0, 1])
        #expect(shown([100, 100, 100], in: 251) == [0])
    }

    @Test func thereIsAlwaysOne() {
        #expect(shown([100, 100], in: 50) == [0])
        #expect(shown([100, 100], in: 50, keeping: 1) == [1])
    }

    @Test func allAreShownWhileTheWidthIsNotKnown() {
        #expect(shown([100, 100, 100], in: 0) == [0, 1, 2])
        #expect(shown([100, 100, 100], in: -1, keeping: 1) == [0, 1, 2])
    }

    @Test func thePickedOneTakesThePlaceOfTheLast() {
        #expect(shown([100, 100, 100, 100], in: 260) == [0, 1])
        #expect(shown([100, 100, 100, 100], in: 260, keeping: 3) == [0, 3])
        // One that is shown anyway changes nothing, nor does one that isn't there.
        #expect(shown([100, 100, 100, 100], in: 260, keeping: 1) == [0, 1])
        #expect(shown([100, 100, 100, 100], in: 260, keeping: 9) == [0, 1])
    }

    @Test func aWidePickedOneTakesThePlaceOfSeveral() {
        // With the first before it, 50 + 6 + 160 and the 46 of the count are 262.
        #expect(shown([50, 50, 50, 160], in: 262) == [0, 1, 2])
        #expect(shown([50, 50, 50, 160], in: 262, keeping: 3) == [0, 3])
        #expect(shown([50, 50, 50, 160], in: 261, keeping: 3) == [3])
    }
}
