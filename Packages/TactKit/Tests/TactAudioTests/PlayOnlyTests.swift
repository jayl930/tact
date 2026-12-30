import AVFoundation
import Foundation
import Testing
@testable import TactAudio

/// Which place is heard after how many seconds, when only some stretches play.
@Suite struct PlayStretchesTests {
    private let places: [ClosedRange<Double>] = [2...4, 6...7, 10...15]

    private func made() throws -> PlayStretches {
        try #require(PlayStretches(places, duration: 20))
    }

    @Test func aPlaceSnapsForward() throws {
        let stretches = try made()
        #expect(stretches.next(from: 0) == 2)
        #expect(stretches.next(from: 2) == 2)
        #expect(stretches.next(from: 3) == 3)
        // The end of one is no longer in it.
        #expect(stretches.next(from: 4) == 6)
        #expect(stretches.next(from: 8) == 10)
        #expect(stretches.next(from: 15) == nil)
        #expect(stretches.landing(at: 18) == 10)
    }

    @Test func theSecondsPlayedLeaveOutWhatIsBetween() throws {
        let stretches = try made()
        #expect(stretches.total == 8)
        #expect(stretches.end == 15)
        #expect([0, 1, 2, 2.5, 3, 7, 8, 9].map(stretches.place(after:)) == [2, 3, 6, 6.5, 10, 14, 15, 15])
        #expect([0, 2, 3, 5, 6, 8, 14, 18].map(stretches.played(until:)) == [0, 0, 1, 2, 2, 3, 7, 8])
    }

    @Test func theRestStartsWhereItIs() throws {
        let rest = try #require(made().rest(from: 6.5))
        #expect(rest.all.map(\.place) == [6.5...7, 10...15])
        #expect(rest.total == 5.5)
        #expect(try made().rest(from: 15) == nil)
    }

    @Test func whatIsPastTheEndIsLeftOut() {
        #expect(PlayStretches(places, duration: 12)?.all.map(\.place) == [2...4, 6...7, 10...12])
        #expect(PlayStretches(places, duration: 1) == nil)
        #expect(PlayStretches([3...3], duration: 9) == nil)
    }
}

/// A player told to play only 2–4, 6–7 and 10–15 s of 20.
@MainActor
@Suite struct PlayOnlyTests {
    private let deck = FakeDeck()
    private let start = ContinuousClock.now
    private let places: [ClosedRange<Double>] = [2...4, 6...7, 10...15]

    private func sound(played: Double? = nil) -> PlayingSound {
        PlayingSound(start: start, played: { played })
    }

    private func opened(only places: [ClosedRange<Double>]? = nil) async throws -> TrackPlayer {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("mic.wav")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 160_000))
        buffer.frameLength = 160_000
        try { try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer) }()
        let player = TrackPlayer(deck: deck)
        player.playOnly(places)
        await player.load([url])
        try #require(player.duration == 20)
        deck.calls = []
        return player
    }

    @Test func thePositionJumpsToTheNextStretch() async throws {
        let player = try await opened(only: places)
        player.play()
        #expect(deck.calls == [.playOnly(places)])
        #expect(player.position == 2)
        deck.answers[0](sound())
        #expect(player.position(at: start + .seconds(1)) == 3)
        #expect(player.position(at: start + .seconds(2)) == 6)
        #expect(player.position(at: start + .seconds(3.5)) == 10.5)
        #expect(player.position(at: start + .seconds(60)) == 15)
        // At any speed.
        player.pause()
        player.setRate(2)
        player.play(from: 3)
        deck.answers[1](sound())
        #expect(player.position(at: start + .seconds(1)) == 10)
    }

    /// The player looks at the nodes' clock by itself, and that says what the cursor follows.
    @Test func aFollowerHearsThePlaceAfterTheSkip() async throws {
        let player = try await opened(only: places)
        player.play()
        deck.answers[0](sound(played: 2.5))
        var heard = 0.0
        player.follow("test") { heard = $0 }
        player.pause()
        #expect(heard == 6.5)
        #expect(player.position == 6.5)
    }

    @Test func afterTheLastStretchItStopsAndStartsOverFromTheFirst() async throws {
        let player = try await opened(only: places)
        player.play(from: 12)
        #expect(deck.calls == [.playOnly([12...15])])
        deck.answers[0](sound(played: 3.3))
        player.pause()
        #expect(!player.isPlaying)
        #expect(player.position == 0)
        player.play()
        #expect(player.position == 2)
        #expect(deck.calls.last == .playOnly(places))
    }

    /// The nodes have played all of it, but the last syllable is still on its way out.
    private func inTheTail(rate: Float = 1) async throws -> TrackPlayer {
        let player = try await opened(only: places)
        player.setRate(rate)
        player.play(from: 12)
        deck.answers[0](PlayingSound(start: .now - .seconds(3.2 / Double(rate)), played: { 3.2 }))
        // Once around, so the player has looked at the clock.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            var waits = true
            player.follow("tail") { place in
                if waits, place == 15 {
                    waits = false
                    continuation.resume()
                }
            }
        }
        player.unfollow("tail")
        deck.calls = []
        return player
    }

    @Test(.timeLimit(.minutes(1)), arguments: [1, 2] as [Float]) func theLastSyllableIsHeard(rate: Float) async throws {
        let player = try await inTheTail(rate: rate)
        #expect(player.isPlaying)
        #expect(deck.calls.isEmpty)
        #expect(player.position(at: .now + .seconds(9)) == 15)
        // Paused there, it stands at the end, and Play starts over.
        player.pause()
        #expect(player.position == 15)
        player.play()
        #expect(deck.calls == [.stop, .playOnly(places)])
    }

    /// Which is half a second of the recording at double speed.
    @Test(arguments: [1, 2] as [Float]) func theTailIsAQuarterSecondOfTime(rate: Float) async throws {
        let player = try await opened(only: places)
        player.setRate(rate)
        for (time, place) in [(0.2, 15.0), (0.3, 0)] {
            player.play(from: 12)
            deck.answers.last?(sound(played: 3 + time * Double(rate)))
            player.pause()
            #expect(player.position == place)
        }
    }

    @Test(.timeLimit(.minutes(1))) func theTailCanBeLeft() async throws {
        let back = try await inTheTail()
        back.skip(by: -1.5)
        #expect(back.isPlaying)
        #expect(deck.calls == [.playOnly([13.5...15])])
    }

    @Test(.timeLimit(.minutes(1))) func forwardInTheTailStops() async throws {
        let player = try await inTheTail()
        player.skip(by: 5)
        #expect(!player.isPlaying)
        #expect(player.position == 0)
    }

    @Test(.timeLimit(.minutes(1))) func aSeekInTheTailPlaysFromThere() async throws {
        let player = try await inTheTail()
        player.seek(to: 6.5)
        #expect(player.isPlaying)
        #expect(deck.calls == [.playOnly([6.5...7, 10...15])])
    }

    /// Everything again, somebody who speaks later, and somebody who doesn't.
    @Test(.timeLimit(.minutes(1)), arguments: [nil, [1...2, 17...18], [1...2]] as [[ClosedRange<Double>]?])
    func anotherFilterInTheTailGoesOnFromTheEnd(places: [ClosedRange<Double>]?) async throws {
        let player = try await inTheTail()
        player.playOnly(places)
        switch places?.count {
        case nil: #expect(deck.calls == [.play(from: 15)])
        case 2: #expect(deck.calls == [.playOnly([17...18])])
        default:
            #expect(!player.isPlaying)
            #expect(player.position == 15)
        }
    }

    @Test func aClickLandsInTheNextStretch() async throws {
        let player = try await opened(only: places)
        for (click, lands) in [(0.0, 2.0), (3, 3), (5, 6), (9, 10), (18, 10)] {
            player.seek(to: click)
            #expect(player.position == lands)
        }
        player.play(from: 5)
        player.seek(to: 8)
        #expect(deck.calls == [.playOnly([6...7, 10...15]), .playOnly([10...15])])
    }

    @Test func theArrowsGoBySecondsOfTheirs() async throws {
        let player = try await opened(only: places)
        player.seek(to: 14)
        // 7 s of theirs are before it.
        var back: [Double] = []
        for _ in 0..<3 {
            player.skip(by: -1.5)
            back.append(player.position)
        }
        #expect(back == [12.5, 11, 6.5])
        player.seek(to: 10)
        player.skip(by: -5)
        #expect(player.position == 2)
        player.skip(by: 5)
        #expect(player.position == 12)
        player.skip(by: 5)
        #expect(player.position == 15)
        player.play()
        #expect(player.position == 2)
    }

    /// Pressed again and again while it plays, also from the very start of a stretch.
    @Test func backNeverSticks() async throws {
        let player = try await opened(only: places)
        player.play(from: 10)
        var seen: [Double] = []
        for _ in 0..<4 {
            player.skip(by: -1)
            seen.append(player.position)
        }
        #expect(seen == [6, 3, 2, 2])
        #expect(player.isPlaying)
    }

    @Test func forwardPastTheEndWhilePlayingStops() async throws {
        let player = try await opened(only: places)
        player.play(from: 12)
        player.skip(by: 5)
        #expect(!player.isPlaying)
        #expect(player.position == 0)
    }

    @Test func withoutStretchesTheArrowsAreAsBefore() async throws {
        let player = try await opened()
        player.seek(to: 8)
        player.skip(by: 5)
        #expect(player.position == 13)
        player.skip(by: -20)
        #expect(player.position == 0)
        player.skip(by: 30)
        #expect(player.position == 20)
        player.play(from: 1)
        #expect(deck.calls == [.play(from: 1)])
    }

    /// Between two, it goes on with the next; in one, where it is; after the last, it pauses there.
    @Test(arguments: [(5.0, [6.0...7, 10...15]), (3, [3...4, 6...7, 10...15]), (17, nil)] as [(Double, [ClosedRange<Double>]?)])
    func turnedOnWhilePlaying(at place: Double, plays: [ClosedRange<Double>]?) async throws {
        let player = try await opened()
        player.play(from: place)
        player.playOnly(places)
        if let plays {
            #expect(player.isPlaying)
            #expect(player.position == plays[0].lowerBound)
            #expect(deck.calls == [.play(from: place), .playOnly(plays)])
        } else {
            #expect(!player.isPlaying)
            #expect(player.position == place)
            #expect(deck.calls == [.play(from: place), .stop])
            player.play()
            #expect(player.position == 2)
        }
    }

    @Test func turnedOnWhilePausedItStaysUntilPlay() async throws {
        let player = try await opened()
        player.seek(to: 5)
        player.playOnly(places)
        #expect(player.position == 5)
        #expect(deck.calls.isEmpty)
        player.play()
        #expect(player.position == 6)
    }

    @Test func turnedOffItPlaysOnFromWhereItIs() async throws {
        let player = try await opened(only: places)
        player.play(from: 6)
        player.playOnly(nil)
        #expect(player.isPlaying)
        #expect(deck.calls == [.playOnly([6...7, 10...15]), .play(from: 6)])
        player.pause()
        player.playOnly(places)
        player.playOnly(nil)
        #expect(!player.isPlaying)
        #expect(player.position == 6)
    }

    /// Someone else was renamed: nothing is heard of it.
    @Test func theSameStretchesAgainChangeNothing() async throws {
        let player = try await opened(only: places)
        player.play()
        player.playOnly(places)
        #expect(deck.calls == [.playOnly(places)])
        player.playOnly([2...4, 10...15])
        #expect(deck.calls.last == .playOnly([2...4, 10...15]))
    }

    @Test func stretchesTheAudioDoesNotHaveLeaveEverythingToPlay() async throws {
        let player = try await opened(only: [30...40])
        player.play()
        #expect(deck.calls == [.play(from: 0)])
    }
}
