import Testing
@testable import TactAudio

/// Times are on the host clock, which stands still in sleep. The recordings start at 10.
@Suite struct PausePlacementTests {
    @Test func aPauseSitsWhereTheAudioWasThen() {
        var pause = RecordingSession.Pause(start: 10)
        pause.pause(at: 110, asleep: 0)
        pause.resume(at: 170, asleep: 0)
        // 50 s more audio after resuming at 170.
        pause.pause(at: 220, asleep: 0)
        pause.resume(at: 230, asleep: 0)
        #expect(pause.done.map { $0.at } == [100, 150])
        #expect(pause.done.map { $0.length } == [60, 10])
        #expect(pause.resumedAt == 230)
    }

    @Test func pausingOrResumingTwiceChangesNothing() {
        var pause = RecordingSession.Pause(start: 10)
        pause.resume(at: 50, asleep: 0)
        pause.pause(at: 110, asleep: 0)
        pause.pause(at: 120, asleep: 0)
        pause.resume(at: 170, asleep: 0)
        pause.resume(at: 180, asleep: 0)
        #expect(pause.done.map { $0.at } == [100])
        #expect(pause.done.map { $0.length } == [60])
        #expect(pause.resumedAt == 170)
    }

    @Test func sleepWhileRecordingIsAPauseOfItsOwn() {
        // What the Mac slept before the recording isn't part of it.
        var pause = RecordingSession.Pause(start: 10, asleep: 5_000)
        let before = pause.settleSleep(at: 60, asleep: 5_000)
        let cutIn = pause.settleSleep(at: 110, asleep: 5_600)
        let after = pause.settleSleep(at: 111, asleep: 5_600)
        #expect(!before)
        #expect(cutIn)
        // It is told once.
        #expect(!after)
        #expect(!pause.isPaused)
        #expect(pause.done.map { $0.at } == [100])
        #expect(pause.done.map { $0.length } == [600])
    }

    @Test func sleepInAPauseMakesItLonger() {
        var pause = RecordingSession.Pause(start: 10)
        pause.pause(at: 110, asleep: 0)
        // One is seen while paused, the other only when it goes on.
        let cutIn = pause.settleSleep(at: 120, asleep: 600)
        #expect(!cutIn)
        pause.resume(at: 170, asleep: 1_000)
        #expect(pause.done.map { $0.at } == [100])
        #expect(pause.done.map { $0.length } == [1_060])
    }

    @Test func onlyTheHostClockMovesWhatComesAfter() {
        var pause = RecordingSession.Pause(start: 10)
        pause.settleSleep(at: 60, asleep: 300)
        pause.pause(at: 110, asleep: 300)
        pause.resume(at: 170, asleep: 900)
        pause.settleSleep(at: 200, asleep: 1_000)
        pause.pause(at: 220, asleep: 1_000)
        pause.resume(at: 230, asleep: 1_000)
        #expect(pause.done.map { $0.at } == [50, 100, 130, 150])
        #expect(pause.done.map { $0.length } == [300, 660, 100, 10])
    }

    /// Nobody looked between waking up and the click.
    @Test func sleepJustBeforePausingIsNotPartOfThatPause() {
        var pause = RecordingSession.Pause(start: 10)
        pause.pause(at: 110, asleep: 600)
        pause.resume(at: 170, asleep: 600)
        #expect(pause.done.map { $0.at } == [100, 100])
        #expect(pause.done.map { $0.length } == [600, 60])
    }

    @Test func aSecondOfSleepWaitsForMore() {
        var pause = RecordingSession.Pause(start: 10)
        pause.settleSleep(at: 60, asleep: 1)
        #expect(pause.done.isEmpty)
        pause.settleSleep(at: 110, asleep: 2)
        #expect(pause.done.map { $0.length } == [2])
    }
}
