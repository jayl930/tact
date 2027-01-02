import Testing
@testable import TactCore

@Suite struct TypingFlowTests {
    /// The key went down at 0 and the pill shows.
    private func held() -> TypingFlow {
        var flow = TypingFlow()
        _ = flow.handle(.keyDown, at: 0)
        _ = flow.handle(.tick, at: 0.1)
        return flow
    }

    /// Tapped at 0 and pressed again at 0.3: on without the key, which is up again.
    private func locked() -> TypingFlow {
        var flow = TypingFlow()
        _ = flow.handle(.keyDown, at: 0)
        _ = flow.handle(.keyUp, at: 0.15)
        _ = flow.handle(.keyDown, at: 0.3)
        _ = flow.handle(.keyUp, at: 0.4)
        return flow
    }

    @Test func listensAtOnceAndShowsAMomentLater() {
        var flow = TypingFlow()
        #expect(flow.isIdle)
        #expect(flow.deadline == nil)
        #expect(flow.handle(.keyDown, at: 10) == [.begin])
        #expect(!flow.isIdle)
        #expect(flow.deadline == 10 + TypingFlow.show)
        #expect(flow.handle(.tick, at: 10.05).isEmpty)
        #expect(flow.handle(.tick, at: 10.1) == [.showListening])
        #expect(flow.deadline == 10 + TypingFlow.longest)
    }

    @Test func lettingGoFinishes() {
        var flow = held()
        #expect(flow.handle(.keyUp, at: 2) == [.finish])
        #expect(flow.isIdle)
        #expect(flow.deadline == nil)
    }

    /// The last words may still be on their way into the text.
    @Test func aPressRightAfterAFinishBeginsAnew() {
        for (end, event) in [(held(), TypingFlow.Event.keyUp), (locked(), TypingFlow.Event.finishRequested)] {
            var flow = end
            #expect(flow.handle(event, at: 2) == [.finish])
            #expect(flow.handle(.keyDown, at: 2.01) == [.begin])
            #expect(flow.deadline == 2.01 + TypingFlow.show)
            #expect(flow.handle(.tick, at: 2.2) == [.showListening])
            #expect(flow.handle(.keyUp, at: 3) == [.finish])
        }
    }

    @Test func knowsWhetherTheKeyIsDown() {
        var flow = TypingFlow()
        #expect(!flow.isHeld)
        _ = flow.handle(.keyDown, at: 0)
        #expect(flow.isHeld)
        _ = flow.handle(.keyUp, at: 0.05)
        #expect(!flow.isHeld)
        _ = flow.handle(.keyDown, at: 0.3)
        #expect(flow.isHeld)
        _ = flow.handle(.keyUp, at: 0.4)
        #expect(!flow.isHeld)
        // This press ends it, so it is down for nothing.
        _ = flow.handle(.keyDown, at: 5)
        #expect(!flow.isHeld)
    }

    @Test func aHoldAsLongAsATapIsNone() {
        var flow = held()
        #expect(flow.handle(.keyUp, at: TypingFlow.tap) == [.finish])
    }

    @Test func aTapAloneIsDroppedSilently() {
        var flow = TypingFlow()
        _ = flow.handle(.keyDown, at: 0)
        #expect(flow.handle(.keyUp, at: 0.0625).isEmpty)
        #expect(flow.deadline == 0.0625 + TypingFlow.again)
        #expect(flow.handle(.tick, at: 0.5) == [.cancel])
        #expect(flow.isIdle)
    }

    @Test func twoTapsKeepItOn() {
        var flow = TypingFlow()
        _ = flow.handle(.keyDown, at: 0)
        #expect(flow.handle(.keyUp, at: 0.05).isEmpty)
        #expect(flow.handle(.keyDown, at: 0.3) == [.showLocked])
        #expect(flow.handle(.keyUp, at: 0.4).isEmpty)
        #expect(!flow.isIdle)
        // The next press ends it, and letting go of that one does nothing.
        #expect(flow.handle(.keyDown, at: 5) == [.finish])
        #expect(flow.isIdle)
        #expect(flow.handle(.keyUp, at: 5.1).isEmpty)
        #expect(flow.isIdle)
    }

    @Test func aSecondPressThatIsHeldKeepsItOnToo() {
        var flow = TypingFlow()
        _ = flow.handle(.keyDown, at: 0)
        _ = flow.handle(.keyUp, at: 0.05)
        _ = flow.handle(.keyDown, at: 0.3)
        #expect(flow.handle(.keyUp, at: 4).isEmpty)
        #expect(flow.handle(.keyDown, at: 5) == [.finish])
    }

    @Test func aSecondPressThatComesTooLateBeginsAnew() {
        var flow = TypingFlow()
        _ = flow.handle(.keyDown, at: 0)
        _ = flow.handle(.keyUp, at: 0.1)
        // The tick between them came late.
        #expect(flow.handle(.keyDown, at: 1) == [.cancel, .begin])
        #expect(flow.deadline == 1 + TypingFlow.show)
    }

    @Test func aLateTickStillShowsFirst() {
        var flow = TypingFlow()
        _ = flow.handle(.keyDown, at: 0)
        #expect(flow.handle(.keyUp, at: 1) == [.showListening, .finish])
    }

    @Test func aShortcutIsNoDictation() {
        for time in [0.05, 0.5, 30] {
            var flow = TypingFlow()
            _ = flow.handle(.keyDown, at: 0)
            #expect(flow.handle(.otherKey, at: time).last == .cancel)
            #expect(flow.isIdle)
            // More of it, and letting go.
            #expect(flow.handle(.otherKey, at: time + 1).isEmpty)
            #expect(flow.handle(.keyUp, at: time + 2).isEmpty)
            #expect(flow.handle(.keyDown, at: time + 3) == [.begin])
        }
    }

    @Test func typingAfterATapDropsIt() {
        var flow = TypingFlow()
        _ = flow.handle(.keyDown, at: 0)
        _ = flow.handle(.keyUp, at: 0.05)
        #expect(flow.handle(.otherKey, at: 0.2) == [.cancel])
    }

    @Test func aShortcutAfterATapIsNoDictation() {
        var flow = TypingFlow()
        _ = flow.handle(.keyDown, at: 0)
        _ = flow.handle(.keyUp, at: 0.05)
        _ = flow.handle(.keyDown, at: 0.3)
        #expect(flow.handle(.otherKey, at: 0.35) == [.cancel])
        #expect(flow.isIdle)
    }

    @Test func otherKeysAreFreeWhileItIsOnByItself() {
        var flow = locked()
        #expect(flow.handle(.otherKey, at: 1).isEmpty)
        #expect(!flow.isIdle)
        #expect(flow.handle(.keyDown, at: 2) == [.finish])
    }

    @Test(arguments: [TypingFlow.Event.escape, .cancelRequested])
    func canBeCancelledAtAnyTime(event: TypingFlow.Event) {
        var tapped = TypingFlow()
        _ = tapped.handle(.keyDown, at: 1.8)
        _ = tapped.handle(.keyUp, at: 1.9)
        for flow in [held(), locked(), tapped] {
            var flow = flow
            #expect(flow.handle(event, at: 2) == [.cancel])
            #expect(flow.isIdle)
            #expect(flow.handle(.keyUp, at: 3).isEmpty)
        }
        // What is finished isn't its to cancel any more.
        var finished = held()
        _ = finished.handle(.keyUp, at: 1)
        for flow in [TypingFlow(), finished] {
            var flow = flow
            #expect(flow.handle(event, at: 2).isEmpty)
            #expect(flow.isIdle)
        }
    }

    /// That it was let go never arrived.
    @Test func aHoldEndsAtItsLongest() {
        var flow = held()
        #expect(flow.handle(.tick, at: TypingFlow.longest - 1).isEmpty)
        #expect(flow.handle(.tick, at: TypingFlow.longest) == [.finish])
        #expect(flow.handle(.keyUp, at: TypingFlow.longest + 1).isEmpty)
    }

    @Test func byItselfItGoesOnForAsLongAsSomebodyTalks() {
        var flow = locked()
        #expect(flow.handle(.speaking(true), at: 1).isEmpty)
        #expect(flow.deadline == nil)
        #expect(flow.handle(.tick, at: 3_600).isEmpty)
        #expect(flow.handle(.speaking(false), at: 3_601).isEmpty)
        #expect(flow.deadline == 3_601 + TypingFlow.quiet)
        #expect(flow.handle(.keyDown, at: 3_610) == [.finish])
    }

    @Test func endsWhenNobodyTalksAnyMore() {
        var flow = locked()
        #expect(flow.handle(.speaking(false), at: 0.5).isEmpty)
        #expect(flow.deadline == 0.5 + TypingFlow.quiet)
        #expect(flow.handle(.speaking(true), at: 50).isEmpty)
        #expect(flow.handle(.speaking(false), at: 55).isEmpty)
        // The old deadline: too early now.
        #expect(flow.handle(.tick, at: 61).isEmpty)
        #expect(flow.deadline == 55 + TypingFlow.quiet)
        #expect(flow.handle(.tick, at: 55 + TypingFlow.quiet) == [.finish])
    }

    /// The helper may still be busy with the last dictation: whoever talks meanwhile isn't cut off.
    @Test func nobodyIsCutOffUntilItCanBeTold() {
        var flow = locked()
        #expect(flow.deadline == nil)
        #expect(flow.handle(.tick, at: 1_000).isEmpty)
        #expect(!flow.isIdle)
    }

    /// It is told before the second press, and not again.
    @Test func theQuietBeforeItWasKeptOnCounts() {
        var flow = TypingFlow()
        _ = flow.handle(.keyDown, at: 0)
        #expect(flow.handle(.speaking(false), at: 0.12) == [.showListening])
        _ = flow.handle(.keyUp, at: 0.15)
        _ = flow.handle(.keyDown, at: 0.3)
        #expect(flow.deadline == 0.12 + TypingFlow.quiet)
        // The next one begins without it.
        _ = flow.handle(.keyUp, at: 0.4)
        #expect(flow.handle(.keyDown, at: 5) == [.finish])
        _ = flow.handle(.keyUp, at: 5.1)
        _ = flow.handle(.keyDown, at: 6)
        _ = flow.handle(.keyUp, at: 6.1)
        _ = flow.handle(.keyDown, at: 6.3)
        #expect(flow.deadline == nil)
    }

    @Test func holdingTheKeySaysEnough() {
        var flow = held()
        #expect(flow.handle(.speaking(false), at: 1).isEmpty)
        #expect(flow.deadline == TypingFlow.longest)
        #expect(flow.handle(.tick, at: 300).isEmpty)
        #expect(flow.handle(.keyUp, at: 301) == [.finish])
    }

    @Test func theButtonFinishes() {
        for flow in [held(), locked()] {
            var flow = flow
            #expect(flow.handle(.finishRequested, at: 3) == [.finish])
            #expect(flow.handle(.finishRequested, at: 3.1).isEmpty)
        }
    }
}
