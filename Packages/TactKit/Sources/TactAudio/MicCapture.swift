import AVFoundation
import CoreAudio
import os

/// The Mac's microphone via AVAudioEngine.
///
/// A configuration change starts the same engine again, holding on to the microphone; a new engine is
/// built when the input itself changed (AirPods in or out, the chosen microphone gone or back) or when
/// starting the same one didn't bring audio back. With voice processing the input is a multichannel
/// layout, so only channel 0 is taken. Route changes arrive in bursts and are debounced.
public final class MicCapture: @unchecked Sendable {
    public var onChunk: (@Sendable (AudioChunk) -> Void)?
    /// The microphone went away and couldn't be started again. Nothing more comes, unless `restart` or a new
    /// `start` brings it back. Called on a queue of its own, where `stop` may not be called. Set it before `start`.
    public var onLost: (@Sendable (any Error) -> Void)?

    private let queue = DispatchQueue(label: "Kryptic.Tact.mic", qos: .userInitiated)
    private let logger = Logger(subsystem: "Kryptic.Tact", category: "Mic")
    private var engine: AVAudioEngine?
    private var voiceProcessing = false
    private var microphoneID: String?
    /// The chosen microphone wasn't connected at the last build.
    private var usingDefaultInstead = false
    private var generation = 0
    private var observer: (any NSObjectProtocol)?
    private var pendingRestart: DispatchWorkItem?
    /// Set by `stop`, so a watchdog restart or a route change that is already on its way can't
    /// turn the microphone back on.
    private var stopped = false
    /// The Mac's default input when the engine was built: a change of it is AirPods in or out.
    private var defaultInput: AudioDeviceID?

    public init() {}

    /// Records from this microphone, or from the Mac's default when it is nil or not connected.
    public func start(voiceProcessing: Bool, microphoneID: String?) throws {
        try queue.sync {
            self.voiceProcessing = voiceProcessing
            self.microphoneID = microphoneID
            stopped = false
            try build()
        }
    }

    public func stop() {
        queue.sync {
            stopped = true
            teardown()
        }
    }

    /// Starts the microphone again when callbacks stop (the watchdog): the same engine first, as for a
    /// configuration change, and a new one only if that fails or the default input changed.
    public func restart() throws {
        try queue.sync {
            guard !stopped else {
                return
            }
            // The same engine once; if the watchdog comes back, it didn't help, so a new one.
            if !watchdogResumed, !inputChanged, let engine, (try? resume(engine)) != nil {
                watchdogResumed = true
                return
            }
            try build()
        }
    }

    /// True while the Mac's default microphone records because the chosen one isn't connected. Goes back
    /// to the chosen one as soon as it is.
    func isUsingDefaultInstead() -> Bool {
        queue.sync {
            guard usingDefaultInstead, let microphoneID else {
                return false
            }
            if Microphone.deviceID(for: microphoneID) != nil {
                scheduleRestart()
                return false
            }
            return true
        }
    }

    private func build() throws {
        teardown()
        watchdogResumed = false
        generation += 1
        let current = generation
        let engine = AVAudioEngine()
        let input = engine.inputNode
        if voiceProcessing {
            try input.setVoiceProcessingEnabled(true)
            input.voiceProcessingOtherAudioDuckingConfiguration = AVAudioVoiceProcessingOtherAudioDuckingConfiguration(
                enableAdvancedDucking: false,
                duckingLevel: .min
            )
        }
        // Looked up on every build, so unplugging the chosen mic falls back to the Mac's default.
        let device = microphoneID.flatMap(Microphone.deviceID)
        usingDefaultInstead = microphoneID != nil && device == nil
        defaultInput = Self.defaultInputDevice()
        if let device {
            try Self.setInput(device, on: input)
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw CaptureError.noMicrophone
        }
        logger.info("Mic \(format.sampleRate) Hz, \(format.channelCount) ch, voice processing \(self.voiceProcessing)")
        // Without voice processing every channel counts: the mic may be in an interface's second input.
        let mixdown = !voiceProcessing
        input.installTap(onBus: 0, bufferSize: 4_096, format: nil) { [weak self] buffer, time in
            guard let self, current == self.generationSnapshot else {
                return
            }
            let host = time.isHostTimeValid ? HostClock.seconds(time.hostTime) : HostClock.now
            if let chunk = AudioChunk(copying: buffer, hostSeconds: host, mixdown: mixdown) {
                self.onChunk?(chunk)
            }
        }
        engine.prepare()
        try engine.start()
        self.engine = engine
        generationLock.withLock { generationValue = current }

        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { [weak self] _ in
            self?.scheduleRestart()
        }
    }

    /// Starts the same engine again after a configuration change. Opening a Bluetooth microphone puts the
    /// earphones in call mode, which is a change that stops the engine; throwing it away let go of the
    /// microphone, the earphones went back to music mode, and the next build started it all again, about
    /// every second, cutting the call's sound. The same engine, started again quickly, keeps hold of it.
    private func resume(_ engine: AVAudioEngine) throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw CaptureError.noMicrophone
        }
        let current = generation
        let mixdown = !voiceProcessing
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 4_096, format: nil) { [weak self] buffer, time in
            guard let self, current == self.generationSnapshot else {
                return
            }
            let host = time.isHostTimeValid ? HostClock.seconds(time.hostTime) : HostClock.now
            if let chunk = AudioChunk(copying: buffer, hostSeconds: host, mixdown: mixdown) {
                self.onChunk?(chunk)
            }
        }
        engine.prepare()
        try engine.start()
        logger.info("Mic resumed at \(format.sampleRate) Hz, \(format.channelCount) ch")
    }

    /// The input isn't the one the engine was built for: the default changed, or the chosen microphone
    /// went missing or came back. Starting the same engine again would keep the old one.
    private var inputChanged: Bool {
        if let microphoneID, (Microphone.deviceID(for: microphoneID) == nil) != usingDefaultInstead {
            return true
        }
        // A chosen microphone that is connected doesn't care which one is the default.
        if microphoneID != nil, !usingDefaultInstead {
            return false
        }
        return defaultInput != Self.defaultInputDevice()
    }

    /// The watchdog's last restart started the same engine again, without building a new one.
    private var watchdogResumed = false

    /// Route changes acted on lately, to stop if they keep coming.
    private var recentChanges: [Double] = []

    private static func setInput(_ device: AudioDeviceID, on input: AVAudioInputNode) throws {
        guard let unit = input.audioUnit else {
            throw CaptureError.noMicrophone
        }
        // Element 1 is the input side. With voice processing the same unit also drives the speakers
        // (element 0), which must stay on the Mac's output.
        var device = device
        let status = AudioUnitSetProperty(
            unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global,
            1, &device, UInt32(MemoryLayout<AudioDeviceID>.size)
        )
        guard status == noErr else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    private func teardown() {
        pendingRestart?.cancel()
        pendingRestart = nil
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        observer = nil
        guard let engine else {
            return
        }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        if engine.inputNode.isVoiceProcessingEnabled {
            try? engine.inputNode.setVoiceProcessingEnabled(false)
        }
        self.engine = nil
        generationLock.withLock { generationValue = -1 }
    }

    /// A configuration change, once the burst settles: a new engine if the input itself changed, else the
    /// same one started again. Picking a microphone makes the engine report a change itself and go on
    /// recording: a running engine is left alone, since rebuilding for that would never end.
    private func scheduleRestart() {
        queue.async { [weak self] in
            guard let self else {
                return
            }
            pendingRestart?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, !stopped else {
                    return
                }
                if inputChanged {
                    logger.info("Microphone input changed; rebuilding mic engine")
                    do {
                        try build()
                    } catch {
                        logger.error("Mic rebuild failed: \(error.localizedDescription, privacy: .public)")
                        onLost?(error)
                    }
                    return
                }
                if engine?.isRunning == true {
                    return
                }
                // Changes that keep coming are the engine answering itself: leave it to the watchdog,
                // which waits longer each time, rather than flip the microphone every second.
                let now = HostClock.now
                recentChanges = recentChanges.filter { now - $0 < 10 } + [now]
                guard recentChanges.count <= 3 else {
                    logger.warning("Audio route keeps changing; leaving the mic to the watchdog")
                    onLost?(CaptureError.noMicrophone)
                    return
                }
                do {
                    if let engine {
                        logger.info("Audio configuration changed; resuming the mic engine")
                        try resume(engine)
                    } else {
                        try build()
                    }
                } catch {
                    logger.error("Mic restart after a route change failed: \(error.localizedDescription, privacy: .public)")
                    do {
                        try build()
                    } catch {
                        onLost?(error)
                    }
                }
            }
            pendingRestart = work
            // Short: the microphone is let go while the engine stays stopped.
            queue.asyncAfter(deadline: .now() + 0.15, execute: work)
        }
    }

    static func defaultInputDevice() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    // The tap runs on a real-time thread: read the generation without touching `queue`.
    private let generationLock = OSAllocatedUnfairLock()
    private var generationValue = -1
    private var generationSnapshot: Int { generationLock.withLock { generationValue } }

    public static func requestAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .audio)
        default: false
        }
    }
}
