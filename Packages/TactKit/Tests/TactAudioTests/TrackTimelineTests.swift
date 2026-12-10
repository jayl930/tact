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
}
