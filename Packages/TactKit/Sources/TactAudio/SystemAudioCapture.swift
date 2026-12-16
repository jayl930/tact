import AVFoundation
import os
import ScreenCaptureKit

/// Everything the Mac plays, via ScreenCaptureKit audio. Chosen over Core Audio process taps because taps go
/// silent when the mic uses voice processing in the same process; ScreenCaptureKit keeps working.
public final class SystemAudioCapture: NSObject, SCStreamOutput, @unchecked Sendable {
    public var onChunk: (@Sendable (AudioChunk) -> Void)?
    /// The stream stopped on its own (display unplugged, system error), or the user stopped it from
    /// macOS's screen recording menu (true).
    public var onStop: (@Sendable (_ byUser: Bool) -> Void)?

    private let audioQueue = DispatchQueue(label: "Kryptic.Tact.system", qos: .userInitiated)
    private let logger = Logger(subsystem: "Kryptic.Tact", category: "SystemAudio")
    private let lock = OSAllocatedUnfairLock()
    private var stream: SCStream?
    let stopObserver = StopObserver()

    override public init() {
        super.init()
        stopObserver.onStop = { [weak self] in self?.stopped($0, $1) }
    }

    public func start() async throws {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            // Logged as it is: every failure here used to read as "not allowed", whatever it was.
            let failure = error as NSError
            let reason = "\(failure.domain) \(failure.code): \(failure.localizedDescription)"
            logger.error("Shareable content failed: \(reason, privacy: .public)")
            if failure.domain == SCStreamErrorDomain, failure.code == SCStreamError.Code.userDeclined.rawValue {
                throw CaptureError.screenRecordingDenied
            }
            throw error
        }
        guard let display = content.displays.first else {
            throw CaptureError.noDisplay
        }
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2
        // Video is required by the API but unused: keep it tiny and slow.
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        let stream = SCStream(
            filter: SCContentFilter(display: display, excludingWindows: []),
            configuration: config,
            delegate: stopObserver.delegate
        )
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: audioQueue)
        try await stream.startCapture()
        let replaced = lock.withLockUnchecked {
            let old = self.stream
            self.stream = stream
            return old
        }
        try? await replaced?.stopCapture()
    }

    public func stop() async {
        let stream = lock.withLockUnchecked {
            let current = self.stream
            self.stream = nil
            return current
        }
        try? await stream?.stopCapture()
    }

    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, let chunk = Self.chunk(from: sampleBuffer) else {
            return
        }
        onChunk?(chunk)
    }

    private func stopped(_ stream: SCStream, _ error: NSError?) {
        logger.error("System audio stopped: \(error?.localizedDescription ?? "no reason", privacy: .public)")
        let current = lock.withLockUnchecked {
            let isCurrent = self.stream === stream
            if isCurrent {
                self.stream = nil
            }
            return isCurrent
        }
        if current {
            onStop?(error?.domain == SCStreamErrorDomain && error?.code == SCStreamError.Code.userStopped.rawValue)
        }
    }

    /// System audio arrives non-interleaved, one AudioBuffer per channel: size the list first.
    static func chunk(from sampleBuffer: CMSampleBuffer) -> AudioChunk? {
        guard let description = sampleBuffer.formatDescription?.audioStreamBasicDescription,
              let format = AVAudioFormat(
                  standardFormatWithSampleRate: description.mSampleRate,
                  channels: description.mChannelsPerFrame
              ) else {
            return nil
        }
        let frames = AVAudioFrameCount(sampleBuffer.numSamples)
        guard frames > 0, let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else {
            return nil
        }
        pcm.frameLength = frames
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer,
            at: 0,
            frameCount: Int32(frames),
            into: pcm.mutableAudioBufferList
        )
        guard status == noErr else {
            return nil
        }
        let host = sampleBuffer.presentationTimeStamp.seconds
        return AudioChunk(copying: pcm, hostSeconds: host.isFinite ? host : HostClock.now, mixdown: true)
    }
}

/// The stream's delegate. It takes the error as optional, which `SCStreamDelegate` doesn't allow in Swift:
/// ScreenCaptureKit has been seen to send none, and that crashes Swift code that expects one.
final class StopObserver: NSObject, @unchecked Sendable {
    var onStop: ((SCStream, NSError?) -> Void)?

    /// Only optional methods are in the protocol, and ScreenCaptureKit asks for this one by name.
    var delegate: any SCStreamDelegate { unsafeBitCast(self, to: (any SCStreamDelegate).self) }

    @objc(stream:didStopWithError:)
    func stream(_ stream: SCStream, didStop error: NSError?) {
        onStop?(stream, error)
    }
}
