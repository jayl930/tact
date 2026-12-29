import Foundation
import Testing
@testable import TactCore

@Suite struct MeetingLoopTests {
    private let ids = [UUID(), UUID(), UUID()]

    /// The meetings at the shown place and the ones beside it, by their position in `ids`.
    private func around(_ loop: MeetingLoop, in now: [UUID]) -> [Int?] {
        (-1...1).map { step in
            loop.meeting(at: loop.place + step, in: now).flatMap { ids.firstIndex(of: $0) }
        }
    }

    @Test func goesRoundBothWays() {
        var loop = MeetingLoop(shown: ids[0])
        #expect(around(loop, in: ids) == [2, 0, 1])
        for expected in [1, 2, 0, 1] {
            loop.step(1, in: ids)
            #expect(loop.current(in: ids) == ids[expected])
        }
        // The row goes on; it never runs back to its start.
        #expect(loop.place == 4)
        for expected in [0, 2, 1, 0, 2] {
            loop.step(-1, in: ids)
            #expect(loop.current(in: ids) == ids[expected])
        }
        #expect(loop.place == -1)
    }

    /// The card that comes in is the one that lay there: a step changes no card, only where the row is.
    @Test func everyCardKeepsItsMeetingInAStep() {
        var loop = MeetingLoop(shown: ids[1])
        let before = loop
        loop.step(1, in: ids)
        for place in -9...9 {
            #expect(loop.meeting(at: place, in: ids) == before.meeting(at: place, in: ids))
        }
    }

    @Test func drawsAFewPlacesToEitherSide() {
        var loop = MeetingLoop(shown: ids[0])
        loop.step(1, in: ids)
        #expect(loop.places(in: ids) == Array(-3...5))
        #expect(loop.places(in: ids, reach: 1) == [0, 1, 2])
        #expect(loop.places(in: [ids[0]]) == [1])
        #expect(loop.places(in: []).isEmpty)
    }

    @Test func newMeetingIsBesideTheLoop() {
        var loop = MeetingLoop(shown: ids[1])
        loop.openNew()
        #expect(loop.isNew(in: ids))
        #expect(loop.current(in: ids) == nil)
        loop.closeNew()
        #expect(loop.current(in: ids) == ids[1])
        // An arrow key, whichever way it points, goes back to the same meeting too.
        for step in [1, -1] {
            loop.openNew()
            loop.step(step, in: ids)
            #expect(loop.current(in: ids) == ids[1])
            #expect(loop.place == 0)
        }
    }

    @Test func withoutSavedMeetingsThereIsOnlyTheNewOne() {
        var loop = MeetingLoop()
        #expect(loop.isNew(in: []))
        loop.step(1, in: [])
        loop.closeNew()
        #expect(loop.isNew(in: []))
        #expect(loop.meeting(at: 0, in: []) == nil)
        #expect(loop.place == 0)
        // The first one that is saved is shown.
        #expect(loop.current(in: [ids[2]]) == ids[2])
    }

    @Test func oneMeetingStaysWhereItIs() {
        var loop = MeetingLoop(shown: ids[0])
        loop.step(1, in: [ids[0]])
        #expect(loop.place == 0)
        #expect(loop.current(in: [ids[0]]) == ids[0])
        loop.openNew()
        loop.step(1, in: [ids[0]])
        #expect(loop.current(in: [ids[0]]) == ids[0])
    }

    @Test func ofTwoMeetingsTheOtherIsOnBothSides() {
        let two = [ids[0], ids[1]]
        var loop = MeetingLoop(shown: ids[0])
        #expect(around(loop, in: two) == [1, 0, 1])
        loop.step(-1, in: two)
        #expect(around(loop, in: two) == [0, 1, 0])
    }

    @Test func aReorderedMeetingStaysShown() {
        var loop = MeetingLoop(shown: ids[0])
        loop.step(1, in: ids)
        let turned = [ids[1], ids[0], ids[2]]
        #expect(around(loop, in: turned) == [2, 1, 0])
        #expect(loop.place == 1)
        // The one shown stays when another is deleted, also while "New meeting" covers it.
        loop.openNew()
        loop.closeNew()
        #expect(around(loop, in: [ids[1], ids[2]]) == [2, 1, 2])
    }

    @Test func aDeletedMeetingMakesWayForTheFirst() {
        var loop = MeetingLoop(shown: ids[2])
        let left = [ids[0], ids[1]]
        #expect(loop.current(in: left) == ids[0])
        // Settled, it stays when the order changes.
        loop.settle(in: left)
        #expect(loop.current(in: [ids[1], ids[0]]) == ids[0])
        loop.step(1, in: left)
        #expect(loop.current(in: left) == ids[1])
        #expect(loop.isNew(in: []))
    }

    @Test func showsAMeetingByItsID() {
        var loop = MeetingLoop(shown: ids[0])
        loop.show(ids[2], in: ids)
        #expect(loop.current(in: ids) == ids[2])
        #expect(loop.place == 0)
        loop.show(nil, in: ids)
        #expect(loop.isNew(in: ids))
        loop.show(ids[1], in: ids)
        #expect(loop.current(in: ids) == ids[1])
        // Not a saved one any more.
        loop.show(ids[0], in: [ids[1]])
        #expect(loop.isNew(in: [ids[1]]))
    }

    /// A recording's cards take over where the popover's lie, with "New meeting" among them, and the other
    /// way round after it.
    @Test func liesWhereAnotherRowDoes() {
        let new = UUID()
        var row = MeetingLoop(shown: ids[0])
        row.step(1, in: ids)
        var recorded = row
        recorded.show(ids[1], in: [new] + ids)
        #expect(recorded.place == row.place)
        #expect(recorded.current(in: [new] + ids) == ids[1])
        recorded.step(-2, in: [new] + ids)
        #expect(recorded.current(in: [new] + ids) == new)
        recorded.step(-1, in: [new] + ids)
        #expect(recorded.current(in: [new] + ids) == ids[2])
        row.show(ids[2], in: ids)
        row.lie(at: recorded.place)
        #expect(row.place == -2)
        #expect(around(row, in: ids) == [1, 2, 0])
    }

    /// One that started on "New meeting" lies there too, and goes on from it.
    @Test func newMeetingIsACardOfARecording() {
        let all = [UUID()] + ids
        var row = MeetingLoop(shown: ids[1])
        row.openNew()
        row.show(all[0], in: all)
        #expect(!row.isNew(in: all))
        #expect(row.current(in: all) == all[0])
        row.step(1, in: all)
        #expect(row.current(in: all) == ids[0])
        // The meeting shown was deleted: it is a new one.
        #expect(row.current(in: [all[0], ids[1], ids[2]]) == all[0])
    }
}
