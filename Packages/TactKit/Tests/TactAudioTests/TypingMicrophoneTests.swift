import AVFoundation
import Foundation
import Synchronization
import Testing
@testable import TactAudio

/// Stands in for the microphone: gives the sound a test has it give.
private final class FakeSource: TypingSource, @unchecked Sendable {
    // Set before it listens, and never again.
    var onChunk: (@Sendable (AudioChunk) -> Void)?
    var onLost: (@Sendable (any Error) -> Void)?
    private let state = Mutex(false)
    private let error: CaptureError?

    /// `error`: it can't be started.
    init(error: CaptureError? = nil) {
        self.error = error
    }

    var isListening: Bool { state.withLock { $0 } }

    func listen(to microphoneID: String?) throws {
        if let error {
            throw error
        }
        state.withLock { $0 = true }
    }

    func stop() {
        state.withLock { $0 = false }
    }
}

/// What came of a dictation.
private final class Heard: Sendable {
    struct Log {
        /// At 16 kHz.
        var samples = 0
        var isDone = false
        var isCutShort = false
        var isLost = false
    }

    private let state = Mutex(Log())
    var log: Log { state.withLock { $0 } }

    func add(_ samples: [Float]) {
        state.withLock { $0.samples += samples.count }
    }

    func done(_ isCutShort: Bool) {
        state.withLock { log in
            log.isDone = true
            log.isCutShort = isCutShort
        }
    }

    func lost() {
        state.withLock { $0.isLost = true }
    }
}

@Suite(.timeLimit(.minutes(1))) struct TypingMicrophoneTests {
    /// A tone in buffers of a tenth of a second, `seconds` long.
    private func tone(rate: Double, seconds: Double, from start: Double = 0) throws -> [AVAudioPCMBuffer] {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let frames = Int(rate / 10)
        return try (0..<Int((seconds * 10).rounded())).map { index in
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
            buffer.frameLength = AVAudioFrameCount(frames)
            let samples = try #require(buffer.floatChannelData?[0])
            for i in 0..<frames {
                let time = start + Double(index * frames + i) / rate
                samples[i] = Float(0.5 * sin(2 * .pi * 440 * time))
            }
            return buffer
        }
    }

    /// Everything that comes out, and whether each piece begins where the last one ended.
    private func hear(_ buffers: [AVAudioPCMBuffer]) -> (samples: [Float], isInOrder: Bool) {
        var sound = TypingSound()
        var samples: [Float] = []
        var isInOrder = true
        let pieces = buffers.map { sound.add($0) } + [sound.finish()]
        for piece in pieces.compactMap({ $0 }) {
            isInOrder = isInOrder && abs(piece.start - Double(samples.count) / TypingSound.sampleRate) < 1e-9
            samples += piece.samples
        }
        return (samples, isInOrder)
    }

    @Test(arguments: [48_000, 44_100, 24_000, 16_000, 8_000] as [Double])
    func anyRateBecomesOneStream(rate: Double) throws {
        let heard = hear(try tone(rate: rate, seconds: 2))
        #expect(heard.isInOrder)
        #expect(abs(Double(heard.samples.count) - 32_000) < 160)
        // 440 Hz, twice through zero each time, and no jump where two buffers meet.
        let middle = heard.samples.dropFirst(800).dropLast(800)
        let neighbours = zip(middle, middle.dropFirst())
        let crossings = neighbours.filter { ($0 < 0) != ($1 < 0) }.count
        #expect(abs(Double(crossings) - 1.9 * 880) < 10)
        let steepest = neighbours.map { abs($1 - $0) }.max() ?? 1
        // The steepest a tone of that height gets between two samples, and a little more.
        let limit: Float = 0.5 * 2 * .pi * 440 / 16_000 * 1.1
        #expect(steepest < limit)
    }

    /// AirPods went in or out in the middle.
    @Test func anotherMicrophoneGoesOnWhereTheLastOneEnded() throws {
        let heard = hear(try tone(rate: 48_000, seconds: 1) + tone(rate: 24_000, seconds: 1, from: 1))
        #expect(heard.isInOrder)
        #expect(abs(Double(heard.samples.count) - 32_000) < 320)
    }

    @Test func nothingHeardIsNothing() {
        #expect(hear([]).samples.isEmpty)
    }

    // MARK: Levels

    /// A level every 20 ms, however the samples arrive.
    @Test func levelsComeEvery20Milliseconds() {
        var meter = TypingMeter()
        #expect(meter.add([Float](repeating: 0.1, count: 500)).count == 1)
        #expect(meter.add([Float](repeating: 0.1, count: 139)).isEmpty)
        #expect(meter.add([Float](repeating: 0.1, count: 1)).count == 1)
        #expect(meter.add([Float](repeating: 0.1, count: 3_200)).count == 10)
    }

    @Test(arguments: [(-90, 0), (-50, 0), (-31, 0.5), (-12, 1), (-3, 1)] as [(Double, Double)])
    func loudnessGoesFromAQuietRoomToALoudVoice(decibels: Double, level: Double) throws {
        var meter = TypingMeter()
        let sample = Float(pow(10, decibels / 20))
        let shown = try #require(meter.add([Float](repeating: sample, count: TypingMeter.size)).first)
        #expect(abs(Double(shown) - level) < 0.01)
    }

    @Test func aMicrophoneThatIsOffIsAtZero() {
        var meter = TypingMeter()
        #expect(meter.add([Float](repeating: 0, count: 640)) == [0, 0])
    }

    // MARK: The end of a dictation

    /// A tenth of a second at 16 kHz, 1600 samples, of which the first was heard at `seconds`.
    private func chunk(at seconds: Double) throws -> AudioChunk {
        let buffer = try #require(tone(rate: 16_000, seconds: 0.1).first)
        return try #require(AudioChunk(copying: buffer, hostSeconds: seconds, mixdown: false))
    }

    private func ear(of heard: Heard) -> TypingEar {
        TypingEar(onAudio: { samples, _ in heard.add(samples) }, onLevels: { _ in })
    }

    private func listener(of heard: Heard) -> TypingMicrophone.Listener {
        TypingMicrophone.Listener(onAudio: { samples, _ in heard.add(samples) }, onLevels: { _ in }, onLost: { _ in heard.lost() })
    }

    /// Sound takes a moment to get here: what was said up to the end is still on its way when that is told.
    @Test func waitsForTheSoundOfTheEnd() throws {
        let heard = Heard()
        let ear = ear(of: heard)
        ear.hear(try chunk(at: 10))
        ear.finish(at: 10.15) { heard.done($0) }
        #expect(!heard.log.isDone)
        ear.hear(try chunk(at: 10.1))
        #expect(heard.log.isDone)
        // It is over, and this belongs to nobody.
        ear.hear(try chunk(at: 10.2))
        #expect(heard.log.samples == 3_200)
    }

    @Test func doesntWaitForWhatIsHeardAlready() throws {
        let heard = Heard()
        let ear = ear(of: heard)
        ear.hear(try chunk(at: 10))
        ear.finish(at: 10.05) { heard.done($0) }
        #expect(heard.log.isDone)
        #expect(heard.log.samples == 1_600)
    }

    /// It runs and gives no more sound: what was said since is missing.
    @Test func soundThatStoppedIsCutShort() throws {
        let heard = Heard()
        let ear = ear(of: heard)
        ear.hear(try chunk(at: 10))
        ear.finish(at: 11) { heard.done($0) }
        ear.giveUp()
        #expect(heard.log.isDone)
        #expect(heard.log.isCutShort)
        // Without any sound there is nothing to cut.
        let nothing = Heard()
        let silent = self.ear(of: nothing)
        silent.finish(at: 11) { nothing.done($0) }
        silent.giveUp()
        #expect(nothing.log.isDone)
        #expect(!nothing.log.isCutShort)
    }

    @Test func closingEndsTheWait() throws {
        let heard = Heard()
        let ear = ear(of: heard)
        ear.hear(try chunk(at: 10))
        ear.finish(at: 11) { heard.done($0) }
        #expect(!heard.log.isDone)
        #expect(ear.close())
        #expect(heard.log.isDone)
        #expect(!ear.close())
        // Closed before anybody waits: there is nothing to wait for.
        let late = Heard()
        ear.finish(at: 11) { late.done($0) }
        #expect(late.log.isDone)
    }

    @Test func aFinishedDictationHasAllThatWasSaid() async throws {
        let source = FakeSource()
        // Only the sound can end the wait.
        let microphone = TypingMicrophone(patience: 1_000) { source }
        let heard = Heard()
        try microphone.start(microphoneID: nil, for: listener(of: heard))
        #expect(source.isListening)
        let now = HostClock.now
        source.onChunk?(try chunk(at: now))
        let last = try chunk(at: now + 0.1)
        let isCutShort = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            microphone.finish(at: now + 0.15) { continuation.resume(returning: $0) }
            source.onChunk?(last)
        }
        #expect(!isCutShort)
        #expect(heard.log.samples == 3_200)
        microphone.stop()
        #expect(!source.isListening)
    }

    /// It doesn't say that it gives no more sound, and the text may not wait for that for ever.
    @Test func aMicrophoneThatGivesNothingHoldsNothingUp() async throws {
        let source = FakeSource()
        let microphone = TypingMicrophone(patience: 0) { source }
        let heard = Heard()
        try microphone.start(microphoneID: nil, for: listener(of: heard))
        let isCutShort = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            microphone.finish(at: HostClock.now) { continuation.resume(returning: $0) }
        }
        #expect(!isCutShort)
        #expect(heard.log.samples == 0)
        #expect(!heard.log.isLost)
    }

    /// The sound stopped while somebody talked. That is told, and what came before is kept.
    @Test func aMicrophoneThatStopsGivingSoundIsTold() async throws {
        let source = FakeSource()
        let microphone = TypingMicrophone(patience: 0) { source }
        let heard = Heard()
        try microphone.start(microphoneID: nil, for: listener(of: heard))
        let now = HostClock.now
        source.onChunk?(try chunk(at: now - 5))
        let isCutShort = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            microphone.finish(at: now) { continuation.resume(returning: $0) }
        }
        #expect(isCutShort)
        #expect(heard.log.samples == 1_600)
    }

    @Test func aNewDictationEndsTheLastOne() throws {
        let first = FakeSource()
        let second = FakeSource()
        let sources = Mutex([first, second])
        let microphone = TypingMicrophone(source: { sources.withLock { $0.removeFirst() } })
        let heard = Heard()
        try microphone.start(microphoneID: nil, for: listener(of: heard))
        first.onChunk?(try chunk(at: 10))
        microphone.finish(at: HostClock.now + 1_000) { heard.done($0) }
        let next = Heard()
        try microphone.start(microphoneID: nil, for: listener(of: next))
        #expect(heard.log.isDone)
        // Somebody spoke again at once. That is no fault of the microphone.
        #expect(!heard.log.isCutShort)
        #expect(heard.log.samples == 1_600)
        #expect(!first.isListening)
        #expect(second.isListening)
        // Late from the first one.
        first.onChunk?(try chunk(at: 10.1))
        microphone.stop()
        #expect(heard.log.samples == 1_600)
        #expect(next.log.samples == 0)
    }

    /// Unplugged in the middle: that is told after all that was heard before it.
    @Test func tellsThatTheMicrophoneWentAway() async throws {
        let source = FakeSource()
        let microphone = TypingMicrophone { source }
        let heard = Heard()
        let sound = try chunk(at: 10)
        let samples = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int, any Error>) in
            var listener = listener(of: heard)
            listener.onLost = { _ in continuation.resume(returning: heard.log.samples) }
            do {
                try microphone.start(microphoneID: nil, for: listener)
            } catch {
                continuation.resume(throwing: error)
                return
            }
            source.onChunk?(sound)
            source.onLost?(CaptureError.noMicrophone)
        }
        #expect(samples == 1_600)
    }

    @Test func nobodyMissesAMicrophoneThatWasStopped() throws {
        let source = FakeSource()
        let microphone = TypingMicrophone { source }
        let heard = Heard()
        try microphone.start(microphoneID: nil, for: listener(of: heard))
        let lost = source.onLost
        microphone.stop()
        lost?(CaptureError.noMicrophone)
        // By the end of another one it would have been told.
        try microphone.start(microphoneID: nil, for: listener(of: Heard()))
        microphone.stop()
        #expect(!heard.log.isLost)
    }

    @Test func aMicrophoneThatCantBeStartedIsNoneToWaitFor() async {
        let microphone = TypingMicrophone { FakeSource(error: .noMicrophone) }
        let heard = Heard()
        #expect(throws: CaptureError.self) {
            try microphone.start(microphoneID: nil, for: listener(of: heard))
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            microphone.finish(at: HostClock.now + 1_000) { _ in continuation.resume() }
        }
        #expect(heard.log.samples == 0)
    }
}
