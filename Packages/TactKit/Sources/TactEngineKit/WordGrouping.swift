import Foundation

/// A transcribed word with its time in seconds.
public struct TimedWord: Sendable, Equatable {
    public var text: String
    public var start: Double
    public var end: Double
    /// The chunk the word was transcribed in. Utterances never cross chunks.
    public var chunk: Int

    public init(text: String, start: Double, end: Double, chunk: Int = 0) {
        self.text = text
        self.start = start
        self.end = end
        self.chunk = chunk
    }
}

/// Groups words into sentence-sized utterances, so speaker turns can be matched line by line.
public enum WordGrouping {
    /// A new utterance starts after a word that ends a sentence, after a pause of `pause` seconds,
    /// at a new chunk, or once an utterance is `maxLength` seconds long.
    public static func utterances(
        _ words: [TimedWord],
        joiner: String = " ",
        pause: Double = 1.0,
        maxLength: Double = 30
    ) -> [Utterance] {
        var result: [Utterance] = []
        var current: [TimedWord] = []

        func flush() {
            guard let first = current.first, let last = current.last else {
                return
            }
            let text = current.map(\.text).joined(separator: joiner).trimmingCharacters(in: .whitespaces)
            if !text.isEmpty {
                result.append(Utterance(
                    start: first.start,
                    end: last.end,
                    text: text,
                    wordStarts: current.map { ($0.start * 100).rounded() / 100 }
                ))
            }
            current = []
        }

        for (i, word) in words.enumerated() {
            if let first = current.first, word.end - first.start > maxLength {
                flush()
            }
            current.append(word)
            let next = i + 1 < words.count ? words[i + 1] : nil
            let endsSentence = word.text.last.map { ".?!…。？！".contains($0) } ?? false
            let gap = next.map { $0.start - word.end } ?? 0
            if endsSentence || gap >= pause || next.map({ $0.chunk != word.chunk }) ?? false {
                flush()
            }
        }
        flush()
        return result
    }
}
