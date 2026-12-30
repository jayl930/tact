import Foundation
import TactEngineKit
import Testing
@testable import TactCore

/// Which times are played for one speaker.
@Suite struct SpokenStretchesTests {
    private func line(_ start: Double, _ end: Double, _ speaker: Int) -> Segment {
        Segment(start: start, end: end, text: "말", speaker: speaker, track: .mic)
    }

    /// Voice 0 is the speaker, with voice 2 joined to it. Voice 1 is someone else.
    private func result(_ lines: [Segment]) -> MeetingResult {
        var speakers = [0, 1, 2].map { Speaker(index: $0, personID: nil, unknownNumber: $0, embedding: [], talkTime: Double(10 - $0)) }
        speakers[2].joined = 0
        return MeetingResult(
            segments: lines,
            speakers: speakers, modelID: "m", embeddingModelID: "e"
        )
    }

    private func stretches(_ lines: [Segment]) throws -> [ClosedRange<Double>] {
        let result = result(lines)
        return Transcript.stretches(of: try #require(result.group(of: 0)), in: result)
    }

    @Test func linesCloseTogetherAreOne() throws {
        #expect(try stretches([line(1, 2, 0), line(2.4, 3, 0), line(3.5, 4, 0), line(6, 7, 0)]) == [1...3, 3.5...4, 6...7])
    }

    @Test func everyVoiceOfTheSpeakerCounts() throws {
        #expect(try stretches([line(1, 2, 0), line(2, 3, 2), line(3, 5, 1), line(5, 6, 2)]) == [1...3, 5...6])
    }

    @Test func linesOutOfOrderAndOverEachOther() throws {
        #expect(try stretches([line(8, 9, 0), line(1, 5, 0), line(2, 3, 2), line(4, 6, 2)]) == [1...6, 8...9])
    }

    /// A short "yes" by someone else in the pause would be heard.
    @Test func aPauseWithSomeoneElseInItIsNotJoined() throws {
        #expect(try stretches([line(1, 2, 0), line(2.1, 2.3, 1), line(2.4, 3, 0)]) == [1...2, 2.4...3])
        // Theirs began before the pause and goes on in it.
        #expect(try stretches([line(1, 2, 0), line(1.5, 2.2, 1), line(2.4, 3, 0)]) == [1...2, 2.4...3])
        // Said over the speaker, and over before the pause.
        #expect(try stretches([line(1, 2, 0), line(1.5, 1.8, 1), line(2.4, 3, 0)]) == [1...3])
    }

    @Test func linesWithoutLengthOrWordsAreLeftOut() throws {
        var result = result([line(1, 1, 0), line(2, 3, 0), line(5, 6, 0)])
        result.segments[2].text = " "
        #expect(Transcript.stretches(of: try #require(result.group(of: 0)), in: result) == [2...3])
    }

    @Test func theLineBeingSaidIsTheirs() throws {
        let result = result([line(1, 5, 0), line(2, 3, 1), line(6, 7, 1), line(8, 9, 2)])
        let group = try #require(result.group(of: 0))
        #expect([0.5, 2.5, 6.5, 8.5].map { Transcript.line(at: $0, of: group, in: result.segments) } == [nil, 0, 2, 3])
        #expect(Transcript.line(at: 2.5, in: result.segments) == 1)
    }
}
