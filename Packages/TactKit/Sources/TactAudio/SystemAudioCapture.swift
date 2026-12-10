import AVFoundation
import os
import ScreenCaptureKit

/// Everything the Mac plays, via ScreenCaptureKit audio. Chosen over Core Audio process taps because taps go
/// silent when the mic uses voice processing in the same process; ScreenCaptureKit was verified to keep working.
public final class SystemAudioCapture: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    public var onChunk: (@Sendable (AudioChunk) -> Void)?
    /// The stream stopped on its own (permission revoked, user stopped sharing, system error).
    public var onStop: (@Sendable (String) -> Void)?

    private let audioQueue = DispatchQueue(label: "Kryptic.Tact.system", qos: .userInitiated)
    private let logger = Logger(subsystem: "Kryptic.Tact", category: "SystemAudio")
    private let lock = OSAllocatedUnfairLock()
    private var stream: SCStream?

    override public init() {
        super.init()
    }

    public func start() async throws {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw CaptureError.screenRecordingDenied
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
            delegate: self
        )
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: audioQueue)
        try await stream.startCapture()
        lock.withLockUnchecked { self.stream = stream }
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

    public func stream(_ stream: SCStream, didStopWithError error: any Error) {
        logger.error("System audio stopped: \(error.localizedDescription, privacy: .public)")
        lock.withLockUnchecked { self.stream = nil }
        onStop?(error.localizedDescription)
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
