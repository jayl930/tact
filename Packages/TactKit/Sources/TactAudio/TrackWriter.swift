import AVFoundation
import os

/// Writes one track as 48 kHz mono AAC, placing every chunk on the shared timeline. The file type
/// follows the URL's extension; recordings use .aac (ADTS) so a crash leaves a readable file.
/// All work happens on its own serial queue; `append` is safe to call from any thread.
public final class TrackWriter: @unchecked Sendable {
    public static let sampleRate: Double = 48_000

    public struct Stats: Sendable, Equatable {
        public var secondsWritten: Double
        public var silencePadded: Double
        public var lastChunkHostSeconds: Double?
        public var lastLoudHostSeconds: Double?
        /// Anything above digital silence. A mic that gives none is off: a closed MacBook lid, say.
        public var lastSoundHostSeconds: Double?
        /// The loudest sample of the last chunk, 0...1: how loud it is right now.
        public var lastPeak: Float = 0
        /// How much of what was written is loud.
        public var sound = SoundAmount()
    }

    /// A chunk whose loudest sample is over this is loud (-66 dB).
    private static let loudPeak: Float = 0.0005

    /// The audio can't be written any more (a full disk, say). Called once.
    public var onFailure: (@Sendable (String) -> Void)?
    /// Set by `listen`. Only touched on `queue`.
    private var onWritten: (@Sendable (WrittenAudio) -> Void)?

    private let queue: DispatchQueue
    private let file: AVAudioFile
    private let outputFormat: AVAudioFormat
    private var timeline = TrackTimeline(sampleRate: TrackWriter.sampleRate)
    private var converter: AVAudioConverter?
    private var converterInputRate: Double = 0
    private var stats = Stats(secondsWritten: 0, silencePadded: 0)
    private var sound = SoundRuns(sampleRate: TrackWriter.sampleRate)
    private var failed = false
    /// After `finish`: a buffer still in flight from a capture thread is dropped, not written.
    private var closed = false
    private let logger: Logger

    public init(url: URL, name: String) throws {
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Self.sampleRate,
            channels: 1,
            interleaved: false
        ) else {
            throw CaptureError.unsupportedFormat
        }
        outputFormat = format
        file = try AVAudioFile(
            forWriting: url,
            settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: Self.sampleRate,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 96_000,
            ],
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        queue = DispatchQueue(label: "Kryptic.Tact.writer.\(name)", qos: .userInitiated)
        logger = Logger(subsystem: "Kryptic.Tact", category: "Writer.\(name)")
    }

    public func start(atHostSeconds time: Double) {
        queue.sync { timeline.start(atHostSeconds: time) }
    }

    public func pause(atHostSeconds time: Double) {
        queue.async {
            self.timeline.pause(atHostSeconds: time)
            self.onWritten?(.paused)
        }
    }

    public func resume(atHostSeconds time: Double) {
        queue.async { self.timeline.resume(atHostSeconds: time) }
    }

    /// Tells what goes into the file from here on, on the writer's queue: whoever listens must only pass it
    /// on. nil stops it. Can change at any time: the change takes its place between two chunks, so capturing
    /// never notices. Silence that fills a gap isn't told, it shows in the next start.
    public func listen(_ onWritten: (@Sendable (WrittenAudio) -> Void)?) {
        queue.async { self.onWritten = onWritten }
    }

    public func append(_ chunk: AudioChunk) {
        queue.async { self.write(chunk) }
    }

    public var currentStats: Stats {
        queue.sync { stats }
    }

    /// Pads the end to the shared length and closes the file.
    public func finish(atHostSeconds time: Double) -> Stats {
        queue.sync {
            guard !closed else {
                return stats
            }
            let missing = timeline.finalPadding(atHostSeconds: time)
            writeSilence(missing)
            stats.silencePadded += Double(missing) / Self.sampleRate
            stats.secondsWritten = timeline.secondsWritten
            file.close()
            closed = true
            return stats
        }
    }

    private func write(_ chunk: AudioChunk) {
        guard !failed, !closed, let converted = convert(chunk.buffer) else {
            return
        }
        stats.lastChunkHostSeconds = chunk.hostSeconds
        let peak = chunk.peak
        stats.lastPeak = peak
        let isLoud = peak > Self.loudPeak
        if isLoud {
            stats.lastLoudHostSeconds = chunk.hostSeconds
        }
        if peak > 0.00001 {
            stats.lastSoundHostSeconds = chunk.hostSeconds
        }
        let frames = Int(converted.frameLength)
        switch timeline.place(frames: frames, atHostSeconds: chunk.hostSeconds) {
        case .drop:
            // While paused every chunk is dropped on purpose.
            guard !timeline.isPaused else {
                return
            }
            logger.info("Late chunk of \(Double(frames) / Self.sampleRate, format: .fixed(precision: 2)) s dropped")
            return
        case .write(let silence):
            if silence > 0 {
                stats.silencePadded += Double(silence) / Self.sampleRate
                logger.info("Gap of \(Double(silence) / Self.sampleRate, format: .fixed(precision: 2)) s filled")
            }
            writeSilence(silence)
            writeBuffer(converted, isLoud: isLoud)
            tell(converted)
        case .trim(let overlap):
            // Small overlaps are clock jitter; only one a listener could hear is worth a line.
            if Double(overlap) / Self.sampleRate > 0.05 {
                logger.info("Overlap of \(Double(overlap) / Self.sampleRate, format: .fixed(precision: 2)) s trimmed")
            }
            guard let trimmed = Self.dropFirst(overlap, of: converted) else {
                return
            }
            writeBuffer(trimmed, isLoud: isLoud)
            tell(trimmed)
        }
        stats.secondsWritten = timeline.secondsWritten
    }

    /// After `timeline` placed it: the buffer ends where the track does.
    private func tell(_ buffer: AVAudioPCMBuffer) {
        guard let onWritten, !failed, let data = buffer.floatChannelData?[0] else {
            return
        }
        let samples = Array(UnsafeBufferPointer(start: data, count: Int(buffer.frameLength)))
        onWritten(.samples(samples, start: timeline.secondsWritten - Double(samples.count) / Self.sampleRate))
    }

    private func convert(_ input: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let rate = input.format.sampleRate
        if rate == Self.sampleRate {
            return input
        }
        if converter == nil || converterInputRate != rate {
            converter = AVAudioConverter(from: input.format, to: outputFormat)
            converterInputRate = rate
        }
        guard let converter else {
            return nil
        }
        let capacity = AVAudioFrameCount((Double(input.frameLength) * Self.sampleRate / rate).rounded(.up)) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else {
            return nil
        }
        let feed = OneBuffer(input)
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            feed.next(status)
        }
        if let error {
            logger.error("Convert failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        return output.frameLength > 0 ? output : nil
    }

    /// After `timeline` placed it: a loud buffer ends where the track does.
    private func writeBuffer(_ buffer: AVAudioPCMBuffer, isLoud: Bool = false) {
        if isLoud {
            sound.add(frames: Int64(buffer.frameLength), endingAt: timeline.framesWritten)
            stats.sound = sound.amount
        }
        do {
            try file.write(from: buffer)
        } catch {
            if !failed {
                failed = true
                onFailure?(error.localizedDescription)
            }
            logger.error("Write failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func writeSilence(_ frames: Int) {
        var remaining = frames
        while remaining > 0 {
            let count = min(remaining, Int(Self.sampleRate))
            guard let silence = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: AVAudioFrameCount(count)) else {
                return
            }
            silence.frameLength = AVAudioFrameCount(count) // zero-filled on allocation
            writeBuffer(silence)
            remaining -= count
        }
    }

    private static func dropFirst(_ frames: Int, of buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let remaining = Int(buffer.frameLength) - frames
        guard remaining > 0,
              let out = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: AVAudioFrameCount(remaining)),
              let src = buffer.floatChannelData?[0],
              let dst = out.floatChannelData?[0] else {
            return nil
        }
        dst.update(from: src + frames, count: remaining)
        out.frameLength = AVAudioFrameCount(remaining)
        return out
    }
}

extension TrackWriter {
    /// `Stats.sound` of a track that was never finished, read from its file. Reads until there are `enough`
    /// seconds of long sound. Nil when the file can't be read, or not to its end.
    public static func sound(in url: URL, enough: Double) -> SoundAmount? {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1_024) else {
            return nil
        }
        var sound = SoundRuns(sampleRate: file.processingFormat.sampleRate)
        // One that was cut off reads up to there. A throw is damage, and what comes after it isn't known.
        while sound.seconds < enough, file.framePosition < file.length {
            guard (try? file.read(into: buffer)) != nil, buffer.frameLength > 0 else {
                return nil
            }
            if buffer.peak > loudPeak {
                sound.add(frames: Int64(buffer.frameLength), endingAt: file.framePosition)
            }
        }
        return sound.amount
    }
}

public enum CaptureError: LocalizedError, Sendable {
    case unsupportedFormat
    case noMicrophone
    case microphoneDenied
    case screenRecordingDenied
    case noDisplay

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat: "This audio format isn't supported."
        case .noMicrophone: "No microphone is available."
        case .microphoneDenied: "Tact needs microphone access. Allow it in System Settings › Privacy & Security › Microphone."
        case .screenRecordingDenied:
            "Online and hybrid meetings need Screen & System Audio Recording. Allow Tact in System Settings › Privacy & Security."
        case .noDisplay: "No display found for system audio capture."
        }
    }
}

/// Hands the converter one buffer, then says there is no more for now. The converter calls its input
/// block synchronously inside `convert`, so nothing here runs concurrently.
private final class OneBuffer: @unchecked Sendable {
    private var buffer: AVAudioPCMBuffer?

    init(_ buffer: AVAudioPCMBuffer) {
        self.buffer = buffer
    }

    func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
        guard let buffer else {
            status.pointee = .noDataNow
            return nil
        }
        self.buffer = nil
        status.pointee = .haveData
        return buffer
    }
}
