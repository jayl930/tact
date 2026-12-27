import AVFoundation
import Foundation
import Synchronization
import Testing
@testable import TactAudio

@Suite struct LoudSecondsTests {
    private static let rate = TrackWriter.sampleRate

    /// A tenth of a second of a tone, or of silence.
    private func chunk(at seconds: Double, volume: Float) throws -> AudioChunk {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: 1))
        let frames = Int(Self.rate / 10)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
        buffer.frameLength = AVAudioFrameCount(frames)
        let samples = try #require(buffer.floatChannelData?[0])
        let step = 2 * Float.pi * 440 / Float(Self.rate)
        for i in 0..<frames {
            samples[i] = volume * sinf(Float(i) * step)
        }
        return try #require(AudioChunk(copying: buffer, hostSeconds: seconds, mixdown: false))
    }

    /// Ten seconds with a tone from 2 s to 6 s, paused from 4 s to 5 s: three seconds of it are written.
    @Test func countsWhatIsLoudWithoutSilenceAndPauses() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).aac")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try TrackWriter(url: url, name: "test")
        writer.start(atHostSeconds: 0)
        for index in 0..<100 {
            if index == 40 {
                writer.pause(atHostSeconds: 4)
            } else if index == 50 {
                writer.resume(atHostSeconds: 5)
            }
            writer.append(try chunk(at: Double(index) / 10, volume: (20..<60).contains(index) ? 0.2 : 0))
        }
        let stats = writer.finish(atHostSeconds: 10)
        #expect(abs(stats.sound.long - 3) < 0.11)
        #expect(abs(stats.sound.all - 3) < 0.11)
        // The file says about the same, as far as it is read.
        let read = try #require(TrackWriter.sound(in: url, enough: 60))
        #expect(abs(read.long - 3) < 0.3)
        #expect(abs(read.all - 3) < 0.3)
        let enough = try #require(TrackWriter.sound(in: url, enough: 1))
        #expect(enough.long >= 2 && enough.long < 2.1)
    }

    /// Seven notification sounds of a second each, the last of them after a gap in what was captured.
    @Test func chimesAreNoLongSound() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).aac")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try TrackWriter(url: url, name: "test")
        writer.start(atHostSeconds: 0)
        for index in 0..<200 where !(162..<180).contains(index) {
            writer.append(try chunk(at: Double(index) / 10, volume: index % 30 < 10 ? 0.2 : 0))
        }
        let stats = writer.finish(atHostSeconds: 20)
        #expect(stats.sound.long == 0)
        #expect(abs(stats.sound.all - 7) < 0.11)
        let read = try #require(TrackWriter.sound(in: url, enough: 3))
        #expect(read.long == 0)
        #expect(abs(read.all - 7) < 0.6)
    }

    /// What comes after the damage isn't heard, so nothing is known about it. A crash only cuts the end off.
    @Test func aDamagedFileIsNotSilent() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).aac")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try TrackWriter(url: url, name: "test")
        writer.start(atHostSeconds: 0)
        for index in 0..<600 {
            writer.append(try chunk(at: Double(index) / 10, volume: index >= 400 ? 0.2 : 0))
        }
        _ = writer.finish(atHostSeconds: 60)
        let whole = try Data(contentsOf: url)
        try whole.dropLast(100).write(to: url)
        let cut = try #require(TrackWriter.sound(in: url, enough: 60))
        #expect(abs(cut.all - 20) < 0.5)
        var damaged = whole
        let start = whole.count / 20
        damaged.replaceSubrange(start..<start + 200, with: Data(repeating: 0x55, count: 200))
        try damaged.write(to: url)
        let read = TrackWriter.sound(in: url, enough: 60)
        #expect(read == nil || (read?.all ?? 0) > 3)
    }

    /// Live text can begin in the middle of a recording and end before it does.
    @Test func aListenerHearsFromWhenItComesUntilItGoes() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).aac")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try TrackWriter(url: url, name: "test")
        let heard = Mutex<[Double]>([])
        writer.start(atHostSeconds: 0)
        for index in 0..<30 {
            if index == 10 {
                writer.listen { audio in
                    if case .samples(_, let start) = audio {
                        heard.withLock { $0.append(start) }
                    }
                }
            } else if index == 20 {
                writer.listen(nil)
            }
            writer.append(try chunk(at: Double(index) / 10, volume: 0.2))
        }
        let stats = writer.finish(atHostSeconds: 3)
        #expect(abs(stats.secondsWritten - 3) < 0.11)
        let starts = heard.withLock { $0 }
        #expect(starts.count == 10)
        #expect(abs((starts.first ?? 0) - 1) < 0.05)
        #expect(abs((starts.last ?? 0) - 1.9) < 0.05)
    }

    @Test func aMissingFileTellsNothing() {
        #expect(TrackWriter.sound(in: URL(fileURLWithPath: "/nowhere/system.aac"), enough: 3) == nil)
    }
}
