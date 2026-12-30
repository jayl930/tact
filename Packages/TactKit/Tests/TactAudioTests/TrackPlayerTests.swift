import AVFoundation
import Foundation
import Observation
import os
import TactAudioObjC
import Testing
@testable import TactAudio

/// A deck without an audio graph, so no sound output is needed. It notes what it is asked, and a test
/// answers each `play` when it wants to.
@MainActor
final class FakeDeck: PlaybackDeck {
    enum Call: Equatable {
        case open(files: Int, rate: Float)
        case close
        case play(from: Double)
        case playOnly([ClosedRange<Double>])
        case stop
        case setRate(Float)
    }

    var calls: [Call] = []
    /// One for every `play`, in the order they were asked for.
    private(set) var answers: [@MainActor @Sendable (PlayingSound?) -> Void] = []
    /// Tells the player that the output device went away.
    private(set) var changed: (@MainActor @Sendable () -> Void)?

    func open(_ tracks: OpenedTracks, rate: Float, changed: @escaping @MainActor @Sendable () -> Void) {
        calls.append(.open(files: tracks.files.count, rate: rate))
        self.changed = changed
    }

    func close() {
        calls.append(.close)
    }

    func play(from seconds: Double, started: @escaping @MainActor @Sendable (PlayingSound?) -> Void) {
        calls.append(.play(from: seconds))
        answers.append(started)
    }

    func play(_ stretches: PlayStretches, started: @escaping @MainActor @Sendable (PlayingSound?) -> Void) {
        calls.append(.playOnly(stretches.all.map(\.place)))
        answers.append(started)
    }

    func stop() {
        calls.append(.stop)
    }

    func setRate(_ rate: Float) {
        calls.append(.setRate(rate))
    }
}

/// What views read changes at the press, and what moves waits for the sound. No test counts on how much time
/// passes: a sound starts at `start`, and the bar is asked where it is so long before or after that.
@MainActor
@Suite struct TrackPlayerTests {
    private let deck = FakeDeck()
    private let start = ContinuousClock.now

    /// A sound whose nodes say that they have played for so many seconds.
    private func sound(played: Double? = nil) -> PlayingSound {
        PlayingSound(start: start, played: { played })
    }

    /// A player with four seconds of silence open. What its deck was asked until then is forgotten.
    private func opened() async throws -> TrackPlayer {
        let player = TrackPlayer(deck: deck)
        try await openSilence(in: player)
        try #require(player.duration == 4)
        deck.calls = []
        return player
    }

    /// Waits until the player, which looks at the nodes' clock by itself while it plays, says it is there.
    private func wait(for player: TrackPlayer, toReach place: Double) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            var waits = true
            player.follow("wait") { now in
                if waits, now == place {
                    waits = false
                    continuation.resume()
                }
            }
        }
        player.unfollow("wait")
    }

    private func openSilence(in player: TrackPlayer) async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("mic.wav")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 64_000))
        buffer.frameLength = 64_000
        // Closed again before it is read.
        try { try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer) }()
        await player.load([url])
    }

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func playShowsAtOnceAndTheBarWaitsForTheSound() async throws {
        let player = try await opened()
        player.play(from: 1)
        #expect(player.isPlaying)
        #expect(player.position == 1)
        // However long the device takes.
        #expect(player.position(at: start + .seconds(60)) == 1)

        deck.answers[0](sound())
        #expect(player.position(at: start - .seconds(1)) == 1)
        #expect(player.position(at: start) == 1)
        #expect(player.position(at: start + .seconds(2)) == 3)
    }

    @Test func aPauseBeforeTheSoundStaysWhereItWas() async throws {
        let player = try await opened()
        player.play(from: 2)
        player.pause()
        #expect(!player.isPlaying)
        #expect(player.position == 2)
        #expect(deck.calls == [.play(from: 2), .stop])

        // This answer was on its way already.
        deck.answers[0](sound(played: 1))
        #expect(!player.isPlaying)
        #expect(player.position(at: start + .seconds(1)) == 2)
    }

    @Test func anAnswerAfterTheRecordingWasLeftChangesNothing() async throws {
        let player = try await opened()
        player.play(from: 2)
        player.unload()
        #expect(deck.calls.last == .close)
        deck.answers[0](sound(played: 1))
        #expect(!player.isPlaying)
        #expect(player.position == 0)
        #expect(player.duration == 0)
    }

    @Test func ofTwoPlacesOnlyTheLastOneCounts() async throws {
        let player = try await opened()
        player.play(from: 1)
        player.play(from: 2)
        deck.answers[0](sound())
        #expect(player.position(at: start + .seconds(1)) == 2)
        deck.answers[1](sound())
        #expect(player.position(at: start + .seconds(1)) == 3)
    }

    @Test func aLateNoDoesNotStopTheNewerSound() async throws {
        let player = try await opened()
        player.play(from: 1)
        player.play(from: 2)
        deck.answers[0](nil)
        #expect(player.isPlaying)
    }

    @Test func aSoundThatCannotStartLeavesThePlayerPaused() async throws {
        let player = try await opened()
        player.play(from: 2)
        deck.answers[0](nil)
        #expect(!player.isPlaying)
        #expect(player.position == 2)
    }

    /// What shows `isPlaying` isn't told of a change that is none.
    @Test func aSeekWhilePlayingDoesNotStopInBetween() async throws {
        let player = try await opened()
        player.play(from: 1)
        deck.answers[0](sound(played: 0.5))
        let told = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking {
            _ = player.isPlaying
        } onChange: {
            told.withLock { $0 = true }
        }
        player.seek(to: 3)
        let changed = told.withLock { $0 }
        #expect(player.isPlaying)
        #expect(!changed)
        #expect(deck.calls == [.play(from: 1), .play(from: 3)])
    }

    @Test func aSeekToTheEndWhilePlayingGoesBackToTheStart() async throws {
        let player = try await opened()
        player.play(from: 1)
        deck.answers[0](sound(played: 0.5))
        player.seek(to: player.duration)
        #expect(!player.isPlaying)
        #expect(player.position == 0)
        #expect(deck.calls == [.play(from: 1), .stop])
    }

    @Test func playAtTheEndStartsOver() async throws {
        let player = try await opened()
        player.seek(to: player.duration)
        #expect(player.position == player.duration)
        player.play()
        #expect(player.isPlaying)
        #expect(deck.calls == [.play(from: 0)])
    }

    @Test func aSoundThatHasPlayedToItsEndGoesBackToTheStart() async throws {
        let player = try await opened()
        player.play(from: 3)
        deck.answers[0](sound(played: 1))
        // A pause reads the clock at once, so there is no tick to wait for.
        player.pause()
        #expect(!player.isPlaying)
        #expect(player.position == 0)
    }

    @Test(.timeLimit(.minutes(1))) func atTheEndItStopsByItself() async throws {
        let player = try await opened()
        player.play(from: 3)
        deck.answers[0](sound(played: 1))
        await wait(for: player, toReach: 0)
        #expect(!player.isPlaying)
        #expect(player.position == 0)
        #expect(deck.calls == [.play(from: 3), .stop])
    }

    @Test func aNewSpeedMovesNothingBeforeTheSoundStarts() async throws {
        let player = try await opened()
        player.play(from: 1)
        player.setRate(2)
        #expect(player.position(at: start + .seconds(60)) == 1)

        // Nor after the answer, while the start is still ahead.
        let ahead = ContinuousClock.now + .seconds(60)
        deck.answers[0](PlayingSound(start: ahead, played: { nil }))
        player.setRate(1.5)
        #expect(player.position(at: ahead) == 1)
        #expect(player.position(at: ahead + .seconds(1)) == 2.5)
        #expect(deck.calls == [.play(from: 1), .setRate(2), .setRate(1.5)])
    }

    @Test func aNewSpeedWhilePlayingKeepsThePlace() async throws {
        let player = try await opened()
        player.play(from: 1)
        deck.answers[0](PlayingSound(start: ContinuousClock.now - .seconds(0.5), played: { nil }))
        let now = ContinuousClock.now
        let place = player.position(at: now)
        player.setRate(2)
        // The player takes the time itself when the speed changes, so the two are this much apart at most.
        let apart = (ContinuousClock.now - now) / Duration.seconds(1) + 0.001
        #expect(abs(player.position(at: now) - place) < apart)
        #expect(abs(player.position(at: now + .seconds(1)) - (place + 2)) < apart)
    }

    /// The player bar's speed is remembered, and set before the audio is open.
    @Test func theSpeedComesWithTheTracks() async throws {
        let player = TrackPlayer(deck: deck)
        player.setRate(1.5)
        try await openSilence(in: player)
        #expect(deck.calls.last == .open(files: 1, rate: 1.5))
    }

    @Test func aFollowerHearsOfTheNewPlaceAtThePress() async throws {
        let player = try await opened()
        var heard: [Double] = []
        player.follow("test") { heard.append($0) }
        player.play(from: 2)
        #expect(heard == [0, 2])
    }

    /// The engine has stopped by then, and its nodes no longer say how much they have played.
    @Test(.timeLimit(.minutes(1))) func aChangedOutputDevicePausesWhereItWas() async throws {
        let player = try await opened()
        let played = OSAllocatedUnfairLock<Double?>(initialState: 0.5)
        player.play(from: 1)
        deck.answers[0](PlayingSound(start: start, played: { played.withLock { $0 } }))
        await wait(for: player, toReach: 1.5)
        played.withLock { $0 = nil }
        deck.changed?()
        #expect(!player.isPlaying)
        #expect(player.position == 1.5)
        #expect(deck.calls == [.play(from: 1), .stop])
    }

    /// AVFAudio raises an exception for a node that is attached to no engine. Uncaught, it would end the tests.
    @Test func aNodeWithoutAnEngineDoesNotStart() {
        #expect(!startNode(AVAudioPlayerNode(), at: soon))
    }

    /// The deck can't look early enough whether its engine still runs. This engine renders into memory, so no
    /// output device is needed.
    @Test(arguments: [true, false]) func aNodeStartsWhenItsEngineRuns(runs: Bool) throws {
        let engine = AVAudioEngine()
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
        let node = AVAudioPlayerNode()
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        if runs {
            try engine.start()
        }
        #expect(startNode(node, at: soon) == runs)
        engine.stop()
    }

    /// The units behind the nodes keep the last samples they were given, which at a seek are from the old
    /// place. They must not come out, not even with the next sound, and that one is silence here.
    @Test(arguments: [1, 1.5] as [Float], [16_000, 44_100, 48_000] as [Double])
    func nothingOfTheOldPlaceIsLeft(speed: Float, sampleRate: Double) throws {
        let graph = PlaybackGraph()
        let output = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        try graph.engine.enableManualRenderingMode(.offline, format: output, maximumFrameCount: 512)
        graph.setRate(speed)
        let node = AVAudioPlayerNode()
        let track = try #require(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1))
        graph.engine.attach(node)
        graph.engine.connect(node, to: graph.mixer, format: track)
        try #require(graph.startAnew())
        defer { graph.engine.stop() }

        node.scheduleBuffer(try tone(0.5, in: track))
        node.play()
        #expect(try loudest(from: graph.engine) > 0.3)

        node.stop()
        try #require(graph.startAnew())
        #expect(try loudest(from: graph.engine) < 0.001)
        node.scheduleBuffer(try tone(0, in: track))
        node.play()
        #expect(try loudest(from: graph.engine) < 0.001)
    }

    /// A second of 440 Hz.
    private func tone(_ volume: Float, in format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        let count = AVAudioFrameCount(format.sampleRate)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count))
        buffer.frameLength = count
        let samples = try #require(buffer.floatChannelData)[0]
        for frame in 0..<Int(count) {
            samples[frame] = volume * Float(sin(2 * .pi * 440 * Double(frame) / format.sampleRate))
        }
        return buffer
    }

    /// The loudest sample of the next 0.4 s.
    private func loudest(from engine: AVAudioEngine) throws -> Float {
        let frames = engine.manualRenderingMaximumFrameCount
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: frames))
        var loudest: Float = 0
        for _ in 0..<40 {
            try #require(engine.renderOffline(frames, to: buffer) == .success)
            let samples = try #require(buffer.floatChannelData)[0]
            for frame in 0..<Int(buffer.frameLength) {
                loudest = max(loudest, abs(samples[frame]))
            }
        }
        return loudest
    }

    /// As far ahead as the deck starts its nodes.
    private var soon: AVAudioTime {
        AVAudioTime(hostTime: mach_absolute_time() + AVAudioTime.hostTime(forSeconds: 0.05))
    }

    @Test func filesThatCannotBeReadLeaveNothingToPlay() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let text = folder.appendingPathComponent("mic.wav")
        try "this is not audio".write(to: text, atomically: true, encoding: .utf8)
        let missing = folder.appendingPathComponent("system.wav")

        let player = TrackPlayer(deck: deck)
        await player.load([text, missing])
        #expect(player.duration == 0)
        player.play()
        #expect(!player.isPlaying)
        #expect(deck.calls == [.stop, .close])
    }
}
