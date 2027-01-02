import Foundation
import os
import Testing
@testable import TactAudio

@Suite struct TrackWriterTests {
    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).aac")
    }

    /// The watchdog goes by this to see a source that stops during a pause.
    @Test func whatComesDuringAPauseIsNotWrittenButNoticed() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try TrackWriter(url: url, name: "test")
        writer.start(atHostSeconds: 0)
        writer.append(try AudioChunk.steady(at: 0))
        writer.pause(atHostSeconds: 0.1)
        writer.append(try AudioChunk.steady(at: 7))
        writer.append(try AudioChunk.steady(at: 8, 0))
        let stats = writer.finish(atHostSeconds: 9)
        #expect(stats.lastChunkHostSeconds == 8)
        #expect(stats.lastSoundHostSeconds == 7)
        #expect(stats.lastLoudHostSeconds == 7)
        #expect(abs(stats.secondsWritten - 0.1) < 0.001)
    }

    /// A device that macOS doesn't stop in time goes on giving audio after Stop.
    @Test func whatComesAfterTheEndIsDropped() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try TrackWriter(url: url, name: "test")
        writer.start(atHostSeconds: 0)
        writer.append(try AudioChunk.steady(at: 0))
        let stats = writer.finish(atHostSeconds: 1)
        #expect(abs(stats.secondsWritten - 1) < 0.001)
        let size = try Data(contentsOf: url).count
        writer.append(try AudioChunk.steady(at: 1))
        writer.append(try AudioChunk.steady(at: 2))
        writer.fill(toHostSeconds: 3)
        #expect(writer.finish(atHostSeconds: 3) == stats)
        #expect(writer.currentStats == stats)
        #expect(try Data(contentsOf: url).count == size)
    }

    /// Record waits for it. A mic gives digital silence at first.
    @Test func theFirstSoundIsToldOnce() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try TrackWriter(url: url, name: "test")
        let told = OSAllocatedUnfairLock<[Double?]>(initialState: [])
        writer.onFirstSound = { [weak writer] in
            let last = writer?.currentStats.lastSoundHostSeconds
            told.withLock { $0.append(last) }
        }
        writer.start(atHostSeconds: 0)
        for (index, value) in [Float(0), 0, 0.0001, 0, 0.2].enumerated() {
            writer.append(try AudioChunk.steady(at: Double(index) / 10, value))
        }
        _ = writer.finish(atHostSeconds: 0.5)
        // By then it is known, too.
        #expect(told.withLock { $0 } == [0.2])
    }

    /// The other side stopped for an hour, say: its silence isn't all left for when it is back or for Stop.
    @Test func whatIsMissingIsWrittenMeanwhile() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try TrackWriter(url: url, name: "test")
        writer.start(atHostSeconds: 0)
        writer.append(try AudioChunk.steady(at: 0))
        writer.fill(toHostSeconds: 10)
        for _ in 0..<500 where writer.currentStats.secondsWritten < 9 {
            try await Task.sleep(for: .milliseconds(10))
        }
        let meanwhile = writer.currentStats
        #expect(abs(meanwhile.secondsWritten - 10) < 0.001)
        #expect(abs(meanwhile.silencePadded - 9.9) < 0.001)
        writer.append(try AudioChunk.steady(at: 11))
        let stats = writer.finish(atHostSeconds: 12)
        #expect(abs(stats.secondsWritten - 12) < 0.001)
        #expect(abs(stats.silencePadded - 11.8) < 0.001)
    }

    /// The level bars read it on the main thread, many times a second.
    @Test func readingTheStatsDoesNotWaitForWhatIsWritten() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try TrackWriter(url: url, name: "test")
        let (writing, goOn) = (DispatchSemaphore(value: 0), DispatchSemaphore(value: 0))
        writer.start(atHostSeconds: 0)
        writer.listen { _ in
            writing.signal()
            _ = goOn.wait(timeout: .now() + 5)
        }
        writer.append(try AudioChunk.steady(at: 0))
        writing.wait()
        let asked = HostClock.now
        let stats = writer.currentStats
        let waited = HostClock.now - asked
        goOn.signal()
        #expect(waited < 2)
        #expect(stats.lastChunkHostSeconds == 0)
        _ = writer.finish(atHostSeconds: 0.1)
    }

    /// A chunk comes once it is full. A headset's mic at 16 kHz gives one every quarter of a second.
    @Test(arguments: [0.1, 0.171, 0.256, 0.4]) func theLevelCanBeReadUntilTheNextChunkIsDue(seconds: Double) {
        var stats = TrackWriter.Stats(secondsWritten: 0, silencePadded: 0)
        #expect(stats.peak(at: 100) == 0)
        stats.lastPeak = 0.5
        stats.lastChunkHostSeconds = 100
        stats.lastChunkSeconds = seconds
        let came = 100 + seconds + 0.05
        #expect(stats.peak(at: came) == 0.5)
        #expect(stats.peak(at: came + seconds) == 0.5)
        #expect(stats.peak(at: came + 1) == 0)
    }

    @Test func howLongAChunkIsGoesByItsOwnRate() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try TrackWriter(url: url, name: "test")
        writer.start(atHostSeconds: 0)
        writer.append(try AudioChunk.steady(at: 0, seconds: 0.256, rate: 16_000))
        #expect(abs(writer.finish(atHostSeconds: 1).lastChunkSeconds - 0.256) < 0.001)
    }
}
