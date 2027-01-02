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
    let waits: Waits
    let mic: any MicSource
    /// Nil when only the mic records.
    let system: (any SystemSource)?
    let micWriter: TrackWriter
    let systemWriter: TrackWriter?
    let logger = Logger(subsystem: "Kryptic.Tact", category: "Session")
    /// Ends with the mic's first sound.
    private let firstSound = AsyncStream<Void>.makeStream()
    let watchdogQueue = DispatchQueue(label: "Kryptic.Tact.watchdog")
    /// Only touched on `watchdogQueue`, too.
    var watchdog: DispatchSourceTimer?
    private(set) var startHost: Double = 0
    let pausing = OSAllocatedUnfairLock(initialState: Pause())
    /// How each source is doing, and whether it can be heard. Only touched on `watchdogQueue`, like the rest of
    /// what the watchdog keeps.
    var health: [Source: SourceHealth] = [:]
    var sound: [Source: SoundHealth] = [:]
    /// When a source was reported lost, until it is back.
    var lostAt: [Source: Double] = [:]
    var room = RoomSound()
    var warnedDefaultMicrophone = false
    /// The user stopped system audio from macOS's own screen recording menu: their choice for the rest
    /// of the meeting, so it isn't restarted.
    var systemStoppedByUser = false
    /// System audio failed to start and was optional, or Stop came first: only the mic records, also if it
    /// starts after all.
    private let systemMissing = OSAllocatedUnfairLock(initialState: false)
    /// The start of system audio that is on its way.
    private let systemTurn = OSAllocatedUnfairLock(initialState: Patience.Turn())
    /// Set by `stop()`, so a late system-audio restart can't reopen the stream.
    let stopped = OSAllocatedUnfairLock(initialState: false)

    /// AAC in ADTS (.aac) rather than .m4a: an .m4a is unreadable until it is closed, so a crash or
    /// power loss would lose the whole meeting. ADTS stays readable up to the last frame written.
    public static func micURL(in directory: URL) -> URL { directory.appendingPathComponent("mic.aac") }
    public static func systemURL(in directory: URL) -> URL { directory.appendingPathComponent("system.aac") }

    public convenience init(options: Options) throws {
        try self.init(options: options, mic: MicCapture(), system: options.capturesSystemAudio ? SystemAudioCapture() : nil)
    }

    init(options: Options, mic: any MicSource, system: (any SystemSource)?, waits: Waits = Waits()) throws {
        self.options = options
        self.waits = waits
        self.mic = mic
        self.system = system
        try FileManager.default.createDirectory(at: options.directory, withIntermediateDirectories: true)
        micWriter = try TrackWriter(url: Self.micURL(in: options.directory), name: "mic")
        systemWriter = try system == nil ? nil : TrackWriter(url: Self.systemURL(in: options.directory), name: "system")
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

    /// The pauses that are over so far, as `Summary.pauses`.
    public var pauses: [(at: Double, length: Double)] { pausing.withLock { $0.done } }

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

    /// How long a recording waits for what may never come, in seconds. Tests give their own.
    struct Waits: Sendable {
        /// Record, for the mic's first sound: a muted one gives none, and nothing tells that it is muted.
        var firstSound = 2.0
        /// Record, for system audio to start: macOS's capture service can be stuck, and then never answers.
        var systemAudio = 5.0
        /// The watchdog, before its first look: nothing is overdue sooner.
        var firstLook = SourceHealth.stall
    }

    /// Starts the devices, and waits a few seconds for the mic's first sound and for system audio. Cancelled, it
    /// stops waiting and goes on with what runs by then, so that what the mic has given isn't lost.
    public func start() async throws {
        guard await mic.isAllowed() else {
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
        micWriter.onFirstSound = { [firstSound] in firstSound.continuation.finish() }
        mic.onChunk = { micWriter.append($0) }
        try mic.start(voiceProcessing: options.voiceProcessing, microphoneID: options.microphoneID)
        // At the same time: waiting for the mic first would lose what the others say meanwhile.
        async let heard: Void = untilMicHearsSomething()
        try await beginSystemAudio()
        await heard
        startWatchdog()
    }

    /// A mic gives digital silence for its first second or so (longer with voice processing). Starting
    /// only once it hears something keeps the first words someone says after pressing Record. A mic
    /// that stays silent is reported by the watchdog.
    private func untilMicHearsSomething() async {
        let limit = Task { [firstSound, waits] in
            try await Task.sleep(for: .seconds(waits.firstSound))
            firstSound.continuation.finish()
        }
        // Ends when this is cancelled, too.
        for await _ in firstSound.stream {}
        limit.cancel()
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
    func loudest(at now: Double) -> Float {
        max(micWriter.currentStats.peak(at: now), systemWriter?.currentStats.peak(at: now) ?? 0)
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

    /// The recording ends at the moment this is called, however long the devices take to let go. Async, so that
    /// this never happens on the main actor.
    public func stop() async -> Summary {
        stopped.withLock { $0 = true }
        let end = HostClock.now
        let asleep = HostClock.asleep
        // A pause that is still on ends here.
        let pauses = pausing.withLock { state in
            state.resume(at: end, asleep: asleep)
            return state.done
        }
        let micStats = micWriter.finish(atHostSeconds: end)
        let systemStats = recordsSystemAudio ? systemWriter?.finish(atHostSeconds: end) : nil
        // After a check that is already running.
        watchdogQueue.sync {
            watchdog?.cancel()
            watchdog = nil
        }
        mic.stop()
        if let system {
            // Nobody waits for it: the files are closed, and macOS's capture service never answers while it is stuck.
            Task { await system.stop() }
        }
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
}

// MARK: System audio

extension RecordingSession {
    /// Starts it with the recording. Throws only when the recording can't do without it.
    private func beginSystemAudio() async throws {
        guard let system, let systemWriter else {
            return
        }
        system.onChunk = { [systemMissing] chunk in
            if !systemMissing.withLock({ $0 }) {
                systemWriter.append(chunk)
            }
        }
        system.onStop = { [weak self] byUser in
            self?.systemAudioStopped(byUser: byUser)
        }
        do {
            try await Patience.wait(waits.systemAudio) { [self] in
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

    func restartSystemAudio() {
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
}
