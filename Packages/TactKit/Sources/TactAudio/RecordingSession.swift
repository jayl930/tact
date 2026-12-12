import Foundation
import os

/// One meeting being recorded: the mic track, and for Online/Hybrid the system track, on one shared clock.
/// Pause keeps the devices running and just discards audio, so resuming is instant and nothing re-prompts.
public final class RecordingSession: @unchecked Sendable {
    public struct Options: Sendable {
        public var directory: URL
        public var capturesSystemAudio: Bool
        public var voiceProcessing: Bool
        /// `Microphone.id`; nil records from the Mac's default.
        public var microphoneID: String?

        public init(directory: URL, capturesSystemAudio: Bool, voiceProcessing: Bool, microphoneID: String? = nil) {
            self.directory = directory
            self.capturesSystemAudio = capturesSystemAudio
            self.voiceProcessing = voiceProcessing
            self.microphoneID = microphoneID
        }
    }

    public enum Event: Sendable, Equatable {
        /// No audio from a source for a while; recovery is being attempted.
        case sourceStalled(String)
        /// A source could not be recovered. What was captured so far is kept.
        case sourceLost(String)
        /// A source delivers only silence (muted mic, nothing playing, missing permission).
        case sourceSilent(String)
    }

    public struct Summary: Sendable {
        public var duration: Double
        public var micSeconds: Double
        public var systemSeconds: Double?
        public var silencePadded: Double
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
    private var pausedAt: Double?
    private var micRestarts = 0
    private var micLost = false
    private var lastMicRestart: Double = 0
    private var warnedSilent: Set<String> = []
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

    public func start() async throws {
        guard await MicCapture.requestAccess() else {
            throw CaptureError.microphoneDenied
        }
        startHost = HostClock.now
        micWriter.start(atHostSeconds: startHost)
        systemWriter?.start(atHostSeconds: startHost)

        let micWriter = micWriter
        mic.onChunk = { micWriter.append($0) }
        try mic.start(voiceProcessing: options.voiceProcessing, microphoneID: options.microphoneID)

        if let system, let systemWriter {
            system.onChunk = { systemWriter.append($0) }
            system.onStop = { [weak self] reason in
                self?.restartSystemAudio(after: reason)
            }
            do {
                try await system.start()
            } catch {
                mic.stop()
                throw error
            }
        }
        startWatchdog()
    }

    public func pause() {
        let now = HostClock.now
        watchdogQueue.sync { pausedAt = now }
        micWriter.pause(atHostSeconds: now)
        systemWriter?.pause(atHostSeconds: now)
    }

    public func resume() {
        let now = HostClock.now
        watchdogQueue.sync { pausedAt = nil }
        micWriter.resume(atHostSeconds: now)
        systemWriter?.resume(atHostSeconds: now)
    }

    public func stop() async -> Summary {
        stopped.withLock { $0 = true }
        watchdog?.cancel()
        watchdog = nil
        mic.stop()
        await system?.stop()
        let end = HostClock.now
        let micStats = micWriter.finish(atHostSeconds: end)
        let systemStats = systemWriter?.finish(atHostSeconds: end)
        let summary = Summary(
            duration: micStats.secondsWritten,
            micSeconds: micStats.secondsWritten - micStats.silencePadded,
            systemSeconds: systemStats.map { $0.secondsWritten - $0.silencePadded },
            silencePadded: micStats.silencePadded
        )
        logger.info("Stopped: \(summary.duration, format: .fixed(precision: 1)) s, mic audio \(summary.micSeconds, format: .fixed(precision: 1)) s")
        return summary
    }

    // MARK: Watchdog

    private func startWatchdog() {
        let timer = DispatchSource.makeTimerSource(queue: watchdogQueue)
        timer.schedule(deadline: .now() + 5, repeating: 1)
        timer.setEventHandler { [weak self] in
            self?.check()
        }
        timer.resume()
        watchdog = timer
    }

    /// A running engine can stop calling back after Bluetooth churn without reporting an error.
    /// Silence is not failure: only a missing callback counts as a stall.
    private func check() {
        guard pausedAt == nil else {
            return
        }
        let now = HostClock.now
        let micStats = micWriter.currentStats
        let lastMic = micStats.lastChunkHostSeconds ?? startHost
        if now - lastMic > 5, !micLost, now - lastMicRestart > 3 {
            lastMicRestart = now
            micRestarts += 1
            if micRestarts > 3 {
                micLost = true
                onEvent?(.sourceLost("The microphone stopped sending audio."))
            } else {
                onEvent?(.sourceStalled("Microphone"))
                do {
                    try mic.restart()
                } catch {
                    logger.error("Mic restart failed: \(error.localizedDescription, privacy: .public)")
                }
            }
        } else if now - lastMic <= 5 {
            micRestarts = 0
        }

        warnIfSilent("Microphone", lastLoud: micStats.lastLoudHostSeconds, now: now)
        if let systemWriter {
            warnIfSilent("System audio", lastLoud: systemWriter.currentStats.lastLoudHostSeconds, now: now, after: 120)
        }
    }

    private func warnIfSilent(_ name: String, lastLoud: Double?, now: Double, after seconds: Double = 30) {
        guard !warnedSilent.contains(name), now - (lastLoud ?? startHost) > seconds else {
            return
        }
        warnedSilent.insert(name)
        onEvent?(.sourceSilent(name))
    }

    private func restartSystemAudio(after reason: String) {
        Task { [weak self] in
            guard let self, let system else {
                return
            }
            try? await Task.sleep(for: .seconds(1))
            guard !stopped.withLock({ $0 }) else {
                return
            }
            do {
                try await system.start()
                if stopped.withLock({ $0 }) {
                    await system.stop()
                    return
                }
                logger.info("System audio restarted after: \(reason, privacy: .public)")
            } catch {
                onEvent?(.sourceLost("System audio stopped: \(reason)"))
            }
        }
    }
}
