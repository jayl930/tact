import SwiftUI
import Testing
@testable import DesignSystem

/// Where a scroll to a view can stop it. An anchor lines up the same point of the view and of the scroll
/// view, which leaves two kinds of place it can reach: the view wholly in sight, or filling what is in sight.
struct ScrollStopTests {
    /// A short view can stop anywhere it is wholly in sight.
    @Test func aViewWhollyInSightStopsWhereAsked() {
        let stop = ScrollStop(top: 120, of: 100, in: 600)
        #expect(stop.exact)
        #expect(abs(stop.anchor.y - 0.24) < 0.0001)
        #expect(abs(stop.top(of: 100, in: 600) - 120) < 0.0001)
    }

    /// A tall one can stop anywhere it fills what is in sight, its top above and its end below.
    @Test func aViewThatFillsWhatIsInSightStopsWhereAsked() {
        let stop = ScrollStop(top: -300, of: 1500, in: 600)
        #expect(stop.exact)
        #expect(abs(stop.top(of: 1500, in: 600) + 300) < 0.0001)
    }

    /// At the scroll view's top or end it is still wholly in sight, or still fills it.
    @Test func theEdgesAreStillExact() {
        #expect(ScrollStop(top: 0, of: 100, in: 600).exact)
        #expect(ScrollStop(top: 0, of: 100, in: 600).anchor.y == 0)
        #expect(ScrollStop(top: 500, of: 100, in: 600).exact)
        #expect(ScrollStop(top: 500, of: 100, in: 600).anchor.y == 1)
        #expect(ScrollStop(top: -900, of: 1500, in: 600).exact)
        #expect(ScrollStop(top: -900, of: 1500, in: 600).anchor.y == 1)
    }

    /// Starting in sight and ending below it: the nearest is with its end at the scroll view's.
    @Test func aViewCutOffBelowStopsWithItsEndInSight() {
        let stop = ScrollStop(top: 200, of: 500, in: 600)
        #expect(!stop.exact)
        #expect(stop.anchor.y == 1)
        #expect(stop.top(of: 500, in: 600) == 100)
    }

    /// Ending in sight and starting above it: the nearest is with its top at the scroll view's.
    @Test func aViewCutOffAboveStopsWithItsTopInSight() {
        let stop = ScrollStop(top: -50, of: 300, in: 600)
        #expect(!stop.exact)
        #expect(stop.anchor.y == 0)
        #expect(stop.top(of: 300, in: 600) == 0)
    }

    /// A tall view can't start in sight, or end in it: it stops with that edge at the scroll view's.
    @Test func aTallViewStopsWithTheEdgeThatWasInSightAtTheScrollViews() {
        let starts = ScrollStop(top: 50, of: 900, in: 600)
        #expect(!starts.exact)
        #expect(starts.top(of: 900, in: 600) == 0)
        let ends = ScrollStop(top: -500, of: 900, in: 600)
        #expect(!ends.exact)
        #expect(ends.top(of: 900, in: 600) == -300)
    }

    /// As tall as what is in sight, it has one place only.
    @Test func aViewAsTallAsWhatIsInSightHasOnePlace() {
        #expect(ScrollStop(top: 0, of: 600, in: 600).exact)
        #expect(!ScrollStop(top: 30, of: 600, in: 600).exact)
        #expect(ScrollStop(top: 30, of: 600, in: 600).top(of: 600, in: 600) == 0)
    }
}
