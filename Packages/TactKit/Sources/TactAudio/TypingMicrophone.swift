import AVFoundation

/// Where voice typing's sound comes from: `MicCapture`. Tests give one of their own.
protocol TypingSource: AnyObject, Sendable {
    var onChunk: (@Sendable (AudioChunk) -> Void)? { get set }
    /// It gives no more sound and can't be started again.
    var onLost: (@Sendable (any Error) -> Void)? { get set }
    /// - Parameter microphoneID: as in `TypingMicrophone.start`.
    func listen(to microphoneID: String?) throws
    func stop()
}

extension MicCapture: TypingSource {
    func listen(to microphoneID: String?) throws {
        let isConnected = microphoneID.map { Microphone.deviceID(for: $0) != nil } ?? false
        try start(voiceProcessing: false, microphoneID: isConnected ? microphoneID : Microphone.insteadOfBluetooth())
    }
}

/// The microphone for voice typing: what is said goes on as it comes, and nothing of it is written anywhere.
/// It has an engine of its own, so a recording that runs at the same time doesn't notice.
///
/// Starting waits for the device, which takes a tenth of a second or three, and stopping waits for a start
/// that is under way: neither is for the main thread.
public final class TypingMicrophone: @unchecked Sendable {
    /// What is heard, each on a queue of the microphone's own.
    public struct Listener: Sendable {
        /// 16 kHz mono in order, with the seconds since the first sample.
        public var onAudio: @Sendable ([Float], Double) -> Void
        /// 0...1, one for every 20 ms of sound.
        public var onLevels: @Sendable ([Float]) -> Void
        /// The microphone went away, and nothing more is heard. All that was heard before has been handed over.
        public var onLost: @Sendable (any Error) -> Void

        public init(
            onAudio: @escaping @Sendable ([Float], Double) -> Void,
            onLevels: @escaping @Sendable ([Float]) -> Void,
            onLost: @escaping @Sendable (any Error) -> Void
        ) {
            self.onAudio = onAudio
            self.onLevels = onLevels
            self.onLost = onLost
        }
    }

    /// Seconds to wait for sound that should be there already. A device that stopped giving any doesn't say so.
    static let patience = 0.5

    /// One start and one stop at a time.
    private let control = DispatchQueue(label: "Kryptic.Tact.typing.control", qos: .userInitiated)
    /// Where what is heard is worked on and handed over, in order.
    private let hearing = DispatchQueue(label: "Kryptic.Tact.typing.hearing", qos: .userInitiated)
    private let patience: Double
    private let makeSource: @Sendable () -> any TypingSource
    /// Only touched on `control`.
    private var running: (mic: any TypingSource, ear: TypingEar)?

    public convenience init() {
        self.init(source: { MicCapture() })
    }

    /// `patience`: tests give one that is over at once, or never.
    init(patience: Double = TypingMicrophone.patience, source: @escaping @Sendable () -> any TypingSource) {
        self.patience = patience
        makeSource = source
    }

    /// - Parameter microphoneID: `Microphone.id`; nil, or one that isn't connected, is up to Tact.
    public func start(microphoneID: String?, for listener: Listener) throws {
        try control.sync {
            end()
            // A new one each time: nothing that is late from the last one can get in here.
            let mic = makeSource()
            let ear = TypingEar(onAudio: listener.onAudio, onLevels: listener.onLevels)
            mic.onChunk = { [hearing] chunk in
                hearing.async { ear.hear(chunk) }
            }
            mic.onLost = { [hearing] error in
                hearing.async {
                    // Stopped before that, nobody misses it.
                    if ear.close() {
                        listener.onLost(error)
                    }
                }
            }
            running = (mic, ear)
            do {
                try mic.listen(to: microphoneID)
            } catch {
                end()
                throw error
            }
        }
    }

    /// Goes on until all that was said up to `time`, on `HostClock`, has arrived: sound takes a moment to get here.
    /// Then it stops. `done` is called once all of it has been handed over, and nothing comes after it. A `start` or
    /// `stop` in the meantime ends it at once, with what there is. `done` gets true when the microphone had given sound
    /// and stopped that before `time`: what was said since is missing.
    public func finish(at time: Double, done: @escaping @Sendable (_ isCutShort: Bool) -> Void) {
        control.async { [self] in
            guard let ear = running?.ear else {
                done(false)
                return
            }
            hearing.async { [self] in
                ear.finish(at: time) { [self] isCutShort in
                    done(isCutShort)
                    // Not here: ending it waits for this queue.
                    control.async { [self] in
                        if running?.ear === ear {
                            end()
                        }
                    }
                }
            }
            // It may have begun only now.
            let wait = max(0, time - HostClock.now) + patience
            hearing.asyncAfter(deadline: .now() + wait) { ear.giveUp() }
        }
    }

    /// Stops at once. What was heard so far has been handed over when it returns, and nothing comes after it.
    public func stop() {
        control.sync { end() }
    }

    private func end() {
        guard let (mic, ear) = running else {
            return
        }
        running = nil
        mic.stop()
        hearing.sync { _ = ear.close() }
    }
}

/// What one dictation hears. Only touched on the microphone's `hearing` queue.
final class TypingEar: @unchecked Sendable {
    private var sound = TypingSound()
    private var meter = TypingMeter()
    private var isClosed = false
    /// Everything up to here was heard, on `HostClock`.
    private var heardUntil = -Double.infinity
    /// When it may close, and who waits for that.
    private var finishing: (time: Double, done: @Sendable (_ isCutShort: Bool) -> Void)?
    private let onAudio: @Sendable ([Float], Double) -> Void
    private let onLevels: @Sendable ([Float]) -> Void

    init(onAudio: @escaping @Sendable ([Float], Double) -> Void, onLevels: @escaping @Sendable ([Float]) -> Void) {
        self.onAudio = onAudio
        self.onLevels = onLevels
    }

    func hear(_ chunk: AudioChunk) {
        // A buffer that was on its way while the engine stopped.
        guard !isClosed else {
            return
        }
        tell(sound.add(chunk.buffer))
        heardUntil = chunk.hostSeconds + Double(chunk.buffer.frameLength) / chunk.buffer.format.sampleRate
        closeWhenDone()
    }

    /// Closes once it has heard everything up to `time`, or is closed, and calls `done` then. That gets true after
    /// `giveUp`, if there was sound before.
    func finish(at time: Double, done: @escaping @Sendable (_ isCutShort: Bool) -> Void) {
        guard !isClosed else {
            done(false)
            return
        }
        finishing = (time, done)
        closeWhenDone()
    }

    private func closeWhenDone() {
        if let finishing, heardUntil >= finishing.time {
            _ = close()
        }
    }

    /// Hands over the last few milliseconds, which wait in the converter. False when it was closed already.
    func close() -> Bool {
        end(isCutShort: false)
    }

    /// The sound that should be there by now never came.
    func giveUp() {
        // Without any sound at all there is nothing that is cut short.
        _ = end(isCutShort: heardUntil > -Double.infinity)
    }

    private func end(isCutShort: Bool) -> Bool {
        guard !isClosed else {
            return false
        }
        isClosed = true
        tell(sound.finish())
        finishing?.done(isCutShort)
        finishing = nil
        return true
    }

    private func tell(_ piece: TypingSound.Piece?) {
        guard let piece else {
            return
        }
        onAudio(piece.samples, piece.start)
        let levels = meter.add(piece.samples)
        if !levels.isEmpty {
            onLevels(levels)
        }
    }
}

/// Turns mono buffers of any sample rate into one stream of 16 kHz, without a seam between them.
struct TypingSound {
    struct Piece: Equatable {
        /// Seconds since the first sample of all.
        var start: Double
        var samples: [Float]
    }

    static let sampleRate = 16_000.0

    private var converter: AVAudioConverter?
    /// Samples given out so far.
    private var count = 0

    mutating func add(_ buffer: AVAudioPCMBuffer) -> Piece? {
        let rate = buffer.format.sampleRate
        guard buffer.frameLength > 0, rate > 0 else {
            return nil
        }
        var samples: [Float] = []
        // Another microphone took over: the end of the last one first.
        if let converter, converter.inputFormat.sampleRate != rate {
            samples = Self.rest(of: converter)
            self.converter = nil
        }
        if rate == Self.sampleRate {
            samples += Self.samples(of: buffer)
        } else {
            converter = converter ?? Self.format.flatMap { AVAudioConverter(from: buffer.format, to: $0) }
            if let converter {
                let frames = (Double(buffer.frameLength) * Self.sampleRate / rate).rounded(.up)
                samples += Self.convert(Feed(buffer, then: .noDataNow), with: converter, frames: AVAudioFrameCount(frames) + 64)
            }
        }
        return piece(of: samples)
    }

    /// What the converter still holds, once no more comes.
    mutating func finish() -> Piece? {
        let rest = converter.map(Self.rest) ?? []
        converter = nil
        return piece(of: rest)
    }

    private mutating func piece(of samples: [Float]) -> Piece? {
        guard !samples.isEmpty else {
            return nil
        }
        defer { count += samples.count }
        return Piece(start: Double(count) / Self.sampleRate, samples: samples)
    }

    private static var format: AVAudioFormat? {
        AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)
    }

    private static func rest(of converter: AVAudioConverter) -> [Float] {
        convert(Feed(nil, then: .endOfStream), with: converter, frames: 1_024)
    }

    private static func convert(_ feed: Feed, with converter: AVAudioConverter, frames: AVAudioFrameCount) -> [Float] {
        guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: frames) else {
            return []
        }
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            feed.next(status)
        }
        return error == nil ? samples(of: output) : []
    }

    private static func samples(of buffer: AVAudioPCMBuffer) -> [Float] {
        guard let data = buffer.floatChannelData?[0] else {
            return []
        }
        return Array(UnsafeBufferPointer(start: data, count: Int(buffer.frameLength)))
    }
}

/// How loud it is, for the bars: one level for every 20 ms, 0 for a quiet room and 1 for a loud voice.
struct TypingMeter {
    static let size = 320
    /// In dB of full scale.
    private static let quiet: Float = -50
    private static let loud: Float = -12

    /// Less than 20 ms, from the last samples.
    private var held: [Float] = []

    mutating func add(_ samples: [Float]) -> [Float] {
        held += samples
        let count = held.count / Self.size
        let levels = (0..<count).map { index in
            Self.level(of: held[(index * Self.size)..<((index + 1) * Self.size)])
        }
        held.removeFirst(count * Self.size)
        return levels
    }

    private static func level(of samples: ArraySlice<Float>) -> Float {
        var energy: Float = 0
        for sample in samples {
            energy += sample * sample
        }
        guard energy > 0 else {
            return 0
        }
        let decibels = 10 * log10(energy / Float(samples.count))
        return min(1, max(0, (decibels - quiet) / (loud - quiet)))
    }
}

/// Hands the converter one buffer or none, then says what comes after it. The converter calls its input block
/// synchronously inside `convert`, so nothing here runs concurrently.
private final class Feed: @unchecked Sendable {
    private var buffer: AVAudioPCMBuffer?
    private let after: AVAudioConverterInputStatus

    init(_ buffer: AVAudioPCMBuffer?, then after: AVAudioConverterInputStatus) {
        self.buffer = buffer
        self.after = after
    }

    func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
        guard let buffer else {
            status.pointee = after
            return nil
        }
        self.buffer = nil
        status.pointee = .haveData
        return buffer
    }
}
