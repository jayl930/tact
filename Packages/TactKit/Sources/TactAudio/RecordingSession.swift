import Foundation
import os

/// One meeting being recorded: the mic track, and for every mode but In person the system track, on one shared clock.
/// Pause keeps the devices running and just discards audio, so resuming is instant and nothing re-prompts.
public final class RecordingSession: @unchecked Sendable {
    public struct Options: Sendable {
        public var directory: URL
        public var capturesSystemAudio: Bool
        /// Records the mic alone when system audio fails to start, instead of not recording at all.
        public var systemAudioIsOptional: Bool
        public var voiceProcessing: Bool
        /// `Microphone.id`; nil records from the Mac's default.
        public var microphoneID: String?

        public init(directory: URL, capturesSystemAudio: Bool, systemAudioIsOptional: Bool = false, voiceProcessing: Bool,
                    microphoneID: String? = nil) {
            self.directory = directory
            self.capturesSystemAudio = capturesSystemAudio
            self.systemAudioIsOptional = systemAudioIsOptional
            self.voiceProcessing = voiceProcessing
            self.microphoneID = microphoneID
        }
    }

    public enum Source: Sendable {
        case microphone, systemAudio
    }

    public enum Event: Sendable, Equatable {
        /// A source stopped and restarting it didn't help. The recording goes on with the other one, and
        /// Tact keeps trying; without another source there is nothing left to record.
        case sourceLost(Source, nothingLeft: Bool)
        /// A source delivers only silence (muted mic, nothing playing, missing permission).
        case sourceSilent(Source)
        /// A source reported lost gives audio again, or one reported silent is loud again.
        case sourceBack(Source)
        /// The mic gives digital silence, not even room noise: it is off (a closed MacBook lid, say).
        /// `false` once it gives sound again.
        case micOff(Bool)
        /// The chosen microphone isn't connected, so the Mac's default records until it is.
        case usingDefaultMicrophone
        /// The Mac slept while it was recording, not while paused.
        case slept
        /// The room has been much quieter than the meeting was for ten minutes. `false` once it is loud again.
        case quiet(Bool)
        /// The audio can't be written to disk any more.
        case writeFailed(String)
    }

    public struct Summary: Sendable {
        public var duration: Double
        public var micSeconds: Double
        public var systemSeconds: Double?
        /// How much of what the Mac played is loud; nil when that wasn't recorded.
        public var systemSound: SoundAmount?
        public var silencePadded: Double
        /// Each pause: where in the audio it was, in seconds, and how long it lasted. The audio leaves
        /// that time out. While the Mac slept is one too.
        public var pauses: [(at: Double, length: Double)]
    }

    public var onEvent: (@Sendable (Event) -> Void)?

    private let options: Options
    private let mic = MicCapture()
    private let system: SystemAudioCapture?
    private let micWriter: TrackWriter
    private let systemWriter: TrackWriter?
    private let logger = Logger(subsystem: "Kryptic.Tact", category: "Session")
    private let watchdogQueue = DispatchQueue(label: "Kryptic.Tact.watchdog")
    private var watchdog: DispatchSourceTimer?
    private var startHost: Double = 0
    private let pausing = OSAllocatedUnfairLock(initialState: Pause())
    /// How each source is doing. Only touched on `watchdogQueue`.
    private var health: [Source: SourceHealth] = [:]
    private var warnedSilent: Set<Source> = []
    /// When a source was reported lost or silent, until it is back.
    private var lostAt: [Source: Double] = [:]
    private var silentAt: [Source: Double] = [:]
    private var room = RoomSound()
    private var micOff = false
    private var warnedDefaultMicrophone = false
    /// The user stopped system audio from macOS's own screen recording menu: their choice for the rest
    /// of the meeting, so it isn't restarted.
    private var systemStoppedByUser = false
    /// System audio failed to start and was optional, or Stop came first: only the mic records, also if it
    /// starts after all.
    private let systemMissing = OSAllocatedUnfairLock(initialState: false)
    /// The start of system audio that is on its way.
    private let systemTurn = OSAllocatedUnfairLock(initialState: Patience.Turn())
    /// Set by `stop()`, so a late system-audio restart can't reopen the stream.
    private let stopped = OSAllocatedUnfairLock(initialState: false)

    /// AAC in ADTS (.aac) rather than .m4a: an .m4a is unreadable until it is closed, so a crash or
    /// power loss would lose the whole meeting. ADTS stays readable up to the last frame written.
    public static func micURL(in directory: URL) -> URL { directory.appendingPathComponent("mic.aac") }
    public static func systemURL(in directory: URL) -> URL { directory.appendingPathComponent("system.aac") }

    public init(options: Options) throws {
        self.options = options
        try FileManager.default.createDirectory(at: options.directory, withIntermediateDirectories: true)
        micWriter = try TrackWriter(url: Self.micURL(in: options.directory), name: "mic")
        if options.capturesSystemAudio {
            systemWriter = try TrackWriter(url: Self.systemURL(in: options.directory), name: "system")
            system = SystemAudioCapture()
        } else {
            systemWriter = nil
            system = nil
        }
    }

    /// The pauses of a recording, and the sleep of its Mac. The host clock stands still in sleep, so the audio
    /// leaves that out by itself; only the pauses have to tell it.
    struct Pause {
        /// The recording's start.
        var start: Double = 0
        /// `HostClock.asleep` as far as it is in the pauses.
        var asleep: Double = 0
        var isPaused = false
        /// No audio or sound was expected before this.
        var resumedAt: Double = 0
        /// When the current pause began.
        var pausedAt: Double = 0
        /// How long the Mac slept in the current pause.
        var sleptInPause: Double = 0
        /// How long the pauses so far were on the host clock, so without sleep.
        var hostPaused: Double = 0
        /// The pauses so far, as `Summary.pauses`.
        var done: [(at: Double, length: Double)] = []

        mutating func pause(at now: Double, asleep: Double) {
            settleSleep(at: now, asleep: asleep)
            guard !isPaused else {
                return
            }
            isPaused = true
            pausedAt = now
            sleptInPause = 0
        }

        mutating func resume(at now: Double, asleep: Double) {
            settleSleep(at: now, asleep: asleep)
            guard isPaused else {
                return
            }
            let length = max(0, now - pausedAt)
            done.append((at: inAudio(pausedAt), length: length + sleptInPause))
            hostPaused += length
            isPaused = false
            resumedAt = now
        }

        /// Puts sleep since the last time into the pauses: into the current one, or as one of its own. True when
        /// it cut into the recording. A second or less waits until there is more.
        @discardableResult
        mutating func settleSleep(at now: Double, asleep: Double) -> Bool {
            let slept = asleep - self.asleep
            guard slept > 1 else {
                return false
            }
            self.asleep = asleep
            if isPaused {
                sleptInPause += slept
                return false
            }
            done.append((at: inAudio(now), length: slept))
            return true
        }

        /// Where in the audio a time on the host clock is: the time since the start, less the pauses before it.
        private func inAudio(_ time: Double) -> Double {
            max(0, time - start - hostPaused)
        }
    }

    /// When the audio's first second was, on the host clock: the recording's start, before Record
    /// waited for the mic's first sound.
    public var startedAtHostSeconds: Double { startHost }

    /// Whether there is a system track, if only with silence so far. Known once the recording has started.
    public var recordsSystemAudio: Bool { system != nil && !systemMissing.withLock { $0 } }

    /// Whether the mic gave more than digital silence so far.
    public var hasHeardSomething: Bool { micWriter.currentStats.lastSoundHostSeconds != nil }

    /// Tells what is written to each track from here on, for live text; see `TrackWriter.listen`. nil stops
    /// it. Before `start` or at any time while it records.
    public func listen(_ onAudio: (@Sendable (WrittenAudio, Source) -> Void)?) {
        guard let onAudio else {
            micWriter.listen(nil)
            systemWriter?.listen(nil)
            return
        }
        micWriter.listen { onAudio($0, .microphone) }
        systemWriter?.listen { onAudio($0, .systemAudio) }
    }

    /// Starts the devices, and waits a few seconds for the mic's first sound and for system audio. Cancelled, it
    /// stops waiting and goes on with what runs by then, so that what the mic has given isn't lost.
    public func start() async throws {
        guard await MicCapture.requestAccess() else {
            throw CaptureError.microphoneDenied
        }
        let start = HostClock.now
        let asleep = HostClock.asleep
        startHost = start
        pausing.withLock { $0 = Pause(start: start, asleep: asleep) }
        micWriter.start(atHostSeconds: startHost)
        systemWriter?.start(atHostSeconds: startHost)

        for writer in [micWriter, systemWriter] {
            writer?.onFailure = { [weak self] in self?.onEvent?(.writeFailed($0)) }
        }
        let micWriter = micWriter
        mic.onChunk = { micWriter.append($0) }
        try mic.start(voiceProcessing: options.voiceProcessing, microphoneID: options.microphoneID)
        await untilMicHearsSomething()

        if let system, let systemWriter {
            system.onChunk = { [systemMissing] chunk in
                if !systemMissing.withLock({ $0 }) {
                    systemWriter.append(chunk)
                }
            }
            system.onStop = { [weak self] byUser in
                self?.systemAudioStopped(byUser: byUser)
            }
            do {
                // macOS's capture service can be stuck, and then never answers.
                try await Patience.wait(Watch.systemWait) { [self] in
                    try await startSystemAudio()
                } late: { [self] in
                    await dropUnwantedSystemAudio()
                }
            } catch is Patience.Lost {
                // No failure: it may still start, and the watchdog tries again and says when it is lost.
                logger.error("System audio takes too long to start; recording the mic meanwhile")
            } catch {
                guard options.systemAudioIsOptional || Task.isCancelled else {
                    mic.stop()
                    throw error
                }
                logger.error("Recording without system audio: \(error.localizedDescription, privacy: .public)")
                systemMissing.withLock { $0 = true }
            }
        }
        startWatchdog()
    }

    /// A mic gives digital silence for its first second or so (longer with voice processing). Starting
    /// only once it hears something keeps the first words someone says after pressing Record. A mic
    /// that stays silent is reported by the watchdog.
    private func untilMicHearsSomething() async {
        let deadline = HostClock.now + Watch.firstSoundWait
        while !hasHeardSomething, !Task.isCancelled, HostClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    /// How loud the recording is right now, 0...1 on a scale that follows the ear (-50 dB to 0 dB):
    /// the louder of the mic and the system audio. 0 when nothing has come in for a moment.
    public var level: Float {
        let peak = loudest(at: HostClock.now)
        guard peak > 0 else {
            return 0
        }
        let decibels = 20 * log10(peak)
        return min(1, max(0, (decibels + 50) / 50))
    }

    /// The loudest sample of the last moment, of the mic and the system audio. 0 when nothing has come in.
    private func loudest(at now: Double) -> Float {
        let peaks = [micWriter.currentStats, systemWriter?.currentStats].compactMap { stats -> Float? in
            guard let stats, let last = stats.lastChunkHostSeconds, now - last < 0.3 else {
                return nil
            }
            return stats.lastPeak
        }
        return peaks.max() ?? 0
    }

    public func pause() {
        let now = HostClock.now
        let asleep = HostClock.asleep
        pausing.withLock { $0.pause(at: now, asleep: asleep) }
        micWriter.pause(atHostSeconds: now)
        systemWriter?.pause(atHostSeconds: now)
    }

    public func resume() {
        let now = HostClock.now
        let asleep = HostClock.asleep
        pausing.withLock { $0.resume(at: now, asleep: asleep) }
        micWriter.resume(atHostSeconds: now)
        systemWriter?.resume(atHostSeconds: now)
    }

    public func stop() async -> Summary {
        stopped.withLock { $0 = true }
        watchdog?.cancel()
        watchdog = nil
        // Cancelling doesn't wait for a check that is already running; let it finish first.
        watchdogQueue.sync {}
        mic.stop()
        await stopSystemAudio()
        let end = HostClock.now
        let asleep = HostClock.asleep
        // A pause that is still on ends here.
        let pauses = pausing.withLock { state in
            state.resume(at: end, asleep: asleep)
            return state.done
        }
        let micStats = micWriter.finish(atHostSeconds: end)
        let systemStats = recordsSystemAudio ? systemWriter?.finish(atHostSeconds: end) : nil
        let summary = Summary(
            duration: micStats.secondsWritten,
            micSeconds: micStats.secondsWritten - micStats.silencePadded,
            systemSeconds: systemStats.map { $0.secondsWritten - $0.silencePadded },
            systemSound: systemStats?.sound,
            silencePadded: micStats.silencePadded,
            pauses: pauses
        )
        let (duration, micSeconds) = (summary.duration, summary.micSeconds)
        logger.info("Stopped: \(duration, format: .fixed(precision: 1)) s, mic audio \(micSeconds, format: .fixed(precision: 1)) s")
        return summary
    }

    // MARK: Watchdog

    /// Watchdog timings, in seconds.
    private enum Watch {
        /// How long Record waits for the mic's first sound.
        static let firstSoundWait = 2.0
        /// How long Record waits for system audio to start, and Stop for it to end.
        static let systemWait = 5.0
        /// Digital silence for this long: a closed lid or a muted input.
        static let micOff = 5.0
        /// Nothing loud for this long is worth a warning. A remote side can be quiet before a meeting starts.
        static let quietMicrophone = 30.0
        static let quietSystemAudio = 120.0
    }

    private func startWatchdog() {
        let timer = DispatchSource.makeTimerSource(queue: watchdogQueue)
        // Nothing is overdue before.
        timer.schedule(deadline: .now() + SourceHealth.stall, repeating: 1)
        timer.setEventHandler { [weak self] in
            self?.check()
        }
        timer.resume()
        watchdog = timer
    }

    /// A running engine can stop calling back after Bluetooth churn without reporting an error. During a pause
    /// the audio is only thrown away, so a source that stops then is started again too, for both sides to be
    /// there when it goes on. Nothing is told until then.
    private func check() {
        let now = HostClock.now
        let asleep = HostClock.asleep
        let (slept, pause) = pausing.withLock { ($0.settleSleep(at: now, asleep: asleep), $0) }
        guard !stopped.withLock({ $0 }) else {
            return
        }
        if slept {
            onEvent?(.slept)
        }
        if !pause.isPaused {
            checkRoom(at: now)
        }
        check(.microphone, micWriter.currentStats, pause, now: now) { [mic, logger] in
            do {
                try mic.restart()
            } catch {
                logger.error("Mic restart failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        if let systemWriter, recordsSystemAudio, !systemStoppedByUser {
            check(.systemAudio, systemWriter.currentStats, pause, now: now) { [weak self] in
                self?.restartSystemAudio()
            }
        }
        if !pause.isPaused, mic.isUsingDefaultInstead(), !warnedDefaultMicrophone {
            warnedDefaultMicrophone = true
            onEvent?(.usingDefaultMicrophone)
        }
    }

    private func checkRoom(at now: Double) {
        let wasQuiet = room.isQuiet
        room.add(loudest(at: now))
        if room.isQuiet != wasQuiet {
            onEvent?(.quiet(room.isQuiet))
        }
    }

    private func check(_ source: Source, _ stats: TrackWriter.Stats, _ pause: Pause, now: Double, restart: () -> Void) {
        let since = max(startHost, pause.resumedAt)
        if !pause.isPaused {
            checkSound(of: source, stats, since: since, now: now)
        }
        let lastAudio = max(stats.lastChunkHostSeconds ?? 0, since)
        switch health[source, default: SourceHealth()].step(lastAudio: lastAudio, isPaused: pause.isPaused, at: now) {
        case .fine:
            if !pause.isPaused {
                reportIfBack(source, stats)
            }
        case .wait:
            break
        case .restart(let isLost):
            if isLost {
                report(lost: source)
            }
            let restarts = health[source]?.restarts ?? 0
            logger.warning("No audio from \(source == .microphone ? "microphone" : "system", privacy: .public); restart \(restarts)")
            restart()
            health[source]?.restarted(at: HostClock.now)
        }
    }

    private func checkSound(of source: Source, _ stats: TrackWriter.Stats, since: Double, now: Double) {
        let quiet = source == .microphone ? Watch.quietMicrophone : Watch.quietSystemAudio
        if now - max(stats.lastLoudHostSeconds ?? 0, since) > quiet, warnedSilent.insert(source).inserted {
            silentAt[source] = now
            onEvent?(.sourceSilent(source))
        }
        // Never a quiet room, so it is reported sooner, and again if it comes back and goes.
        if source == .microphone {
            let off = now - max(stats.lastSoundHostSeconds ?? 0, since) > Watch.micOff
            if off != micOff {
                micOff = off
                onEvent?(.micOff(off))
            }
        }
    }

    /// After a pause nothing is overdue yet, so it takes audio that came after the report.
    private func reportIfBack(_ source: Source, _ stats: TrackWriter.Stats) {
        let isBack = if let lost = lostAt[source] {
            (stats.lastChunkHostSeconds ?? 0) > lost
        } else if let silent = silentAt[source] {
            (stats.lastLoudHostSeconds ?? 0) > silent
        } else {
            false
        }
        guard isBack else {
            return
        }
        lostAt[source] = nil
        silentAt[source] = nil
        onEvent?(.sourceBack(source))
    }

    private func report(lost source: Source) {
        lostAt[source] = HostClock.now
        let nothingLeft = switch source {
        case .microphone: !recordsSystemAudio || systemStoppedByUser || health[.systemAudio]?.isLost == true
        case .systemAudio: health[.microphone]?.isLost == true
        }
        onEvent?(.sourceLost(source, nothingLeft: nothingLeft))
    }

    /// After any other reason the watchdog restarts it, once nothing has come for a few seconds.
    private func systemAudioStopped(byUser: Bool) {
        guard byUser else {
            return
        }
        watchdogQueue.async { [weak self] in
            guard let self, recordsSystemAudio, !stopped.withLock({ $0 }) else {
                return
            }
            systemStoppedByUser = true
            report(lost: .systemAudio)
        }
    }
}

// MARK: System audio

extension RecordingSession {
    /// Starts it, or starts it again. One start at a time, counting the first: while macOS's capture service is
    /// stuck, every call of it hangs, also the one that ends the stream.
    private func startSystemAudio() async throws {
        let now = HostClock.now
        guard let system else {
            return
        }
        guard systemTurn.withLock({ $0.take(at: now) }) else {
            logger.info("The last start of system audio is still on its way")
            return
        }
        defer { systemTurn.withLock { $0.giveBack(takenAt: now) } }
        await system.stop()
        try await system.start()
        logger.info("System audio started")
    }

    private func restartSystemAudio() {
        Task { [weak self] in
            guard let self, !stopped.withLock({ $0 }) else {
                return
            }
            do {
                try await startSystemAudio()
            } catch {
                logger.error("System audio restart failed: \(error.localizedDescription, privacy: .public)")
            }
            await dropUnwantedSystemAudio()
        }
    }

    /// After a start that took its time: Stop may have come meanwhile, or the recording does without it by now.
    private func dropUnwantedSystemAudio() async {
        if stopped.withLock({ $0 }) || !recordsSystemAudio {
            await system?.stop()
        }
    }

    /// For Stop, which waits for it only a moment. In a task of its own: the one Stop comes in may be cancelled,
    /// and then the stream wouldn't even be asked to end.
    private func stopSystemAudio() async {
        guard let system else {
            return
        }
        let stopping = Task {
            try await Patience.wait(Watch.systemWait) { await system.stop() } late: {}
        }
        if case .failure = await stopping.result {
            logger.error("System audio takes too long to stop; leaving it behind")
        }
    }
}
