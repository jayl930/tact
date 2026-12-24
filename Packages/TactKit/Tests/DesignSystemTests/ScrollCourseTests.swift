import CoreGraphics
import Testing
@testable import DesignSystem

/// Where a list is on its way to after it was sent somewhere, as a transcript's text is: a scroll of
/// 250 ms, with 100 ms to spare.
struct ScrollCourseTests {
    private let start = ContinuousClock.now
    private let scroll: Duration = .milliseconds(250)

    /// A moment so many milliseconds after the start.
    private func at(_ milliseconds: Int) -> ScrollCourse.Instant {
        start.advanced(by: .milliseconds(milliseconds))
    }

    @Test func aListThatWasSentNowhereIsNotOnItsWay() {
        var course = ScrollCourse()
        #expect(course.going(at: at(0)) == nil)
        let reached = course.reached(2_000, at: at(10))
        #expect(!reached)
    }

    /// Sent to 3,000: it is on its way there from that moment, through every place on the way, until
    /// it says that it is there.
    @Test func aListIsOnItsWayUntilItIsThere() {
        var course = ScrollCourse()
        course.sent(to: 3_000, lasting: scroll, at: at(1_000))
        #expect(course.going(at: at(1_000)) == 3_000)
        let passing = course.reached(2_200, at: at(1_050))
        #expect(!passing)
        #expect(course.going(at: at(1_050)) == 3_000)
        let there = course.reached(3_000, at: at(1_250))
        #expect(there)
        #expect(course.going(at: at(1_251)) == nil)
        // Said again, it is not arriving again.
        let again = course.reached(3_000, at: at(1_260))
        #expect(!again)
    }

    /// A scroll view rounds a place to its own pixels, which is never more than half a point off. From
    /// further away the list is still on its way.
    @Test func aPlaceWithinHalfAPointIsThere() {
        var course = ScrollCourse()
        course.sent(to: 2_600, lasting: scroll, at: at(1_000))
        let short = course.reached(2_598.9, at: at(1_200))
        #expect(!short)
        let close = course.reached(2_600.8, at: at(1_220))
        #expect(!close)
        let there = course.reached(2_600.4, at: at(1_240))
        #expect(there)
    }

    /// Sent somewhere else 140 ms later: passing the first place is not arriving, and the list is on
    /// its way to the second from the moment it was sent there.
    @Test func aSecondScrollTakesTheFirstOnesPlace() {
        var course = ScrollCourse()
        course.sent(to: 3_000, lasting: scroll, at: at(1_000))
        course.sent(to: 2_600, lasting: scroll, at: at(1_140))
        #expect(course.going(at: at(1_150)) == 2_600)
        let passing = course.reached(3_000, at: at(1_160))
        #expect(!passing)
        // The second one has its own time.
        #expect(course.going(at: at(1_489)) == 2_600)
        let there = course.reached(2_600, at: at(1_390))
        #expect(there)
    }

    /// A scroll that stops short, or never starts, is over when its time is, with some to spare.
    @Test func aScrollIsOverWhenItsTimeIs() {
        var course = ScrollCourse()
        course.sent(to: 3_000, lasting: scroll, at: at(1_000))
        #expect(course.going(at: at(1_349)) == 3_000)
        #expect(course.going(at: at(1_350)) == nil)
        // Getting there after that is no longer arriving.
        let late = course.reached(3_000, at: at(1_400))
        #expect(!late)
    }

    /// With Reduce Motion the list is put where it is sent, and says so within a frame or two.
    @Test func aListSentWithoutAMovementHasOnlyTheTimeToSpare() {
        var course = ScrollCourse()
        course.sent(to: 3_000, lasting: .zero, at: at(1_000))
        #expect(course.going(at: at(1_099)) == 3_000)
        #expect(course.going(at: at(1_100)) == nil)
        let there = course.reached(3_000, at: at(1_016))
        #expect(there)
    }

    /// A quarter of the speed: the scroll takes a second, and the list is on its way for all of it.
    @Test func aSlowerScrollIsOnItsWayForLonger() {
        var course = ScrollCourse()
        course.sent(to: 3_000, lasting: .seconds(1), at: at(1_000))
        #expect(course.going(at: at(2_050)) == 3_000)
        #expect(course.going(at: at(2_100)) == nil)
    }

    @Test func aListTheUserTookIsNoLongerOnItsWay() {
        var course = ScrollCourse()
        course.sent(to: 3_000, lasting: scroll, at: at(1_000))
        course.ended()
        #expect(course.going(at: at(1_050)) == nil)
        let there = course.reached(3_000, at: at(1_060))
        #expect(!there)
    }
}
