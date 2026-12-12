import Testing
@testable import TactEngineKit

struct WordGroupingTests {
    private func w(_ text: String, _ start: Double, _ end: Double) -> TimedWord {
        TimedWord(text: text, start: start, end: end)
    }

    @Test func splitsAtSentenceEnds() {
        let lines = WordGrouping.utterances([w("Hello", 0, 0.4), w("there.", 0.4, 0.8), w("Next?", 0.9, 1.2), w("Yes", 1.3, 1.5)])
        #expect(lines == [
            Utterance(start: 0, end: 0.8, text: "Hello there.", wordStarts: [0, 0.4]),
            Utterance(start: 0.9, end: 1.2, text: "Next?", wordStarts: [0.9]),
            Utterance(start: 1.3, end: 1.5, text: "Yes", wordStarts: [1.3]),
        ])
    }

    @Test func splitsAtLongPauses() {
        let lines = WordGrouping.utterances([w("a", 0, 0.5), w("b", 0.6, 1), w("c", 2.5, 3)])
        #expect(lines.map(\.text) == ["a b", "c"])
    }

    @Test func capsLength() {
        let words = (0..<40).map { w("x", Double($0), Double($0) + 0.9) }
        let lines = WordGrouping.utterances(words, maxLength: 10)
        #expect(lines.allSatisfy { $0.end - $0.start <= 10 })
        #expect(lines.map { $0.text.split(separator: " ").count }.reduce(0, +) == 40)
    }

    @Test func joinsWithoutSpacesWhenAsked() {
        let lines = WordGrouping.utterances([w("今日", 0, 0.5), w("は。", 0.5, 0.8)], joiner: "")
        #expect(lines.map(\.text) == ["今日は。"])
    }

    @Test func emptyInput() {
        #expect(WordGrouping.utterances([]).isEmpty)
    }

    @Test func neverCrossesAChunk() {
        let words = [
            TimedWord(text: "네", start: 0, end: 0.3, chunk: 0),
            TimedWord(text: "맞아요", start: 0.4, end: 0.8, chunk: 1),
            TimedWord(text: "그렇죠", start: 0.9, end: 1.2, chunk: 1),
        ]
        let lines = WordGrouping.utterances(words)
        #expect(lines.map(\.text) == ["네", "맞아요 그렇죠"])
    }
}
