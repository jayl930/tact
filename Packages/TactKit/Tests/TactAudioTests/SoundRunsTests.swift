import Testing
@testable import TactAudio

@Suite struct SoundRunsTests {
    private static let rate = 48_000.0

    /// The seconds counted when it is loud in `stretches`, heard in pieces of a fiftieth of a second.
    private func counted(_ stretches: [ClosedRange<Double>]) -> Double {
        var sound = SoundRuns(sampleRate: Self.rate)
        let piece = Int64(Self.rate / 50)
        for stretch in stretches {
            var end = Int64(stretch.lowerBound * Self.rate) + piece
            while end <= Int64((stretch.upperBound * Self.rate).rounded()) {
                sound.add(frames: piece, endingAt: end)
                end += piece
            }
        }
        return sound.seconds
    }

    @Test func chimesNeverAddUp() {
        #expect(counted((0..<60).map { Double($0) * 60...Double($0) * 60 + 1.5 }) == 0)
        // Half a second of quiet is enough to tell two apart.
        #expect(counted([0...1.5, 2...3.5]) == 0)
    }

    @Test func aVoiceCountsWithTheGapsBetweenItsWords() {
        #expect(abs(counted([0...0.8, 1.2...2, 2.4...3.2]) - 3.2) < 0.001)
        #expect(abs(counted([10...12, 100...103]) - 5) < 0.001)
        #expect(abs(counted([0...1, 50...53, 90...91]) - 3) < 0.001)
    }

    @Test func aStretchCountsAsSoonAsItIsLongEnough() {
        #expect(counted([5...6.98]) == 0)
        #expect(counted([5...7]) == 2)
    }

    /// Sixty answers of 1.8 s: none is long, all of it is heard.
    @Test func shortAnswersAreHeard() {
        var sound = SoundRuns(sampleRate: Self.rate)
        for answer in 0..<60 {
            sound.add(frames: Int64(1.8 * Self.rate), endingAt: Int64((Double(answer) * 10 + 1.8) * Self.rate))
        }
        #expect(sound.amount.long == 0)
        #expect(abs(sound.amount.all - 108) < 0.001)
    }

    @Test func nothingHeardIsNothing() {
        #expect(counted([]) == 0)
        var sound = SoundRuns(sampleRate: Self.rate)
        sound.add(frames: 0, endingAt: 10)
        #expect(sound.amount == SoundAmount())
    }
}
