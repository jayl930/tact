import AVFoundation
import Foundation
import Testing
@testable import TactEngineKit

@Suite struct AudioFileLoaderTests {
    @Test(arguments: ["", "this is not audio"])
    func filesWithoutAudioAreUnreadable(_ contents: String) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).m4a")
        try contents.write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: EngineError.unreadableAudio) {
            try AudioFileLoader().load(path: url.path)
        }
    }

    /// Two people on a channel each: both are heard.
    @Test(arguments: [0, 1]) func everyChannelCounts(_ channel: Int) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 96_000))
        buffer.frameLength = 96_000
        let data = try #require(buffer.floatChannelData)
        for i in 0..<96_000 {
            data[channel][i] = sin(Float(i) * 2 * .pi * 440 / 48_000) * 0.5
            data[1 - channel][i] = 0
        }
        // Closed again before it is read.
        try { try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer) }()

        let audio = try AudioFileLoader().load(path: url.path)
        #expect(abs(audio.duration - 2) < 0.01)
        let power = audio.samples.reduce(0) { $0 + $1 * $1 } / Float(audio.samples.count)
        #expect(power.squareRoot() > 0.15)
    }
}
