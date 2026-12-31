import AVFoundation
import Foundation
import Testing
@testable import TactAudio

@Suite struct TypingMicrophoneTests {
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

    @Test(arguments: [48_000.0, 44_100, 24_000, 16_000, 8_000])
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

    @Test(arguments: [(-90.0, 0.0), (-50, 0), (-31, 0.5), (-12, 1), (-3, 1)])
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
}
