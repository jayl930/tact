import Foundation

/// What the engine made of some chunks.
public struct ChunkOutput: Sendable, Equatable {
    /// `TimedWord.chunk` is an index into `segments`.
    public var words: [TimedWord]
    /// The text of each chunk, also of one without any. The engine makes more than one of a chunk that is
    /// too long or that it had to repair.
    public var segments: [Utterance]

    public init(words: [TimedWord] = [], segments: [Utterance] = []) {
        self.words = words
        self.segments = segments
    }

    public var text: String { segments.map(\.text).joined(separator: "\n") }

    /// Both in the order they were said.
    public func merged(with other: ChunkOutput) -> ChunkOutput {
        let all = segments + other.segments
        let order = all.indices.sorted { (all[$0].start, $0) < (all[$1].start, $1) }
        var places = [Int](repeating: 0, count: all.count)
        for (place, index) in order.enumerated() {
            places[index] = place
        }
        var wordsByPlace = [[TimedWord]](repeating: [], count: all.count)
        func put(_ words: [TimedWord], offset: Int) {
            for var word in words {
                word.chunk = places[word.chunk + offset]
                wordsByPlace[word.chunk].append(word)
            }
        }
        put(words, offset: 0)
        put(other.words, offset: segments.count)
        return ChunkOutput(words: wordsByPlace.flatMap { $0 }, segments: order.map { all[$0] })
    }

    /// What the engine made of one chunk.
    fileprivate func text(in chunk: ClosedRange<Double>) -> String {
        filter { chunk.contains($0.middle) }.text
    }

    private func filter(_ isIncluded: (Utterance) -> Bool) -> ChunkOutput {
        let kept = segments.indices.filter { isIncluded(segments[$0]) }
        let places = Dictionary(uniqueKeysWithValues: kept.enumerated().map { ($1, $0) })
        let words = words.compactMap { word -> TimedWord? in
            guard let place = places[word.chunk] else {
                return nil
            }
            var word = word
            word.chunk = place
            return word
        }
        return ChunkOutput(words: words, segments: kept.map { segments[$0] })
    }

    /// Takes the chunks that turned out to be Korean from `again`, a run of the `strange` ones in Korean.
    fileprivate func settled(by again: ChunkOutput, for strange: [ClosedRange<Double>]) -> ChunkOutput {
        var speech = StrangeSpeech()
        let korean = strange.filter { speech.add(again: again.text(in: $0), seconds: $0.upperBound - $0.lowerBound) }
        guard speech.isMostlyKorean else {
            return self
        }
        func isKorean(_ segment: Utterance) -> Bool { korean.contains { $0.contains(segment.middle) } }
        return filter { !isKorean($0) }.merged(with: again.filter(isKorean))
    }

    /// The lines of the transcript.
    public func utterances(joiner: String) -> [Utterance] {
        guard words.isEmpty else {
            return WordGrouping.utterances(words, joiner: joiner)
        }
        // No word times: one utterance per chunk.
        return segments.filter { !$0.text.isEmpty }
    }
}

/// The runs of the engine that transcribe a track. A picked language takes one. In Automatic the engine
/// often hears another language in a short "네", never in a longer sentence: the long chunks go first, and
/// the short ones follow in the language those turn out to be in. A long chunk stays as it was heard, so
/// a meeting can mix languages. Only one of several short answers ("네, 맞아요, 네") can come out in Japanese
/// or Chinese and is tried in Korean.
public enum LanguagePasses {
    /// Speech longer than this, in seconds, is heard in the right language.
    public static let clearSeconds = 2.5

    public struct Pass: Sendable, Equatable {
        public var chunks: [ClosedRange<Double>]
        public var language: String
        /// Its share of the progress of all passes.
        public var share: ClosedRange<Double>

        /// The progress of all passes when this one is at `fraction`.
        public func progress(_ fraction: Double) -> Double {
            share.lowerBound + (share.upperBound - share.lowerBound) * fraction
        }
    }

    /// What came out, with the languages as in `Transcription`.
    public struct Heard: Sendable, Equatable {
        public var output: ChunkOutput
        public var language: String?
        public var guess: String?
    }

    /// Transcribes each chunk once.
    public static func transcribe(
        _ chunks: [ClosedRange<Double>],
        in choice: LanguageChoice,
        run: (Pass) throws -> ChunkOutput
    ) rethrows -> Heard {
        guard choice.code == SpokenLanguage.auto else {
            return Heard(output: try run(Pass(chunks: chunks, language: choice.code, share: 0...1)), language: choice.code)
        }
        let long = chunks.filter { isClear(seconds($0)) }
        let short = chunks.filter { !isClear(seconds($0)) }
        let longShare = share(of: long, in: chunks)
        var output = ChunkOutput()
        if !long.isEmpty {
            output = try run(Pass(chunks: long, language: SpokenLanguage.auto, share: 0...longShare))
            let strange = long.filter { StrangeSpeech.isStrange(output.text(in: $0)) }
            if !strange.isEmpty {
                let again = try run(Pass(chunks: strange, language: StrangeSpeech.korean, share: longShare...longShare))
                output = output.settled(by: again, for: strange)
            }
        }
        guard !short.isEmpty else {
            return Heard(output: output, language: SpokenLanguage.told(by: output.text) ?? SpokenLanguage.auto)
        }
        let told = SpokenLanguage.told(by: output.text)
        let language = told ?? choice.ifUnclear ?? SpokenLanguage.auto
        output = output.merged(with: try run(Pass(chunks: short, language: language, share: longShare...1)))
        guard told == nil, choice.ifUnclear == nil else {
            return Heard(output: output, language: told)
        }
        // Ten times "네" heard as "Ne." reads as English: short chunks make a guess, no more.
        let guess = SpokenLanguage.told(by: output.text)
        return Heard(output: output, guess: guess == SpokenLanguage.auto ? nil : guess)
    }

    static func isClear(_ seconds: Double) -> Bool { seconds > clearSeconds }

    private static func seconds(_ chunk: ClosedRange<Double>) -> Double { chunk.upperBound - chunk.lowerBound }

    private static func share(of part: [ClosedRange<Double>], in all: [ClosedRange<Double>]) -> Double {
        guard part.count < all.count else {
            return 1
        }
        let total = all.reduce(0) { $0 + seconds($1) }
        return total > 0 ? min(1, part.reduce(0) { $0 + seconds($1) } / total) : 0
    }
}

/// What came out in Japanese or Chinese in Automatic, and was tried again in Korean. Told that it is Korean,
/// the engine writes Korean answers in Korean, and Japanese or Chinese nearly always still as that. A few
/// words of those come out in Korean letters too, so what most of the speech turned out to be decides.
struct StrangeSpeech {
    /// The language to try. English doesn't come out strange.
    static let korean = "ko"

    /// In seconds.
    private var isKorean = 0.0
    private var isOther = 0.0

    var isMostlyKorean: Bool { isKorean > isOther }

    /// Has Japanese or Chinese letters.
    static func isStrange(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) || (0x3400...0x9FFF).contains($0.value) }
    }

    /// Takes in what the second try made of some speech. True if that is Korean.
    mutating func add(again: String, seconds: Double) -> Bool {
        guard !Self.isStrange(again), again.unicodeScalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) }) else {
            isOther += seconds
            return false
        }
        isKorean += seconds
        return true
    }
}

extension Utterance {
    fileprivate var middle: Double { (start + end) / 2 }
}
