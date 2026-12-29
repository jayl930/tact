import CoreGraphics
import Testing
@testable import DesignSystem

/// The row over a scrolled text: gone while the user reads on, back with a small scroll up.
struct ScrollFoldTests {
    /// Scrolled by the user to each place in turn, in a text that can be scrolled 1000.
    private func scrolled(_ places: [CGFloat], end: CGFloat = 1_000) -> ScrollFold {
        var fold = ScrollFold()
        for place in places {
            fold.moved(to: place, end: end, byUser: true)
        }
        return fold
    }

    @Test func itFoldsOnTheWayDown() {
        #expect(!ScrollFold().folded)
        #expect(scrolled([20, 40]).folded)
        // Far enough in one go, but still too near the top.
        #expect(!scrolled([20, 30]).folded)
    }

    @Test func aSmallScrollUpOpensItAgain() {
        #expect(scrolled([200, 186]).folded)
        #expect(!scrolled([200, 185]).folded)
        #expect(!scrolled([200, 195, 190, 185]).folded)
    }

    /// Up 10, down 1 and up 10 is not 20 up.
    @Test func turningRoundStartsOver() {
        #expect(scrolled([200, 190, 191, 181]).folded)
        #expect(!scrolled([200, 180, 194]).folded)
        #expect(scrolled([200, 180, 195]).folded)
    }

    @Test func atTheTopItIsAlwaysOpen() {
        // Down to 40 folds it, and the 13 up to 27 leave it folded.
        #expect(scrolled([40, 27]).folded)
        #expect(!scrolled([40, 7]).folded)
        var fold = scrolled([40])
        fold.moved(to: 0, end: 1_000, byUser: false)
        #expect(!fold.folded)
    }

    /// Past an end the text bounces back by itself, which is no scroll the other way.
    @Test func bouncingAtTheEndsDoesNotCount() {
        #expect(scrolled([1_000, 1_060, 1_000]).folded)
        #expect(!scrolled([0, -60, 0]).folded)
        #expect(!scrolled([50, 80], end: -20).folded)
    }

    @Test func beingSentSomewhereDoesNotCount() {
        var fold = ScrollFold()
        fold.moved(to: 500, end: 1_000, byUser: false)
        #expect(!fold.folded)
        // Only what the user scrolled from there.
        fold.moved(to: 510, end: 1_000, byUser: true)
        #expect(!fold.folded)
        fold.moved(to: 515, end: 1_000, byUser: true)
        #expect(fold.folded)
        fold.moved(to: 100, end: 1_000, byUser: false)
        #expect(fold.folded)
    }

    @Test func openedItTakesANewScrollToFold() {
        var fold = scrolled([200])
        fold.open()
        #expect(!fold.folded)
        fold.moved(to: 210, end: 1_000, byUser: true)
        #expect(!fold.folded)
        fold.moved(to: 215, end: 1_000, byUser: true)
        #expect(fold.folded)
    }
}
