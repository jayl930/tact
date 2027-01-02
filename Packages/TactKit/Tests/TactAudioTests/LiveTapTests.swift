import Foundation
import Synchronization
import Testing
@testable import TactAudio

@Suite struct LiveBatcherTests {
    private func tone(_ hertz: Double, seconds: Double) -> [Float] {
        (0..<Int(seconds * 48_000)).map { Float(sin(2 * .pi * hertz * Double($0) / 48_000)) }
    }

    /// Without the filter's start.
    private func loudness(_ samples: [Float]) -> Float {
        let steady = samples.dropFirst(200)
        return (steady.reduce(0) { $0 + $1 * $1 } / Float(max(steady.count, 1))).squareRoot()
    }

    @Test func speechPassesAndWhatWouldFoldBackDoesNot() {
        for hertz in [200.0, 1_000, 3_000, 5_000] {
            var decimator = Decimator()
            #expect(abs(loudness(decimator.add(tone(hertz, seconds: 0.5))) - 0.707) < 0.02)
        }
        for hertz in [9_500.0, 12_000, 16_000, 20_000] {
            var decimator = Decimator()
            #expect(loudness(decimator.add(tone(hertz, seconds: 0.5))) < 0.005)
        }
    }

    @Test func buffersOfAnyLengthGiveTheSameSamples() {
        let input = tone(440, seconds: 1)
        var whole = Decimator()
        let expected = whole.add(input)
        #expect(expected.count == 16_000)
        for size in [1, 2, 100, 1_024, 4_800] {
            var decimator = Decimator()
            let pieces = stride(from: 0, to: input.count, by: size).flatMap {
                decimator.add(Array(input[$0..<min($0 + size, input.count)]))
            }
            #expect(pieces == expected)
        }
    }

    @Test func batchesAreHalfASecondAndFollowEachOther() {
        var batcher = LiveBatcher()
        var batches: [LiveBatcher.Batch] = []
        for index in 0..<150 {
            batches += batcher.add([Float](repeating: 0.1, count: 480), start: 2 + Double(index) / 100)
        }
        #expect(batches.map(\.samples.count) == [8_000, 8_000, 8_000])
        #expect(batches.map(\.start) == [2, 2.5, 3])
        #expect(batcher.finish() == nil)
    }

    @Test func aShortGapIsFilledAndALongOneBeginsAnew() {
        var batcher = LiveBatcher()
        #expect(batcher.add([Float](repeating: 0.1, count: 4_800), start: 0).isEmpty)
        // 0.3 s are missing: silence, so the times stay right.
        #expect(batcher.add([Float](repeating: 0.1, count: 4_800), start: 0.4).map(\.samples.count) == [8_000])
        #expect(batcher.add([Float](repeating: 0.1, count: 4_800), start: 0.5).isEmpty)
        let rest = batcher.add([Float](repeating: 0.1, count: 4_800), start: 30)
        #expect(rest.map(\.samples.count) == [1_600])
        #expect(abs((rest.first?.start ?? 0) - 0.5) < 0.0001)
        #expect(batcher.finish()?.start == 30)
        #expect(batcher.finish() == nil)
    }
}

@Suite struct LiveTapTests {
    private final class Receiver: Sendable {
        let batches = Mutex<[LiveTap.Batch]>([])
        let open = Mutex<[@Sendable () -> Void]>([])
        let pauses = Mutex<[Int]>([])
        /// After everything handed to the tap so far.
        let paused = DispatchSemaphore(value: 0)
    }

    private func tap(_ receiver: Receiver, answers: Bool) -> LiveTap {
        LiveTap { batch, done in
            receiver.batches.withLock { $0.append(batch) }
            if answers {
                done()
            } else {
                receiver.open.withLock { $0.append(done) }
            }
        } onPause: { _ in
            let count = receiver.batches.withLock { $0.count }
            receiver.pauses.withLock { $0.append(count) }
            receiver.paused.signal()
        }
    }

    private func feed(_ tap: LiveTap, seconds: ClosedRange<Int>, from source: RecordingSession.Source = .microphone) {
        for tenth in (seconds.lowerBound * 10)..<(seconds.upperBound * 10) {
            tap.take(.samples([Float](repeating: 0.1, count: 4_800), start: Double(tenth) / 10), from: source)
        }
    }

    @Test func eachTrackArrivesWholeAndAPauseSendsTheRest() {
        let receiver = Receiver()
        let tap = tap(receiver, answers: true)
        for start in 0..<20 {
            feed(tap, seconds: start...(start + 1))
            feed(tap, seconds: start...(start + 1), from: .systemAudio)
            // Lets the queue catch up, as time does while recording.
            tap.take(.paused, from: .microphone)
            receiver.paused.wait()
        }
        let batches = receiver.batches.withLock { $0 }
        #expect(batches.filter { $0.source == .microphone }.reduce(0) { $0 + $1.samples.count } == 20 * 16_000)
        #expect(batches.filter { $0.source == .systemAudio }.reduce(0) { $0 + $1.samples.count } == 20 * 16_000)
        tap.take(.samples([Float](repeating: 0.1, count: 4_800), start: 20), from: .microphone)
        tap.take(.paused, from: .microphone)
        receiver.paused.wait()
        #expect(receiver.batches.withLock { $0.last?.samples.count } == 1_600)
        // The rest went out before the pause was told.
        #expect(receiver.pauses.withLock { $0.last } == batches.count + 1)
    }

    @Test func aReceiverThatHangsCostsAudioAndNothingElse() {
        let receiver = Receiver()
        let tap = tap(receiver, answers: false)
        // As much as there is room for, all of it on its way to the receiver before more comes.
        feed(tap, seconds: 0...Int(LiveTap.limit))
        tap.take(.paused, from: .microphone)
        receiver.paused.wait()
        feed(tap, seconds: Int(LiveTap.limit)...(Int(LiveTap.limit) + 10))
        tap.take(.paused, from: .microphone)
        receiver.paused.wait()
        let held: Int = receiver.batches.withLock { batches in batches.reduce(0) { $0 + $1.samples.count } }
        #expect(held == Int(LiveTap.limit) * 16_000)
        // The other track has its own room.
        feed(tap, seconds: 0...6, from: .systemAudio)
        tap.take(.paused, from: .systemAudio)
        receiver.paused.wait()
        let other = receiver.batches.withLock { $0.filter { $0.source == .systemAudio } }
        #expect(other.reduce(0) { $0 + $1.samples.count } == 6 * 16_000)
        // It goes on once the receiver does.
        for done in receiver.open.withLock({ $0 }) {
            done()
        }
        let before = receiver.batches.withLock { $0.count }
        feed(tap, seconds: 80...81)
        tap.take(.paused, from: .microphone)
        receiver.paused.wait()
        let after = receiver.batches.withLock { $0.dropFirst(before) }
        #expect(after.first?.start == 80)
        #expect(after.count == 2)
    }

    /// The helper loads, or another takes its place: it has all of it once it is there.
    @Test func aReceiverThatIsSlowToStartMissesNothing() {
        let receiver = Receiver()
        let tap = tap(receiver, answers: false)
        feed(tap, seconds: 0...12)
        tap.take(.paused, from: .microphone)
        receiver.paused.wait()
        let held = receiver.batches.withLock { $0 }
        #expect(held.map(\.start) == (0..<24).map { Double($0) / 2 })
    }

    @Test func aClosedTapIsDeaf() {
        let receiver = Receiver()
        let tap = tap(receiver, answers: true)
        tap.close()
        feed(tap, seconds: 0...2)
        Thread.sleep(forTimeInterval: 0.1)
        #expect(receiver.batches.withLock { $0.isEmpty })
    }
}
