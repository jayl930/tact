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
/// often hears another language in a short "네", never in longer speech: the long chunks go first, and the
/// short ones follow in the language those turn out to be in. A long chunk stays as it was heard, so
/// a meeting can mix languages.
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

    /// Transcribes each chunk once; only in a track that is too short on speech to tell its language, the
    /// short ones twice. The result's language is as in `Transcription`.
    public static func transcribe(
        _ chunks: [ClosedRange<Double>],
        in choice: LanguageChoice,
        run: (Pass) throws -> ChunkOutput
    ) rethrows -> (output: ChunkOutput, language: String?) {
        guard choice.code == SpokenLanguage.auto else {
            return (try run(Pass(chunks: chunks, language: choice.code, share: 0...1)), choice.code)
        }
        let long = chunks.filter { isClear(seconds($0)) }
        let short = chunks.filter { !isClear(seconds($0)) }
        let longShare = share(of: long, in: chunks)
        var output = ChunkOutput()
        if !long.isEmpty {
            output = try run(Pass(chunks: long, language: SpokenLanguage.auto, share: 0...longShare))
        }
        guard !short.isEmpty else {
            return (output, SpokenLanguage.told(by: output.text) ?? SpokenLanguage.auto)
        }
        if let told = SpokenLanguage.told(by: output.text) {
            let rest = try run(Pass(chunks: short, language: told, share: longShare...1))
            return (output.merged(with: rest), told)
        }
        // Too little in the long ones: all of it may tell.
        let half = (longShare + 1) / 2
        let heard = output.merged(with: try run(Pass(chunks: short, language: SpokenLanguage.auto, share: longShare...half)))
        let told = SpokenLanguage.told(by: heard.text)
        guard let language = told ?? choice.ifUnclear, language != SpokenLanguage.auto else {
            return (heard, told)
        }
        let rest = try run(Pass(chunks: short, language: language, share: half...1))
        return (output.merged(with: rest), told)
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
