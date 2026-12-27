import Testing
import TactEngineKit
@testable import TactCore

@Suite struct LiveRuleTests {
    @Test func textIsMadeAheadOnlyWhereItCostsLittle() {
        func makes(shown: Bool, neuralEngine: Bool, savesPower: Bool) -> Bool {
            LiveRule(isOff: false, isShown: shown, usesNeuralEngine: neuralEngine, savesPower: savesPower).makesText
        }
        #expect(makes(shown: false, neuralEngine: true, savesPower: false))
        #expect(!makes(shown: false, neuralEngine: true, savesPower: true))
        #expect(!makes(shown: false, neuralEngine: false, savesPower: false))
        #expect(!makes(shown: false, neuralEngine: false, savesPower: true))
        // Whoever switched it on gets it on any Mac.
        for (neuralEngine, savesPower) in [(true, true), (true, false), (false, true), (false, false)] {
            #expect(makes(shown: true, neuralEngine: neuralEngine, savesPower: savesPower))
        }
    }

    @Test func theHiddenSettingStopsAllOfIt() {
        #expect(!LiveRule(isOff: true, isShown: true, usesNeuralEngine: true, savesPower: false).makesText)
    }
}

@Suite struct LiveLookTests {
    @Test func strengthTellsTheSides() {
        #expect(LiveLook.strength(of: .system, isNewest: true, knowsSides: true) == 0.95)
        #expect(LiveLook.strength(of: .mic, isNewest: true, knowsSides: true) == 0.95)
        #expect(LiveLook.strength(of: .system, isNewest: false, knowsSides: true) == 0.68)
        #expect(LiveLook.strength(of: .mic, isNewest: false, knowsSides: true) == 0.45)
        // In person the microphone hears everyone.
        #expect(LiveLook.strength(of: .mic, isNewest: false, knowsSides: false) == 0.68)
    }

    @Test func linesOfOneSideStandCloser() {
        #expect(LiveLook.gap(from: nil, to: .mic) == 0)
        #expect(LiveLook.gap(from: .mic, to: .mic) == 3)
        #expect(LiveLook.gap(from: .system, to: .system) == 3)
        #expect(LiveLook.gap(from: .mic, to: .system) == 9)
        #expect(LiveLook.gap(from: .system, to: .mic) == 9)
    }

    @Test func automaticKnowsTheSidesOnceThereAreTwo() {
        #expect(!LiveLook.knowsSides(mode: .inPerson, hasOtherSide: false))
        #expect(!LiveLook.knowsSides(mode: .auto, hasOtherSide: false))
        #expect(LiveLook.knowsSides(mode: .auto, hasOtherSide: true))
        #expect(LiveLook.knowsSides(mode: .online, hasOtherSide: false))
        #expect(LiveLook.knowsSides(mode: .hybrid, hasOtherSide: false))
    }

    @Test func aLongMeetingIsDrawnFromItsLastLines() {
        #expect(LiveLook.start(of: 0, from: 0) == 0)
        #expect(LiveLook.start(of: 400, from: 0) == 0)
        #expect(LiveLook.start(of: 401, from: 0) == 101)
        // Not again with every line after that.
        #expect(LiveLook.start(of: 402, from: 101) == 101)
        // The lines went with their recording.
        #expect(LiveLook.start(of: 0, from: 101) == 0)
    }
}

@Suite struct LiveSightTests {
    private func sight(_ top: Double, _ length: Double) -> LiveSight {
        LiveSight(top: top, height: 206, length: length)
    }

    @Test func itFollowsUntilTheUserScrollsBack() {
        let end = sight(794, 1_000)
        #expect(end.isAtEnd)
        // A line came, and the text rolls up to it.
        let grown = sight(794, 1_023)
        #expect(LiveSight.follows(true, from: end, to: grown))
        #expect(LiveSight.follows(true, from: grown, to: sight(805, 1_023)))
        // The user scrolls back.
        #expect(!LiveSight.follows(true, from: sight(817, 1_023), to: sight(790, 1_023)))
    }

    /// Two lines came one right after the other, as the app reports it.
    @Test func aSecondLineOnTheWayIsNoScroll() {
        #expect(LiveSight.follows(true, from: sight(51, 257), to: sight(37, 257), isRolling: true))
        #expect(!LiveSight.follows(false, from: sight(51, 280), to: sight(37, 280), isRolling: true))
    }

    @Test func scrolledBackItStaysUntilItsEndIsInSight() {
        let back = sight(300, 1_000)
        #expect(!LiveSight.follows(false, from: back, to: sight(300, 1_023)))
        #expect(!LiveSight.follows(false, from: back, to: sight(500, 1_000)))
        #expect(LiveSight.follows(false, from: back, to: sight(793, 1_000)))
    }

    @Test func textThatGetsShorterIsNoScroll() {
        // Old lines were let go of while it follows.
        #expect(LiveSight.follows(true, from: sight(5_000, 5_400), to: sight(3_000, 5_100)))
        // All of it fits.
        #expect(LiveSight.follows(false, from: sight(0, 206), to: sight(0, 100)))
    }
}
