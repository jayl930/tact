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
        #expect(timeline.finalPadding(atHostSeconds: 62) == 900)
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
        #expect(timeline.finalPadding(atHostSeconds: 500) == 1_000)
        #expect(timeline.secondsWritten == 2)
    }
}
