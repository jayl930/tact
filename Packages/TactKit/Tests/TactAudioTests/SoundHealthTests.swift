import Testing
@testable import TactAudio

/// Times are on the host clock. The recordings start at 100.
@Suite struct SoundHealthTests {
    /// Looks once a second, like the watchdog. Gives what there was to tell, by the second.
    private func watch(
        _ health: inout SoundHealth, _ seconds: ClosedRange<Int>, since: Double = 100, _ stats: (Double) -> TrackWriter.Stats
    ) -> [Int: [RecordingSession.Event]] {
        var told: [Int: [RecordingSession.Event]] = [:]
        for second in seconds {
            let events = health.step(stats(Double(second)), since: since, at: Double(second))
            if !events.isEmpty {
                told[second] = events
            }
        }
        return told
    }

    /// The last chunk, the last one that was more than digital silence, and the last loud one.
    private func stats(last: Double, sound: Double? = nil, loud: Double? = nil) -> TrackWriter.Stats {
        var stats = TrackWriter.Stats(secondsWritten: 0, silencePadded: 0)
        stats.lastChunkHostSeconds = last
        stats.lastSoundHostSeconds = sound
        stats.lastLoudHostSeconds = loud
        return stats
    }

    @Test func aMicThatGivesOnlyDigitalSilenceIsOff() {
        var mic = SoundHealth(.microphone)
        let told = watch(&mic, 101...125) { stats(last: $0) }
        #expect(told == [106: [.micOff(true)]])
    }

    /// Nobody muted it: no audio comes at all.
    @Test func aMicThatStoppedIsNotOff() {
        var mic = SoundHealth(.microphone)
        let told = watch(&mic, 101...200) { stats(last: min($0, 110), sound: min($0, 110), loud: min($0, 110)) }
        #expect(told.isEmpty)
        var never = SoundHealth(.microphone)
        let toldOfNever = watch(&never, 101...200) { _ in TrackWriter.Stats(secondsWritten: 0, silencePadded: 0) }
        #expect(toldOfNever.isEmpty)
    }

    /// A mic gives digital silence for a moment whenever it starts, and the time without audio doesn't count.
    @Test func oneThatIsBackHasTimeToBeHeard() {
        var mic = SoundHealth(.microphone)
        let told = watch(&mic, 101...140) { second in
            stats(last: second < 120 ? min(second, 103) : second, sound: min(second, 103), loud: min(second, 103))
        }
        // The last look without audio was at 119.
        #expect(told == [125: [.micOff(true)]])
    }

    @Test func itIsOffUntilItGivesSound() {
        var mic = SoundHealth(.microphone)
        let before = watch(&mic, 101...110) { stats(last: $0) }
        #expect(before == [106: [.micOff(true)]])
        // Neither a pause nor a stop of the mic tells that it is on again.
        let paused = watch(&mic, 201...210, since: 200) { stats(last: $0) }
        let stopped = watch(&mic, 211...225, since: 200) { stats(last: $0 < 220 ? 210 : $0) }
        #expect(paused.isEmpty)
        #expect(stopped.isEmpty)
        let after = watch(&mic, 226...240, since: 200) { stats(last: $0, sound: min($0, 230), loud: min($0, 230)) }
        #expect(after == [226: [.micOff(false)], 236: [.micOff(true)]])
    }

    /// Room noise, but nobody is heard.
    @Test func aQuietMicIsToldOnce() {
        var mic = SoundHealth(.microphone)
        let told = watch(&mic, 101...300) { stats(last: $0, sound: $0, loud: $0 == 180 ? $0 : nil) }
        #expect(told == [131: [.sourceSilent(.microphone)]])
        #expect(mic.silentAt == 131)
    }

    /// Nothing may play for a while before a meeting, and there is nothing to switch on.
    @Test func systemAudioHasLongerAndIsNeverOff() {
        var system = SoundHealth(.systemAudio)
        let told = watch(&system, 101...400) { stats(last: $0) }
        #expect(told == [221: [.sourceSilent(.systemAudio)]])
    }
}
