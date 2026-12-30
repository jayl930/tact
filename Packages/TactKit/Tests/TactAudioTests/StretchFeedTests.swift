import AVFoundation
import Foundation
import Testing
@testable import TactAudio

/// What is heard when only some stretches play. Everything renders into memory, so nothing is played.
@Suite struct StretchFeedTests {
    /// One speaker's stretches. The other one talks all the rest of the time.
    private let places: [ClosedRange<Double>] = [0.5...1.7, 2.0123...2.3, 3.1...6.4567, 7...7.05, 8...9]
    private let duration = 10.0

    /// A track with a tone for either speaker, as loud as asked for.
    private func track(theirs: Float, others: Float, rate: Double = 48_000, seconds: Double = 10, aac: Bool = false) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).\(aac ? "aac" : "caf")")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let count = Int(seconds * rate)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)))
        buffer.frameLength = AVAudioFrameCount(count)
        let samples = try #require(buffer.floatChannelData)[0]
        // A recording's AAC file comes out this much later than it was written. A transcript is made from what
        // comes out, so its times have that in them.
        let early = aac ? 2_112 : 0
        for frame in 0..<count {
            let time = Double(frame + early) / rate
            let isTheirs = places.contains { $0.contains(time) }
            samples[frame] = isTheirs ? theirs * Float(cos(2 * .pi * 200 * time)) : others * Float(cos(2 * .pi * 1_000 * time))
        }
        let settings: [String: Any] = aac
            ? [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000]
            : format.settings
        try AVAudioFile(forWriting: url, settings: settings).write(from: buffer)
        return url
    }

    /// One track in the middle of two channels, which is what it is turned down to there.
    private let middle = Float(0.5).squareRoot()

    /// A graph that renders into memory.
    private func graph(speed: Float) throws -> PlaybackGraph {
        let graph = PlaybackGraph()
        let output = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        try graph.engine.enableManualRenderingMode(.offline, format: output, maximumFrameCount: 512)
        graph.setRate(speed)
        return graph
    }

    /// The next `seconds` of what the graph plays.
    private func render(_ graph: PlaybackGraph, seconds: Double, each: (Double) throws -> Void = { _ in }) throws -> [Float] {
        let engine = graph.engine
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 512))
        var heard: [Float] = []
        while Double(heard.count) < seconds * 48_000 {
            try #require(engine.renderOffline(512, to: buffer) == .success)
            let samples = try #require(buffer.floatChannelData)[0]
            heard += UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength))
            try each(Double(heard.count) / 48_000)
        }
        return heard
    }

    /// Plays the stretches of these files, handing over more only as they are played.
    private func play(_ urls: [URL], only places: [ClosedRange<Double>]? = nil, speed: Float = 1,
                      fade: Double = StretchFeed.fade) throws -> [Float] {
        let graph = try graph(speed: speed)
        let tracks = try urls.map { url in
            let track = StretchFeed.Track(file: try AVAudioFile(forReading: url), node: AVAudioPlayerNode())
            graph.engine.attach(track.node)
            graph.engine.connect(track.node, to: graph.mixer, format: track.file.processingFormat)
            return track
        }
        defer { urls.forEach { try? FileManager.default.removeItem(at: $0) } }
        let stretches = try #require(PlayStretches(places ?? self.places, duration: duration))
        let feed = StretchFeed(tracks: tracks, stretches: stretches, fade: fade) { _ in }
        try #require(graph.startAnew())
        defer { graph.engine.stop() }
        feed.fill(upTo: 3)
        tracks.forEach { $0.node.play() }
        return try render(graph, seconds: stretches.total / Double(speed) + 0.2) { feed.fill(upTo: $0 * Double(speed) + 3) }
    }

    private func loudest(_ samples: [Float]) -> Float {
        samples.map(abs).max() ?? 0
    }

    /// The biggest change from one sample to the next.
    private func step(_ samples: [Float]) -> Float {
        zip(samples, samples.dropFirst()).map { abs($1 - $0) }.max() ?? 0
    }

    /// The speaker is silent here, so whatever is heard is somebody else.
    @Test(arguments: [1, 1.5, 2] as [Float], [16_000, 44_100, 48_000] as [Double])
    func nothingOfTheOthersIsHeard(speed: Float, rate: Double) throws {
        let heard = try play([track(theirs: 0, others: 0.9, rate: rate), track(theirs: 0, others: 0.9, rate: rate)], speed: speed)
        #expect(loudest(heard) < 0.001)
    }

    /// At normal speed every sample is known: the stretches one after another, all as late as the first. The
    /// graph itself is that late, because its mixer works at another sample rate.
    @Test func everySampleIsWhereItBelongs() throws {
        let heard = try play([track(theirs: 0.5, others: 0.9)])
        let stretches = try #require(PlayStretches(places, duration: duration))
        func wrong(late: Int) -> Int {
            stretches.all.reduce(0) { wrong, stretch in
                let first = Int((stretch.before * 48_000).rounded()) + late
                let from = Int((stretch.place.lowerBound * 48_000).rounded())
                let count = Int(((stretch.place.upperBound - stretch.place.lowerBound) * 48_000).rounded())
                // Without the fades.
                return wrong + (300..<(count - 300)).count { index in
                    abs(heard[first + index] - middle * 0.5 * Float(cos(2 * .pi * 200 * Double(from + index) / 48_000))) > 0.01
                }
            }
        }
        let late = try #require((0..<100).min { wrong(late: $0) < wrong(late: $1) })
        #expect(wrong(late: late) == 0)
        #expect(loudest(Array(heard.dropFirst(Int(stretches.total * 48_000) + 100))) == 0)
    }

    /// Without the fade the sound breaks off in the middle of a wave.
    @Test func aJoinIsNoLouderStepThanTheSpeechItself() throws {
        let own = middle * 0.5 * 2 * Float.pi * 200 / 48_000
        let faded = try step(play([track(theirs: 0.5, others: 0.9)]))
        let hard = try step(play([track(theirs: 0.5, others: 0.9)], fade: 0))
        #expect(faded < own * 1.1)
        #expect(hard > own * 5)
    }

    /// The same sound on both tracks, once upside down: they cancel out for as long as they are together.
    @Test(arguments: [1, 1.5, 2] as [Float]) func theTracksStayTogether(speed: Float) throws {
        let heard = try play([track(theirs: 0.5, others: 0.9), track(theirs: -0.5, others: -0.9)], speed: speed)
        #expect(loudest(heard) < 0.0001)
    }

    /// The second track is upside down again, and ends at 5 s, 3.3868 s into what plays: from there on the first
    /// is heard alone, and where it would be without the other.
    @Test func aShorterTrackIsSilentAfterItsEnd() throws {
        let alone = try play([track(theirs: 0.5, others: 0.9)])
        let heard = try play([track(theirs: 0.5, others: 0.9), track(theirs: -0.5, others: -0.9, seconds: 5)])
        let stretches = try #require(PlayStretches(places, duration: duration))
        let end = Int(stretches.played(until: 5) * 48_000)
        #expect(loudest(Array(heard[..<(end - 100)])) < 0.0001)
        #expect(loudest(Array(heard[(end + 100)...])) > 0.3)
        #expect(zip(heard, alone).dropFirst(end + 100).allSatisfy { abs($0 - $1) < 0.0001 })
    }

    /// The microphone and the Mac's sound needn't have the same sample rate. Each is resampled by itself, which
    /// makes one of them a little later all the way, but never more so with every stretch.
    @Test(arguments: [16_000, 44_100] as [Double]) func tracksOfTwoSampleRatesStayTogether(rate: Double) throws {
        let heard = try play([track(theirs: 0.5, others: 0.9), track(theirs: -0.5, others: -0.9, rate: rate)])
        let stretches = try #require(PlayStretches(places, duration: duration))
        let left = stretches.all.map { stretch in
            let first = Int(stretch.before * 48_000) + 600
            return loudest(Array(heard[first..<(first + 1_200)]))
        }
        // What a shift by one sample of the second track would change. A stretch starts at a whole one.
        let sample = middle * 0.5 * 2 * Float.pi * 200 / Float(rate)
        #expect((left.max() ?? 1) - (left.min() ?? 0) < sample, "\(left)")
    }

    /// Recordings are AAC, which smears a sound a little over its edges. The fade takes most of that away.
    @Test func hardlyAnythingOfTheOthersIsHeardInARecording() throws {
        let heard = try play([track(theirs: 0, others: 0.9, aac: true)])
        #expect(loudest(heard) < 0.05)
    }

    /// A long stretch is read in pieces. In a recording they have to fit together as if it was read in one go.
    @Test(arguments: [44_100, 48_000] as [Double]) func aLongStretchIsTheFileItself(rate: Double) throws {
        let url = try track(theirs: 0.5, others: 0.9, rate: rate, aac: true)
        let whole = try AVAudioFile(forReading: url)
        let format = whole.processingFormat
        let skipped = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate)))
        let straight = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(8 * rate)))
        try read(whole, into: skipped)
        try read(whole, into: straight)
        let graph = try graph(speed: 1)
        let node = AVAudioPlayerNode()
        graph.engine.attach(node)
        graph.engine.connect(node, to: graph.mixer, format: format)
        try #require(graph.startAnew())
        defer { graph.engine.stop() }
        node.scheduleBuffer(straight)
        node.play()
        let expected = try render(graph, seconds: 8.2)
        let heard = try play([url], only: [1...9], fade: 0)
        try #require(heard.count == expected.count)
        #expect(loudest(expected) > 0.3)
        // The mixer rounds, to a few ten-millionths.
        let wrong = heard.indices.filter { abs(heard[$0] - expected[$0]) > 0.00001 }
        #expect(wrong.isEmpty, "\(wrong.count) samples, from \(wrong.first ?? 0) to \(wrong.last ?? 0)")
    }

    /// Fills the buffer from where the file is.
    private func read(_ file: AVAudioFile, into buffer: AVAudioPCMBuffer) throws {
        let part = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: buffer.frameCapacity))
        let (from, into) = (try #require(part.floatChannelData)[0], try #require(buffer.floatChannelData)[0])
        while buffer.frameLength < buffer.frameCapacity {
            try file.read(into: part, frameCount: buffer.frameCapacity - buffer.frameLength)
            try #require(part.frameLength > 0)
            (into + Int(buffer.frameLength)).update(from: from, count: Int(part.frameLength))
            buffer.frameLength += part.frameLength
        }
    }

    /// The deck itself, from being asked to the last sample.
    @Test(.timeLimit(.minutes(1))) @MainActor func theDeckPlaysThemAll() async throws {
        let url = try track(theirs: 0.5, others: 0, aac: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let graph = try graph(speed: 1)
        let deck = AudioDeck(graph: graph)
        deck.open(OpenedTracks(files: [try AVAudioFile(forReading: url)], duration: duration), rate: 1) {}
        let stretches = try #require(PlayStretches(places, duration: duration))
        let sound = await withCheckedContinuation { continuation in
            deck.play(stretches) { continuation.resume(returning: $0) }
        }
        let played = try #require(sound).played
        // Far slower than the queue hands over more, and still ten times as fast as it is heard.
        let heard = try render(graph, seconds: stretches.total + 0.2) { _ in usleep(1_000) }
        #expect(played() ?? 0 >= stretches.total)
        // Every tenth of a second has the tone, and after the last there is nothing.
        let quietest = stride(from: 0, to: Int(stretches.total * 48_000) - 4_800, by: 4_800).map { loudest(Array(heard[$0..<($0 + 4_800)])) }.min()
        #expect(quietest ?? 0 > 0.3)
        #expect(loudest(Array(heard.dropFirst(Int((stretches.total + 0.1) * 48_000)))) < 0.001)
        deck.close()
    }

    @MainActor private func play(_ places: [ClosedRange<Double>], on deck: AudioDeck) async throws -> PlayingSound {
        let stretches = try #require(PlayStretches(places, duration: duration))
        let sound = await withCheckedContinuation { continuation in
            deck.play(stretches) { continuation.resume(returning: $0) }
        }
        return try #require(sound)
    }

    @MainActor private func opened(_ url: URL, in graph: PlaybackGraph) throws -> AudioDeck {
        let deck = AudioDeck(graph: graph)
        deck.open(OpenedTracks(files: [try AVAudioFile(forReading: url)], duration: duration), rate: 1) {}
        return deck
    }

    /// Asked for while the queue may still be handing over the stretches before, at first right away and then
    /// later and later. All that is heard then is the new stretch of 0.2 s. A new graph every time: one that
    /// renders into memory and is started again waits before it plays, for as long as it has been there.
    @Test(.timeLimit(.minutes(1)), arguments: [true, false]) @MainActor func nothingOfTheOldStretchesFollows(stops: Bool) async throws {
        let url = try track(theirs: 0.5, others: 0)
        defer { try? FileManager.default.removeItem(at: url) }
        for round in 0..<4 {
            let graph = try graph(speed: 1)
            let deck = try opened(url, in: graph)
            _ = try await play(places, on: deck)
            if round > 0 {
                #expect(try loudest(render(graph, seconds: 0.5 * Double(round))) > 0.3)
            }
            if stops {
                deck.stop()
            }
            _ = try await play([8...8.2], on: deck)
            let heard = try render(graph, seconds: 2)
            let loud = stride(from: 0, to: heard.count - 480, by: 480).count { loudest(Array(heard[$0..<($0 + 480)])) > 0.1 }
            #expect((19...22).contains(loud), "\(loud) hundredths of a second")
            deck.close()
        }
    }

    /// The files the stretches are read from go with the tracks they belong to, also when a play is asked for
    /// just before those are closed.
    @Test(.timeLimit(.minutes(1))) @MainActor func otherTracksAreReadFromTheirOwnFiles() async throws {
        let (silent, loud) = (try track(theirs: 0, others: 0), try track(theirs: 0.5, others: 0))
        defer { [silent, loud].forEach { try? FileManager.default.removeItem(at: $0) } }
        let graph = try graph(speed: 1)
        let deck = try opened(silent, in: graph)
        _ = try await play(places, on: deck)
        #expect(try loudest(render(graph, seconds: 0.5)) == 0)
        let stretches = try #require(PlayStretches(places, duration: duration))
        deck.play(stretches) { _ in }
        deck.close()
        deck.open(OpenedTracks(files: [try AVAudioFile(forReading: loud)], duration: duration), rate: 1) {}
        _ = try await play(places, on: deck)
        #expect(try loudest(render(graph, seconds: stretches.total)) > 0.3)
        deck.close()
    }
}
