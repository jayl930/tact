import Foundation
import Testing
import TactEngineKit
@testable import TactCore

private func line(_ start: Double, _ end: Double, _ text: String, speaker: Int = 0) -> Segment {
    Segment(start: start, end: end, text: text, speaker: speaker, track: .mic)
}

private func result(_ segments: [Segment]) -> MeetingResult {
    MeetingResult(segments: segments, speakers: [], modelID: "m", embeddingModelID: "e")
}

/// The places of "cost", after stepping forward this many times.
private func costs(in result: MeetingResult, steps: Int = 0) -> FoundPlaces {
    var found = FoundPlaces("cost", in: result)
    for _ in 0..<steps {
        found.step(1)
    }
    return found
}

@Suite struct FoundPlacesTests {
    private typealias Place = FoundPlaces.Place
    private typealias Spot = FoundPlaces.Spot

    /// Said once in each of three lines.
    private let three = result([line(0, 2, "cost"), line(60, 62, "cost"), line(63, 64, "cost")])

    /// Said once in each of four lines.
    private let four = result([line(0, 2, "cost"), line(60, 62, "cost"), line(63, 64, "cost"), line(70, 71, "cost")])

    /// The second of the four was looked at, after one step, when a correction took it out.
    private func withoutTheSecondOfFour() -> FoundPlaces {
        var found = costs(in: Transcript.edit(four, lines: [1], text: "price", language: "en"))
        found.keep(costs(in: four, steps: 1))
        return found
    }

    @Test func everyPlaceIsFoundInOrder() {
        let found = FoundPlaces("cost", in: result([line(0, 2, "Cost by cost"), line(3, 4, "none"), line(5, 6, "the cost")]))
        #expect(found.text == "cost")
        #expect(found.places == [Place(line: 0, nth: 0), Place(line: 0, nth: 1), Place(line: 2, nth: 0)])
        #expect(found.current == 0)
        #expect(found.steps == 0)
    }

    /// The space before the first line's word is not shown, so it is not found.
    @Test func linesAreReadTrimmed() {
        let found = FoundPlaces(" cost", in: result([line(0, 2, " cost"), line(3, 4, "the cost")]))
        #expect(found.places == [Place(line: 1, nth: 0)])
    }

    @Test func steppingGoesAroundBothEndsAndCounts() {
        var found = costs(in: three)
        found.step(-1)
        #expect(found.current == 2)
        #expect(found.steps == 1)
        found.step(1)
        #expect(found.current == 0)
        #expect(found.steps == 2)
        found.step(1)
        #expect(found.current == 1)
        #expect(found.steps == 3)
    }

    /// The text is brought back to the only place, so the step has to count.
    @Test func steppingWithOnePlaceCounts() {
        var found = costs(in: result([line(0, 2, "cost")]))
        found.step(1)
        #expect(found.current == 0)
        #expect(found.steps == 1)
    }

    @Test func steppingWithoutPlacesChangesNothing() {
        let before = costs(in: result([line(0, 2, "none")]))
        var found = before
        found.step(1)
        #expect(found == before)
        #expect(found.steps == 0)
    }

    @Test func startingStaysWithinThePlacesAndCountsOn() {
        let old = costs(in: three, steps: 2)
        var found = costs(in: three)
        found.start(after: old, at: 1)
        #expect(found.current == 1)
        #expect(found.steps == 2)
        found.start(after: old, at: 9)
        #expect(found.current == 2)
        found.start(after: old, at: -1)
        #expect(found.current == 0)
        var none = costs(in: result([line(0, 2, "none")]))
        none.start(after: old, at: 1)
        #expect(none.current == 0)
        #expect(none.steps == 2)
    }

    /// The correction leaves the second line without words, which takes it out: the fourth is now the third.
    @Test func thePlaceIsKeptAfterACorrectionTookALineOut() {
        let before = result([line(0, 2, "one"), line(60, 62, "cost"), line(63, 64, "cost", speaker: 1), line(70, 71, "cost")])
        let old = costs(in: before, steps: 2)
        #expect(old.places[old.current] == Place(line: 3, nth: 0))
        let after = Transcript.edit(before, lines: [0, 1], text: "one", language: "en")
        #expect(after.segments.count == 3)
        var found = costs(in: after)
        found.keep(old)
        #expect(found.current == 1)
        #expect(found.places[found.current] == Place(line: 2, nth: 0))
    }

    @Test func thePlaceIsKeptAfterACorrectionAddedOneBeforeIt() {
        let before = result([line(0, 2, "price"), line(60, 62, "cost"), line(63, 64, "cost cost")])
        let old = costs(in: before, steps: 2)
        #expect(old.places[old.current] == Place(line: 2, nth: 1))
        let after = Transcript.edit(before, lines: [0], text: "cost", language: "en")
        var found = costs(in: after)
        found.keep(old)
        #expect(found.current == 3)
        #expect(found.places[found.current] == Place(line: 2, nth: 1))
    }

    /// Two people start to speak at the same moment: when a line starts does not tell the two apart.
    @Test func thePlaceIsKeptAmongLinesThatStartTogether() {
        let both = result([line(0, 2, "cost"), line(0, 3, "cost", speaker: 1)])
        var second = costs(in: both)
        second.keep(costs(in: both, steps: 1))
        #expect(second.current == 1)
        #expect(second.places[second.current] == Place(line: 1, nth: 0))
        var first = costs(in: both)
        first.keep(costs(in: both))
        #expect(first.current == 0)
        #expect(first.places[first.current] == Place(line: 0, nth: 0))
    }

    /// Every place after the new one has another number, so the nearest number is the other person's.
    @Test func thePlaceIsKeptAmongLinesThatStartTogetherWhenOneIsAddedBeforeThem() {
        let before = result([line(0, 2, "price"), line(60, 62, "cost"), line(60, 63, "cost", speaker: 1)])
        let after = Transcript.edit(before, lines: [0], text: "cost", language: "en")
        var first = costs(in: after)
        first.keep(costs(in: before))
        #expect(first.current == 1)
        #expect(first.places[first.current] == Place(line: 1, nth: 0))
        var second = costs(in: after)
        second.keep(costs(in: before, steps: 1))
        #expect(second.current == 2)
        #expect(second.places[second.current] == Place(line: 2, nth: 0))
    }

    @Test func thePlaceIsKeptAmongLinesThatStartTogetherWhenOneIsRemovedBeforeThem() {
        let before = result([line(0, 2, "cost"), line(60, 62, "cost"), line(60, 63, "cost", speaker: 1)])
        let after = Transcript.edit(before, lines: [0], text: "price", language: "en")
        var first = costs(in: after)
        first.keep(costs(in: before, steps: 1))
        #expect(first.current == 0)
        #expect(first.places[first.current] == Place(line: 1, nth: 0))
        var second = costs(in: after)
        second.keep(costs(in: before, steps: 2))
        #expect(second.current == 1)
        #expect(second.places[second.current] == Place(line: 2, nth: 0))
    }

    /// The second place in the line is its first one after the correction. The next line's is not taken.
    @Test func thePlaceIsKeptAfterACorrectionTookOneOutBeforeItInItsLine() {
        let before = result([line(0, 2, "cost"), line(60, 62, "cost cost"), line(70, 71, "cost")])
        let old = costs(in: before, steps: 2)
        #expect(old.places[old.current] == Place(line: 1, nth: 1))
        let after = Transcript.edit(before, lines: [1], text: "price cost", language: "en")
        var found = costs(in: after)
        #expect(found.places.count == 3)
        found.keep(old)
        #expect(found.current == 1)
        #expect(found.places[found.current] == Place(line: 1, nth: 0))
    }

    /// The place looked at is taken out itself. The one left in its line has the same number there now.
    @Test func theOneLeftInTheLineIsTakenWhenTheFirstIsGone() {
        let before = result([line(0, 2, "cost"), line(60, 62, "cost cost"), line(70, 71, "cost")])
        let old = costs(in: before, steps: 1)
        #expect(old.places[old.current] == Place(line: 1, nth: 0))
        let after = Transcript.edit(before, lines: [1], text: "price cost", language: "en")
        var found = costs(in: after)
        #expect(found.places.count == 3)
        found.keep(old)
        #expect(found.current == 1)
        #expect(found.places[found.current] == Place(line: 1, nth: 0))
    }

    /// The text stays where it is, so the next place has not been shown.
    @Test func theNextPlaceIsTakenWhenItsOwnIsGone() {
        let after = Transcript.edit(three, lines: [1], text: "price", language: "en")
        var found = costs(in: after)
        found.keep(costs(in: three, steps: 1))
        #expect(found.current == 1)
        #expect(found.places[found.current] == Place(line: 2, nth: 0))
        #expect(found.unseen)
        #expect(found.steps == 1)
    }

    /// As stepping goes around, the first place is the one after the last.
    @Test func theFirstPlaceIsTakenWhenNoneFollows() {
        let after = Transcript.edit(three, lines: [2], text: "price", language: "en")
        var found = costs(in: after)
        found.keep(costs(in: three, steps: 2))
        #expect(found.current == 0)
        #expect(found.places[found.current] == Place(line: 0, nth: 0))
        #expect(found.unseen)
    }

    /// Going on past it would skip a place that was never shown.
    @Test func aStepForwardFromAnUnseenPlaceStaysOnItOnce() {
        var found = withoutTheSecondOfFour()
        #expect(found.current == 1)
        #expect(found.unseen)
        found.step(1)
        #expect(found.current == 1)
        #expect(found.places[found.current] == Place(line: 2, nth: 0))
        #expect(found.steps == 2)
        #expect(!found.unseen)
        found.step(1)
        #expect(found.current == 2)
        #expect(found.places[found.current] == Place(line: 3, nth: 0))
        #expect(found.steps == 3)
    }

    @Test func aStepBackFromAnUnseenPlaceGoesToTheOneBeforeThePlaceThatIsGone() {
        var found = withoutTheSecondOfFour()
        found.step(-1)
        #expect(found.current == 0)
        #expect(found.places[found.current] == Place(line: 0, nth: 0))
        #expect(found.steps == 2)
        #expect(!found.unseen)
    }

    @Test func aStepForwardAfterTheLastPlaceIsGoneShowsTheFirst() {
        var found = costs(in: Transcript.edit(three, lines: [2], text: "price", language: "en"))
        found.keep(costs(in: three, steps: 2))
        found.step(1)
        #expect(found.current == 0)
        #expect(found.steps == 3)
        #expect(!found.unseen)
    }

    @Test func aStepBackAfterTheLastPlaceIsGoneGoesToTheLastOneLeft() {
        var found = costs(in: Transcript.edit(three, lines: [2], text: "price", language: "en"))
        found.keep(costs(in: three, steps: 2))
        found.step(-1)
        #expect(found.current == 1)
        #expect(found.places[found.current] == Place(line: 1, nth: 0))
        #expect(found.steps == 3)
        #expect(!found.unseen)
    }

    @Test func aPlaceThatIsStillThereIsNotUnseen() {
        let after = Transcript.edit(three, lines: [0], text: "price", language: "en")
        var found = costs(in: after)
        found.keep(costs(in: three, steps: 1))
        #expect(found.current == 0)
        #expect(found.places[found.current] == Place(line: 1, nth: 0))
        #expect(!found.unseen)
    }

    /// Another correction does not show the place either.
    @Test func anUnseenPlaceStaysUnseenAfterAnotherChange() {
        let old = withoutTheSecondOfFour()
        let after = Transcript.edit(four, lines: [0, 1], text: "price price", language: "en")
        var found = costs(in: after)
        #expect(found.places.count == 2)
        found.keep(old)
        #expect(found.current == 0)
        #expect(found.places[found.current] == Place(line: 2, nth: 0))
        #expect(found.unseen)
    }

    @Test func startingIsNotUnseen() {
        var found = withoutTheSecondOfFour()
        #expect(found.unseen)
        found.start(after: found, at: 2)
        #expect(found.current == 2)
        #expect(!found.unseen)
        var fresh = costs(in: four)
        fresh.start(after: withoutTheSecondOfFour(), at: 1)
        #expect(fresh.current == 1)
        #expect(!fresh.unseen)
    }

    @Test func withNoPlacesLeftTheFirstIsLookedAt() {
        var found = costs(in: result([line(0, 2, "price"), line(60, 62, "price")]))
        found.keep(costs(in: three, steps: 2))
        #expect(found.places.isEmpty)
        #expect(found.current == 0)
        #expect(!found.unseen)
    }

    /// Nothing was found before the correction, so there is no place to keep.
    @Test func withNoPlacesBeforeTheFirstIsLookedAt() {
        var found = costs(in: three)
        found.keep(costs(in: result([line(0, 2, "price")])))
        #expect(found.current == 0)
    }

    /// The word was replaced everywhere, and that is undone: the places are back, and so is the one looked at.
    @Test func withNoPlacesBeforeTheOneLastLookedAtIsTaken() {
        var old = costs(in: result([line(0, 2, "price"), line(60, 62, "price"), line(63, 64, "price")]))
        old.keep(costs(in: three, steps: 2))
        var found = costs(in: three)
        found.keep(old, else: Spot(current: 2))
        #expect(found.current == 2)
        #expect(found.steps == 2)
        #expect(!found.unseen)
        found.keep(old, else: Spot(current: 9))
        #expect(found.current == 2)
        found.keep(old, else: Spot(current: -1))
        #expect(found.current == 0)
        var none = old
        none.keep(old, else: Spot(current: 1))
        #expect(none.current == 0)
    }

    /// The word was corrected where it was looked at, then replaced everywhere, and that is undone. The
    /// text was never brought to the place after the corrected one, so a step forward must not pass it.
    @Test func anUnseenPlaceIsStillUnseenWhenReplacingEverywhereIsUndone() {
        let corrected = withoutTheSecondOfFour()
        #expect(corrected.spot == Spot(current: 1, unseen: true))
        var replaced = costs(in: result([line(0, 2, "price"), line(60, 62, "price"), line(63, 64, "price"), line(70, 71, "price")]))
        replaced.keep(corrected)
        #expect(!replaced.unseen)
        var found = costs(in: Transcript.edit(four, lines: [1], text: "price", language: "en"))
        found.keep(replaced, else: corrected.spot)
        #expect(found.current == 1)
        #expect(found.places[found.current] == Place(line: 2, nth: 0))
        #expect(found.unseen)
        #expect(found.steps == 1)
        found.step(1)
        #expect(found.current == 1)
        #expect(!found.unseen)
        #expect(found.steps == 2)
        found.step(1)
        #expect(found.current == 2)
        #expect(found.places[found.current] == Place(line: 3, nth: 0))
        #expect(found.steps == 3)
    }

    /// Without places there is nothing that could still be shown.
    @Test func withNoPlacesAnUnseenSpotIsNotUnseen() {
        let old = costs(in: result([line(0, 2, "price")]))
        var none = old
        none.keep(old, else: Spot(current: 1, unseen: true))
        #expect(none.current == 0)
        #expect(!none.unseen)
    }

    /// Four steps around three places: the count is not the place.
    @Test func keepingCountsTheStepsOn() {
        var found = costs(in: three)
        found.keep(costs(in: three, steps: 4))
        #expect(found.current == 1)
        #expect(found.steps == 4)
    }
}
