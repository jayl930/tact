import Foundation
import Testing
import TactEngineKit
@testable import TactCore

/// Where the text goes when someone's menu opens. Every paragraph is 100 tall, one right under the other.
@Suite struct NearestLineTests {
    /// Two lines each: 0 and 1, 2 and 3, and so on.
    private func paragraphs(_ speakers: [Int]) -> [TranscriptParagraph] {
        speakers.enumerated().map { row, speaker in
            TranscriptParagraph(lines: [row * 2, row * 2 + 1], speaker: speaker, start: Double(row), end: Double(row) + 1)
        }
    }

    private func line(of voices: [Int], in speakers: [Int], sight: ClosedRange<CGFloat>) -> Int? {
        let all = voices.map { Speaker(index: $0, personID: nil, unknownNumber: nil, embedding: [], talkTime: 1) }
        let group = SpeakerGroup(main: all[0], others: Array(all.dropFirst()))
        return Transcript.nearestLine(of: group, in: paragraphs(speakers), sight: sight, least: 24) { row in
            CGFloat(row) * 100...CGFloat(row) * 100 + 100
        }
    }

    @Test func nothingMovesWithOneInSight() {
        #expect(line(of: [1], in: [0, 0, 1, 0, 0], sight: 100...400) == nil)
        // Theirs further away changes nothing.
        #expect(line(of: [1], in: [1, 0, 1, 0, 1], sight: 100...400) == nil)
        // Nor does a paragraph taller than what is in sight.
        #expect(line(of: [0], in: [0], sight: 30...60) == nil)
    }

    @Test func theNearestIsOverOrUnder() {
        // Over it, the last line of the paragraph.
        #expect(line(of: [1], in: [1, 0, 0, 0, 0, 0, 1], sight: 150...350) == 1)
        // Under it, the first.
        #expect(line(of: [1], in: [1, 0, 0, 0, 0, 0, 1], sight: 350...550) == 12)
        #expect(line(of: [1], in: [1, 1, 0, 0, 0], sight: 200...400) == 3)
    }

    /// A few points at the edge can't be read.
    @Test func aSliverIsNotInSight() {
        #expect(line(of: [1], in: [1, 0, 0, 0], sight: 90...390) == 1)
        #expect(line(of: [1], in: [1, 0, 0, 0], sight: 76...376) == nil)
        #expect(line(of: [1], in: [0, 0, 0, 1], sight: 10...310) == 6)
    }

    @Test func everyVoiceOfAPersonCounts() {
        #expect(line(of: [1, 2], in: [1, 0, 0, 0, 2], sight: 250...380) == 8)
        #expect(line(of: [1, 2], in: [1, 0, 2, 0, 0], sight: 100...400) == nil)
    }

    @Test func someoneWithoutLinesMovesNothing() {
        #expect(line(of: [3], in: [0, 1], sight: 0...100) == nil)
    }
}
