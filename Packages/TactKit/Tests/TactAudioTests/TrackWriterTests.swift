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
    @Test func whatIsMissingIsWrittenMeanwhile() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try TrackWriter(url: url, name: "test")
        writer.start(atHostSeconds: 0)
        // A pause is told in its turn, so right after the filling and before what comes then.
        let atPause = OSAllocatedUnfairLock<TrackWriter.Stats?>(initialState: nil)
        writer.listen { [weak writer] written in
            guard case .paused = written else {
                return
            }
            let stats = writer?.currentStats
            atPause.withLock { $0 = stats }
        }
        writer.append(try AudioChunk.steady(at: 0))
        writer.fill(toHostSeconds: 10)
        writer.pause(atHostSeconds: 10)
        writer.resume(atHostSeconds: 10)
        writer.append(try AudioChunk.steady(at: 11))
        let stats = writer.finish(atHostSeconds: 12)
        let meanwhile = try #require(atPause.withLock { $0 })
        #expect(abs(meanwhile.secondsWritten - 10) < 0.001)
        #expect(abs(meanwhile.silencePadded - 9.9) < 0.001)
        #expect(abs(stats.secondsWritten - 12) < 0.001)
        #expect(abs(stats.silencePadded - 11.8) < 0.001)
    }

    /// The level bars read it on the main thread, many times a second.
    @Test func readingTheStatsDoesNotWaitForWhatIsWritten() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try TrackWriter(url: url, name: "test")
        let (writing, goOn) = (DispatchSemaphore(value: 0), DispatchSemaphore(value: 0))
        let wasReadMeanwhile = OSAllocatedUnfairLock(initialState: false)
        writer.start(atHostSeconds: 0)
        writer.listen { _ in
            writing.signal()
            // Whoever waited for this writer would never let it go on. The bound only ends the test then.
            let isReleased = goOn.wait(timeout: .now() + 50) == .success
            wasReadMeanwhile.withLock { $0 = isReleased }
        }
        writer.append(try AudioChunk.steady(at: 0))
        writing.wait()
        let stats = writer.currentStats
        goOn.signal()
        _ = writer.finish(atHostSeconds: 0.1)
        #expect(wasReadMeanwhile.withLock { $0 })
        #expect(stats.lastChunkHostSeconds == 0)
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
