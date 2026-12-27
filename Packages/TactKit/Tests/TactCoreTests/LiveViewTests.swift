import Foundation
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

    private let session = UUID()

    private func line(_ track: TrackKind, _ start: Double, voice: Int? = nil) -> LiveLine {
        LiveLine(track: track, start: start, end: start + 1, text: "말",
                 speaker: voice.map { LiveSpeaker(session: session, track: track, index: $0) })
    }

    private func rows(_ said: [LiveLine], from first: Int = 0) -> [LiveRow] {
        var lines = LiveLines(mode: .inPerson)
        for line in said {
            lines.change({ _ in nil }, { $0.add(line) })
        }
        return LiveLook.rows(lines.lines, from: first, names: lines.names { _ in nil }, knowsSides: false)
    }

    @Test func aLabelStandsWhereTheSpeakerChanges() {
        let rows = rows([line(.mic, 0, voice: 0), line(.mic, 10, voice: 0), line(.mic, 20, voice: 1), line(.mic, 30), line(.mic, 40),
                         line(.mic, 50, voice: 1)])
        #expect(rows.map(\.label) == [.number(1), .number(1), .number(2), nil, nil, .number(2)])
        #expect(rows.map(\.showsLabel) == [true, false, true, false, false, true])
        #expect(rows.map(\.gap) == [0, 3, 9, 9, 3, 9])
        #expect(rows.map(\.strength) == [0.68, 0.68, 0.68, 0.68, 0.68, 0.95])
        #expect(LiveLook.headroom(rows) == 33 + 3 * 15)
    }

    @Test func linesWithoutLabelsStandCloserToTheirSide() {
        let rows = rows([line(.mic, 0), line(.mic, 10), line(.system, 20), line(.system, 30), line(.mic, 40)])
        #expect(rows.map(\.gap) == [0, 3, 9, 3, 9])
        #expect(rows.map(\.showsLabel) == [false, false, false, false, false])
    }

    @Test func theFirstLineDrawnHasItsLabel() {
        let all = [line(.mic, 0, voice: 0), line(.mic, 10, voice: 1), line(.mic, 20, voice: 1), line(.mic, 30, voice: 1)]
        let rows = rows(all, from: 2)
        #expect(rows.map(\.line.id) == all.dropFirst(2).map(\.id))
        #expect(rows.map(\.label) == [.number(2), .number(2)])
        #expect(rows.map(\.showsLabel) == [true, false])
        #expect(rows.map(\.gap) == [0, 3])
        #expect(self.rows([], from: 3).isEmpty)
    }

    @Test func aLateLabelMakesTheTextLonger() {
        let before = rows([line(.mic, 0, voice: 0), line(.mic, 10)])
        let after = rows([line(.mic, 0, voice: 0), line(.mic, 10, voice: 1)])
        #expect(LiveLook.headroom(after) - LiveLook.headroom(before) == 15)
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
