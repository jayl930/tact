import Foundation
import Testing
@testable import TactEngineKit

@Suite struct LivePieceCutterTests {
    private static let window = LivePieceCutter.window

    /// Seconds as whole windows of 32 ms.
    private func windows(_ seconds: Double) -> Int { Int((seconds * 16_000 / Double(Self.window)).rounded()) }

    /// Feeds stretches of (probability, seconds), one window at a time, each sample telling its own position.
    private func feed(_ cutter: inout LivePieceCutter, _ parts: [(Float, Double)], from first: Int = 0) -> [LivePiece] {
        var at = first
        return parts.flatMap { probability, seconds in
            (0..<windows(seconds)).flatMap { _ -> [LivePiece] in
                let samples = (at..<(at + Self.window)).map(Float.init)
                at += Self.window
                return cutter.add(samples, probabilities: [probability])
            }
        }
    }

    @Test func aPauseEndsAPieceWithALittleRoomAroundIt() throws {
        var cutter = LivePieceCutter()
        let pieces = feed(&cutter, [(0, 1.6), (0.9, 3.2), (0, 0.8)])
        let piece = try #require(pieces.first)
        #expect(pieces.count == 1)
        #expect(abs(piece.start - 1.35) < 0.001)
        #expect(abs(piece.duration - 3.7) < 0.001)
        // The audio is what lies there, not something beside it.
        #expect(piece.samples.first == Float(Int(piece.start * 16_000)))
        #expect(piece.samples.last == Float(Int((piece.start + piece.duration) * 16_000) - 1))
        #expect(!cutter.isSpeaking)
    }

    @Test func aPieceIsReadyAsSoonAsThePauseIsLongEnough() {
        var cutter = LivePieceCutter()
        #expect(feed(&cutter, [(0.9, 3.2), (0, 0.48)]).isEmpty)
        #expect(cutter.isSpeaking)
        #expect(feed(&cutter, [(0, 0.032)]).count == 1)
    }

    @Test func aShortDipAndAnUncertainStretchDontCut() {
        var cutter = LivePieceCutter()
        #expect(feed(&cutter, [(0.9, 1.6), (0, 0.32), (0.9, 1.6), (0.2, 1.6), (0.9, 1.6)]).isEmpty)
        #expect(feed(&cutter, [(0, 0.8)]).count == 1)
    }

    @Test func silenceAndShortNoisesGiveNothing() {
        var cutter = LivePieceCutter()
        #expect(feed(&cutter, [(0, 60), (0.9, 0.16), (0, 5)]).isEmpty)
        #expect(cutter.finish() == nil)
    }

    @Test func nonstopSpeechIsCutAtTheLikeliestGapWithoutLosingAnything() {
        var cutter = LivePieceCutter()
        let pieces = feed(&cutter, [(0.9, 11.2), (0.4, 0.032), (0.9, 18.4), (0, 0.8)])
        #expect(pieces.count == 3)
        #expect(pieces.allSatisfy { $0.duration <= 12.01 })
        // In the middle of the window that dipped.
        #expect(abs(pieces[0].duration - 11.216) < 0.001)
        #expect(pieces[1].duration > 11.9)
        for (piece, next) in zip(pieces, pieces.dropFirst()) {
            #expect(abs(piece.start + piece.duration - next.start) < 0.0001)
            #expect(next.samples.first == (piece.samples.last ?? 0) + 1)
        }
    }

    @Test func aFewWordsAfterACutAreKept() {
        var cutter = LivePieceCutter()
        let pieces = feed(&cutter, [(0.9, 12.16), (0, 0.8)])
        #expect(pieces.count == 2)
        #expect((pieces.last?.duration ?? 9) < 1)
    }

    @Test func samplesMayComeInAnyPortion() {
        let probabilities: [Float] = Array(repeating: 0, count: 20) + Array(repeating: 0.9, count: 60) + Array(repeating: 0, count: 40)
        let samples = (0..<(probabilities.count * Self.window)).map(Float.init)
        var whole = LivePieceCutter()
        let expected = whole.add(samples, probabilities: probabilities)
        #expect(expected.count == 1)
        for size in [100, 512, 700, 8_000] {
            var cutter = LivePieceCutter()
            var pieces: [LivePiece] = []
            var judged = 0
            for start in stride(from: 0, to: samples.count, by: size) {
                let end = min(start + size, samples.count)
                pieces += cutter.add(Array(samples[start..<end]), probabilities: Array(probabilities[judged..<(end / Self.window)]))
                judged = end / Self.window
            }
            #expect(pieces == expected)
        }
    }

    @Test func finishingGivesWhatWasSaidAndGoesOnElsewhere() throws {
        var cutter = LivePieceCutter(startingAt: 100)
        #expect(feed(&cutter, [(0.9, 1.6)]).isEmpty)
        #expect(abs(cutter.end - 101.6) < 0.001)
        let finished = cutter.finish(nextStart: 200)
        let piece = try #require(finished)
        #expect(piece.start == 100)
        #expect(abs(piece.duration - 1.6) < 0.001)
        #expect(!cutter.isSpeaking)
        #expect(cutter.end == 200)
        let next = feed(&cutter, [(0.9, 1.6), (0, 0.8)])
        #expect(next.first?.start == 200)
    }

    @Test func finishingWithoutANewPlaceGoesOnWhereItWas() {
        var cutter = LivePieceCutter(startingAt: 10)
        _ = feed(&cutter, [(0, 1.6)])
        #expect(cutter.finish() == nil)
        #expect(abs(cutter.end - 11.6) < 0.001)
    }

    // MARK: Voice typing

    @Test func aDictationGoesOnThroughShortPauses() throws {
        var cutter = LivePieceCutter(rules: .typing)
        #expect(feed(&cutter, [(0.9, 3.2), (0, 1.6), (0.9, 3.2), (0, 0.8)]).isEmpty)
        #expect(cutter.isSpeaking)
        let finished = cutter.finish()
        let piece = try #require(finished)
        #expect(piece.start == 0)
        // Up to the last word and a little room behind it.
        #expect(abs(piece.duration - 8.25) < 0.001)
    }

    @Test func aPauseEndsADictationsPieceOnceEnoughWasSaid() {
        var cutter = LivePieceCutter(rules: .typing)
        #expect(feed(&cutter, [(0.9, 12.8), (0, 0.48)]).isEmpty)
        let pieces = feed(&cutter, [(0, 0.032)], from: windows(13.28) * Self.window)
        #expect(pieces.count == 1)
        #expect(abs((pieces.first?.duration ?? 0) - 13.05) < 0.001)
        #expect(!cutter.isSpeaking)
    }

    @Test func aPauseUnderWayCountsWhenThePieceGetsLongEnough() {
        var cutter = LivePieceCutter(rules: .typing)
        #expect(feed(&cutter, [(0.9, 11.2), (0, 0.64)]).isEmpty)
        let pieces = feed(&cutter, [(0, 0.32)], from: windows(11.84) * Self.window)
        #expect(pieces.count == 1)
        #expect(abs((pieces.first?.duration ?? 0) - 11.45) < 0.001)
    }

    @Test func aLongSilenceEndsADictationsPieceHoweverShort() {
        var cutter = LivePieceCutter(rules: .typing)
        #expect(feed(&cutter, [(0.9, 1.6), (0, 3.968)]).isEmpty)
        let pieces = feed(&cutter, [(0, 0.032)], from: windows(5.568) * Self.window)
        #expect(pieces.count == 1)
        #expect(abs((pieces.first?.duration ?? 0) - 1.85) < 0.001)
        #expect(cutter.finish() == nil)
    }

    @Test func aNonstopDictationFitsTheModelAndLosesNothing() throws {
        var cutter = LivePieceCutter(rules: .typing)
        var pieces = feed(&cutter, [(0.9, 60.8)])
        #expect(pieces.count == 2)
        let finished = cutter.finish()
        let last = try #require(finished)
        pieces.append(last)
        #expect(pieces.allSatisfy { $0.duration <= 28 })
        let samples = pieces.reduce(0) { $0 + $1.samples.count }
        #expect(samples == windows(60.8) * Self.window)
        for (piece, next) in zip(pieces, pieces.dropFirst()) {
            #expect(next.samples.first == (piece.samples.last ?? 0) + 1)
        }
    }

    @Test func oneShortWordIsEnoughForADictation() {
        var typing = LivePieceCutter(rules: .typing)
        #expect(feed(&typing, [(0, 0.8), (0.9, 0.16), (0, 0.16)]).isEmpty)
        #expect(typing.finish() != nil)
        // For captions that is a noise.
        var captions = LivePieceCutter()
        #expect(feed(&captions, [(0, 0.8), (0.9, 0.16), (0, 0.16)]).isEmpty)
        #expect(captions.finish() == nil)
    }

    @Test func aDictationWithoutAWordGivesNothing() {
        var cutter = LivePieceCutter(rules: .typing)
        #expect(cutter.finish() == nil)
        #expect(feed(&cutter, [(0, 8)]).isEmpty)
        #expect(cutter.finish() == nil)
    }

    @Test func aBacklogWithoutALimitKeepsEverything() {
        var backlog = LiveBacklog(limit: .infinity)
        let piece = LivePiece(start: 0, samples: [Float](repeating: 0, count: 28 * 16_000))
        let entries = (0..<5).map { _ in LiveBacklog.Entry(track: .mic, piece: piece) }
        for entry in entries {
            #expect(backlog.add(entry).isEmpty)
        }
        for entry in entries {
            #expect(backlog.next()?.id == entry.id)
        }
        #expect(backlog.next() == nil)
    }

    // MARK: Backlog and messages

    @Test func aBacklogLetsTheOldestGo() {
        var backlog = LiveBacklog(limit: 20)
        func entry(_ start: Double, seconds: Int, _ track: TrackKind) -> LiveBacklog.Entry {
            LiveBacklog.Entry(track: track, piece: LivePiece(start: start, samples: [Float](repeating: 0, count: seconds * 16_000)))
        }
        let first = entry(0, seconds: 10, .mic)
        let second = entry(5, seconds: 10, .system)
        #expect(backlog.add(first).isEmpty)
        #expect(backlog.add(second).isEmpty)
        #expect(backlog.add(entry(10, seconds: 5, .mic)) == [first])
        // With its track and its start: a line that was told to come has to be taken back.
        #expect(backlog.add(entry(15, seconds: 10, .mic)) == [second])
        #expect(backlog.next()?.piece.start == 10)
        #expect(backlog.next()?.piece.start == 15)
        #expect(backlog.next() == nil)
        // One alone is always worth trying.
        #expect(backlog.add(entry(20, seconds: 30, .mic)).isEmpty)
        #expect(backlog.next()?.piece.start == 20)
    }

    /// What is told about the lines to come, window by window.
    private func outlook(_ cutter: inout LivePieceCutter, _ parts: [(Float, Double)]) -> [LiveEvent] {
        var outlook = LiveOutlook()
        return parts.flatMap { part in
            (0..<windows(part.1)).flatMap { _ -> [LiveEvent] in
                let pieces = cutter.add([Float](repeating: 0, count: Self.window), probabilities: [part.0])
                return outlook.note(pieces, speakingSince: cutter.speakingSince)
            }
        }
    }

    @Test func aLineToComeIsToldAsItsSpeechBeginsAndEnds() {
        var cutter = LivePieceCutter()
        let events = outlook(&cutter, [(0, 1.6), (0.9, 3.2), (0, 0.8)])
        #expect(events == [.coming(start: 1.35, end: nil), .coming(start: 1.35, end: 1.35 + 3.7)])
    }

    @Test func aNoiseIsTakenBack() {
        var cutter = LivePieceCutter()
        let events = outlook(&cutter, [(0, 1.6), (0.9, 0.16), (0, 2)])
        #expect(events == [.coming(start: 1.35, end: nil), .coming(start: 1.35, end: 1.35)])
    }

    @Test func nonstopSpeechTellsEachOfItsLines() {
        var cutter = LivePieceCutter()
        let events = outlook(&cutter, [(0.9, 11.2), (0.4, 0.032), (0.9, 4), (0, 0.8)])
        #expect(events.count == 4)
        guard case .coming(0, nil) = events[0], case .coming(0, let cut?) = events[1] else {
            Issue.record("\(events)")
            return
        }
        // The rest goes on right where the first was cut.
        #expect(events[2] == .coming(start: cut, end: nil))
    }

    @Test func aPieceThatBeganAndEndedInOneBatchIsToldToo() {
        var outlook = LiveOutlook()
        let piece = LivePiece(start: 2, samples: [Float](repeating: 0, count: 16_000))
        #expect(outlook.note([piece], speakingSince: 4) == [.coming(start: 2, end: 3), .coming(start: 4, end: nil)])
        #expect(outlook.note([], speakingSince: 4).isEmpty)
    }

    @Test func audioAndEventsSurviveTheTrip() throws {
        let audio = LiveAudio(track: .system, start: 1.5, samples: [0, -1, 0.25, .leastNonzeroMagnitude])
        #expect(LiveAudio(track: .system, start: 1.5, data: audio.data) == audio)
        #expect(LiveAudio(track: .mic, start: 0, data: Data()).samples.isEmpty)
        let line = LiveLine(track: .mic, start: 1, end: 2, text: "네 그럼요", wordStarts: [1, 1.5])
        for event in [LiveEvent.ready, .speaking(.system, true), .coming(start: 1.35, end: nil),
                      .coming(start: 1.35, end: 5.05), .line(line), .failed("x")] {
            #expect(try EngineCoding.decode(LiveEvent.self, from: EngineCoding.encode(event)) == event)
        }
    }
}
