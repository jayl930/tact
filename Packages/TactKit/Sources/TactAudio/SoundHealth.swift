/// Whether what a source gives can be heard. Only audio that came counts: a source that gives none isn't muted,
/// it has stopped, and `SourceHealth` sees to that.
struct SoundHealth {
    /// Digital silence for this many seconds: a closed lid or a muted input.
    private static let off = 5.0
    /// Nothing loud for this many seconds is worth a warning. A remote side can be quiet before a meeting starts.
    private static let quietMicrophone = 30.0
    private static let quietSystemAudio = 120.0

    let source: RecordingSession.Source
    /// The last audio when it was reported silent, until it is back.
    var silentAt: Double?
    /// It is told once in a recording that nothing is loud.
    private var toldSilent = false
    /// The last audio when the mic was reported off, until it gives sound.
    private var offAt: Double?
    /// When it last gave no audio at all. Silence counts from there: nobody knows what it would have given.
    private var stoppedAt = 0.0

    init(_ source: RecordingSession.Source) {
        self.source = source
    }

    /// What there is to tell. `since` is when sound could have come at the earliest.
    mutating func step(_ stats: TrackWriter.Stats, since: Double, at now: Double) -> [RecordingSession.Event] {
        guard let last = stats.lastChunkHostSeconds, now - max(last, since) <= SourceHealth.stall else {
            stoppedAt = now
            return []
        }
        let start = max(since, stoppedAt)
        var events: [RecordingSession.Event] = []
        let quiet = source == .microphone ? Self.quietMicrophone : Self.quietSystemAudio
        if !toldSilent, last - max(stats.lastLoudHostSeconds ?? 0, start) > quiet {
            toldSilent = true
            silentAt = last
            events.append(.sourceSilent(source))
        }
        // Never a quiet room, so it is reported sooner, and again if it comes back and goes.
        if source == .microphone, let isOff = stepOff(lastSound: stats.lastSoundHostSeconds ?? 0, last: last, start: start) {
            events.append(.micOff(isOff))
        }
        return events
    }

    /// Whether the mic went off or came on; nil when neither.
    private mutating func stepOff(lastSound: Double, last: Double, start: Double) -> Bool? {
        if let offAt {
            guard lastSound > offAt else {
                return nil
            }
            self.offAt = nil
            return false
        }
        guard last - max(lastSound, start) > Self.off else {
            return nil
        }
        offAt = last
        return true
    }
}
