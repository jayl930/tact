import AVFoundation
import Foundation
import Testing
@testable import TactAudio

@Suite struct TrackWriterTests {
    private static let rate = TrackWriter.sampleRate

    /// A tenth of a second of the same value.
    private func chunk(at seconds: Double, _ value: Float = 0.2) throws -> AudioChunk {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: 1))
        let frames = Int(Self.rate / 10)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
        buffer.frameLength = AVAudioFrameCount(frames)
        let samples = try #require(buffer.floatChannelData?[0])
        for i in 0..<frames {
            samples[i] = value
        }
        return try #require(AudioChunk(copying: buffer, hostSeconds: seconds, mixdown: false))
    }

    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).aac")
    }

    /// The watchdog goes by this to see a source that stops during a pause.
    @Test func whatComesDuringAPauseIsNotWrittenButNoticed() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try TrackWriter(url: url, name: "test")
        writer.start(atHostSeconds: 0)
        writer.append(try chunk(at: 0))
        writer.pause(atHostSeconds: 0.1)
        writer.append(try chunk(at: 7))
        writer.append(try chunk(at: 8, 0))
        let stats = writer.currentStats
        #expect(stats.lastChunkHostSeconds == 8)
        #expect(stats.lastSoundHostSeconds == 7)
        #expect(stats.lastLoudHostSeconds == 7)
        #expect(abs(stats.secondsWritten - 0.1) < 0.001)
        _ = writer.finish(atHostSeconds: 9)
    }

    /// A device that macOS doesn't stop in time goes on giving audio after Stop.
    @Test func whatComesAfterTheEndIsDropped() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try TrackWriter(url: url, name: "test")
        writer.start(atHostSeconds: 0)
        writer.append(try chunk(at: 0))
        let stats = writer.finish(atHostSeconds: 1)
        #expect(abs(stats.secondsWritten - 1) < 0.001)
        let size = try Data(contentsOf: url).count
        writer.append(try chunk(at: 1))
        writer.append(try chunk(at: 2))
        #expect(writer.currentStats == stats)
        #expect(writer.finish(atHostSeconds: 3) == stats)
        #expect(try Data(contentsOf: url).count == size)
    }
}
