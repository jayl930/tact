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
        /// When the last chunk began.
        public var lastChunkHostSeconds: Double?
        /// How long the last chunk was: a microphone at a low sample rate gives fewer and longer ones.
        public var lastChunkSeconds = 0.0
        public var lastLoudHostSeconds: Double?
        /// Anything above digital silence. A mic that gives none is off: a closed MacBook lid, say.
        public var lastSoundHostSeconds: Double?
        /// The loudest sample of the last chunk, 0...1.
        public var lastPeak: Float = 0
        /// How much of what was written is loud.
        public var sound = SoundAmount()

        /// How loud it is right now: `lastPeak`, or 0 when nothing has come in for a moment. A chunk comes once
        /// it is full, so the last one counts until the next is due, and a little longer.
        func peak(at now: Double) -> Float {
            guard let lastChunkHostSeconds, now - lastChunkHostSeconds < 2 * lastChunkSeconds + 0.3 else {
                return 0
            }
            return lastPeak
        }
    }

    /// A chunk whose loudest sample is over this is loud (-66 dB).
    private static let loudPeak: Float = 0.0005
    /// One whose loudest sample is over this is more than digital silence.
    private static let soundPeak: Float = 0.00001

    /// The audio can't be written any more (a full disk, say). Called once.
    public var onFailure: (@Sendable (String) -> Void)?
    /// The first chunk that is more than digital silence came. Called once; set it before the first chunk.
    var onFirstSound: (@Sendable () -> Void)?
    /// Set by `listen`. Only touched on `queue`.
    private var onWritten: (@Sendable (WrittenAudio) -> Void)?

    private let queue: DispatchQueue
    private let file: AVAudioFile
    private let outputFormat: AVAudioFormat
    private var timeline = TrackTimeline(sampleRate: TrackWriter.sampleRate)
    private var converter: AVAudioConverter?
    private var converterInputRate: Double = 0
    /// Changed only on `queue`. In a lock, so that whoever asks never waits for what is being written.
    private let stats = OSAllocatedUnfairLock(initialState: Stats(secondsWritten: 0, silencePadded: 0))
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

    /// As far as it is written: a chunk that was just appended may not be in it yet.
    public var currentStats: Stats {
        stats.withLock { $0 }
    }

    /// Writes the silence that is missing up to a time, for a source that gives nothing. Done as time passes,
    /// there is little left to write once it is back or at Stop. One that goes on has nothing missing by then.
    public func fill(toHostSeconds time: Double) {
        queue.async {
            guard !self.failed, !self.closed else {
                return
            }
            self.pad(toHostSeconds: time)
        }
    }

    /// Pads the end to the shared length and closes the file.
    public func finish(atHostSeconds time: Double) -> Stats {
        queue.sync {
            guard !closed else {
                return currentStats
            }
            pad(toHostSeconds: time)
            file.close()
            closed = true
            return currentStats
        }
    }

    private func pad(toHostSeconds time: Double) {
        let missing = timeline.fill(toHostSeconds: time)
        guard missing > 0 else {
            return
        }
        writeSilence(missing)
        let written = timeline.secondsWritten
        stats.withLock {
            $0.silencePadded += Double(missing) / Self.sampleRate
            $0.secondsWritten = written
        }
    }

    private func write(_ chunk: AudioChunk) {
        guard !failed, !closed, let converted = convert(chunk.buffer) else {
            return
        }
        // Before it is written: the silence of a gap ahead of it takes a moment, and its source is back already.
        let isLoud = note(chunk)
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
                stats.withLock { $0.silencePadded += Double(silence) / Self.sampleRate }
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
        let written = timeline.secondsWritten
        stats.withLock { $0.secondsWritten = written }
    }

    /// What a chunk tells about its source, whether it is written or not. True when it is loud.
    private func note(_ chunk: AudioChunk) -> Bool {
        let peak = chunk.peak
        let isLoud = peak > Self.loudPeak
        let hasSound = peak > Self.soundPeak
        let isFirstSound = stats.withLock { stats in
            let isFirst = hasSound && stats.lastSoundHostSeconds == nil
            stats.lastChunkHostSeconds = chunk.hostSeconds
            stats.lastChunkSeconds = Double(chunk.buffer.frameLength) / chunk.buffer.format.sampleRate
            stats.lastPeak = peak
            if isLoud {
                stats.lastLoudHostSeconds = chunk.hostSeconds
            }
            if hasSound {
                stats.lastSoundHostSeconds = chunk.hostSeconds
            }
            return isFirst
        }
        if isFirstSound {
            onFirstSound?()
        }
        return isLoud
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
            let amount = sound.amount
            stats.withLock { $0.sound = amount }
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
