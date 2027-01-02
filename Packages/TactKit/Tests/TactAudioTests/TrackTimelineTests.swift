import Testing
@testable import TactAudio

@Suite struct TrackTimelineTests {
    let rate = 1_000.0

    @Test func continuousAudioIsWrittenAsIs() {
        var timeline = TrackTimeline(sampleRate: rate)
        timeline.start(atHostSeconds: 10)
        #expect(timeline.place(frames: 100, atHostSeconds: 10.0) == .write(silence: 0))
        #expect(timeline.place(frames: 100, atHostSeconds: 10.1) == .write(silence: 0))
        #expect(timeline.framesWritten == 200)
    }

    @Test func gapIsFilledWithSilence() {
        var timeline = TrackTimeline(sampleRate: rate)
        timeline.start(atHostSeconds: 0)
        _ = timeline.place(frames: 100, atHostSeconds: 0)
        // Device dropped out for 2 seconds.
        #expect(timeline.place(frames: 100, atHostSeconds: 2.1) == .write(silence: 2_000))
        #expect(timeline.framesWritten == 2_200)
    }

    @Test func lateStartingTrackGetsLeadingSilence() {
        var timeline = TrackTimeline(sampleRate: rate)
        timeline.start(atHostSeconds: 0)
        #expect(timeline.place(frames: 100, atHostSeconds: 0.5) == .write(silence: 500))
    }

    @Test func overlapIsTrimmed() {
        var timeline = TrackTimeline(sampleRate: rate)
        timeline.start(atHostSeconds: 0)
        _ = timeline.place(frames: 1_000, atHostSeconds: 0)
        #expect(timeline.place(frames: 500, atHostSeconds: 0.8) == .trim(frames: 200))
        #expect(timeline.framesWritten == 1_300)
    }

    @Test func pausedTimeIsCutFromTheTrack() {
        var timeline = TrackTimeline(sampleRate: rate)
        timeline.start(atHostSeconds: 0)
        _ = timeline.place(frames: 1_000, atHostSeconds: 0)
        timeline.pause(atHostSeconds: 1)
        #expect(timeline.place(frames: 100, atHostSeconds: 2) == .drop)
        timeline.resume(atHostSeconds: 61)
        #expect(timeline.place(frames: 100, atHostSeconds: 61) == .write(silence: 0))
        #expect(timeline.fill(toHostSeconds: 62) == 900)
    }

    @Test func aBufferFromBeforeThePauseThatComesDuringItIsDropped() {
        var timeline = TrackTimeline(sampleRate: rate)
        timeline.start(atHostSeconds: 0)
        _ = timeline.place(frames: 900, atHostSeconds: 0)
        timeline.pause(atHostSeconds: 1)
        #expect(timeline.place(frames: 100, atHostSeconds: 0.9) == .drop)
        timeline.resume(atHostSeconds: 31)
        // What it would have held is silence, so the rest stays in its place.
        #expect(timeline.place(frames: 100, atHostSeconds: 31) == .write(silence: 100))
        #expect(timeline.secondsWritten == 1.1)
    }

    /// The source was started again during the pause: both tracks go on at the same place.
    @Test func aSourceThatStoppedBeforeThePauseIsInPlaceAfterIt() {
        var steady = TrackTimeline(sampleRate: rate)
        var stopped = steady
        steady.start(atHostSeconds: 0)
        stopped.start(atHostSeconds: 0)
        _ = steady.place(frames: 10_000, atHostSeconds: 0)
        _ = stopped.place(frames: 4_000, atHostSeconds: 0)
        steady.pause(atHostSeconds: 10)
        stopped.pause(atHostSeconds: 10)
        steady.resume(atHostSeconds: 70)
        stopped.resume(atHostSeconds: 70)
        #expect(steady.place(frames: 500, atHostSeconds: 70) == .write(silence: 0))
        #expect(stopped.place(frames: 500, atHostSeconds: 70) == .write(silence: 6_000))
        #expect(steady.framesWritten == stopped.framesWritten)
    }

    @Test func stoppedWhilePausedItEndsWhereThePauseBegan() {
        var timeline = TrackTimeline(sampleRate: rate)
        timeline.start(atHostSeconds: 0)
        _ = timeline.place(frames: 1_000, atHostSeconds: 0)
        timeline.pause(atHostSeconds: 2)
        #expect(timeline.fill(toHostSeconds: 500) == 1_000)
        #expect(timeline.secondsWritten == 2)
    }

    /// The watchdog fills it once a second. What comes then is where it would be without that.
    @Test func whatComesAfterFillingIsInItsPlace() {
        var timeline = TrackTimeline(sampleRate: rate)
        timeline.start(atHostSeconds: 0)
        _ = timeline.place(frames: 1_000, atHostSeconds: 0)
        let filled = [2.0, 3, 4].map { timeline.fill(toHostSeconds: $0) }
        #expect(filled == [1_000, 1_000, 1_000])
        #expect(timeline.place(frames: 100, atHostSeconds: 9) == .write(silence: 5_000))
        #expect(timeline.secondsWritten == 9.1)
    }

    @Test func aTrackThatGoesOnHasNothingToFill() {
        var timeline = TrackTimeline(sampleRate: rate)
        timeline.start(atHostSeconds: 0)
        _ = timeline.place(frames: 10_000, atHostSeconds: 0)
        #expect(timeline.fill(toHostSeconds: 5) == 0)
        #expect(timeline.place(frames: 100, atHostSeconds: 10) == .write(silence: 0))
    }

    /// Filling looks a few seconds back, so it can be about a time before a pause that is over by now.
    @Test func aPauseIsNeverFilled() {
        var timeline = TrackTimeline(sampleRate: rate)
        timeline.start(atHostSeconds: 0)
        _ = timeline.place(frames: 1_000, atHostSeconds: 0)
        timeline.pause(atHostSeconds: 3)
        let during = [2.0, 10, 60].map { timeline.fill(toHostSeconds: $0) }
        #expect(during == [1_000, 1_000, 0])
        timeline.resume(atHostSeconds: 63)
        let after = [2.0, 58, 64].map { timeline.fill(toHostSeconds: $0) }
        #expect(after == [0, 0, 1_000])
        #expect(timeline.secondsWritten == 4)
    }
}
