import AVFoundation
import os
import Testing
@testable import TactAudio

/// A microphone that gives what a test tells it to.
final class MadeUpMic: MicSource, @unchecked Sendable {
    var onChunk: (@Sendable (AudioChunk) -> Void)?
    /// Runs once it has started.
    var onStart: (@Sendable () -> Void)?
    /// The value of the one chunk that comes as it starts.
    private let first: Float

    init(first: Float = 0.2) {
        self.first = first
    }

    func isAllowed() async -> Bool { true }

    func start(voiceProcessing: Bool, microphoneID: String?) throws {
        try give(first)
        onStart?()
    }

    func restart() throws {}

    func stop() {}

    func isUsingDefaultInstead() -> Bool { false }

    func give(_ value: Float) throws {
        onChunk?(try AudioChunk.steady(at: HostClock.now, value))
    }
}

/// System audio that gives nothing, and can be stuck as macOS's capture service.
final class MadeUpSystemAudio: SystemSource, @unchecked Sendable {
    enum Call: Sendable {
        case start, stop
    }

    var onChunk: (@Sendable (AudioChunk) -> Void)?
    var onStop: (@Sendable (_ byUser: Bool) -> Void)?
    /// Runs once it has started.
    var onStart: (@Sendable () -> Void)?
    /// What it was asked to do, in order.
    let calls = AsyncStream<Call>.makeStream()

    private let isStuck = OSAllocatedUnfairLock(initialState: false)
    private let recovery = AsyncStream<Void>.makeStream()

    func start() async throws {
        calls.continuation.yield(.start)
        onStart?()
    }

    func stop() async {
        calls.continuation.yield(.stop)
        if isStuck.withLock({ $0 }) {
            for await _ in recovery.stream {}
        }
    }

    /// From here on `stop` only answers after `recover`.
    func getStuck() {
        isStuck.withLock { $0 = true }
    }

    func recover() {
        recovery.continuation.finish()
    }
}

extension AudioChunk {
    /// A chunk of the same value all through.
    static func steady(
        at hostSeconds: Double, _ value: Float = 0.2, seconds: Double = 0.1, rate: Double = TrackWriter.sampleRate
    ) throws -> AudioChunk {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let frames = Int((seconds * rate).rounded())
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
        buffer.frameLength = AVAudioFrameCount(frames)
        let samples = try #require(buffer.floatChannelData?[0])
        for i in 0..<frames {
            samples[i] = value
        }
        return try #require(AudioChunk(copying: buffer, hostSeconds: hostSeconds, mixdown: false))
    }
}
