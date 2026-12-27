import Foundation
import Testing
@testable import TactEngineKit

/// Hears what each chunk says, the short ones in another language unless it is told which.
private final class FakeRuns {
    private(set) var passes: [LanguagePasses.Pass] = []
    /// By the start of the chunk: heard with "auto", and with any language set.
    let texts: [Double: (auto: String, set: String)]

    init(_ texts: [Double: (auto: String, set: String)]) {
        self.texts = texts
    }

    func run(_ pass: LanguagePasses.Pass) -> ChunkOutput {
        passes.append(pass)
        let segments = pass.chunks.map { chunk in
            let text = texts[chunk.lowerBound] ?? ("", "")
            return Utterance(start: chunk.lowerBound, end: chunk.upperBound, text: pass.language == "auto" ? text.auto : text.set)
        }
        let words = segments.enumerated().flatMap { index, segment in
            segment.text.split(separator: " ").enumerated().map { place, word in
                let start = segment.start + Double(place) / 10
                return TimedWord(text: String(word), start: start, end: start + 0.1, chunk: index)
            }
        }
        return ChunkOutput(words: words, segments: segments)
    }
}

@Suite struct LanguagePassesTests {
    private static let korean = "오늘 회의에서는 다음 분기 예산을 먼저 이야기하고 일정을 정하겠습니다."
    private static let english = "Let's go over the budget for the next quarter and then the schedule."

    @Test func aPickedLanguageIsOneRunOfAllChunks() {
        let chunks = [0.0...1.0, 2.0...9.0, 10.0...10.5]
        let fake = FakeRuns([0: ("ねえ。", "네."), 2: (Self.english, Self.english), 10: ("Ne", "네")])
        let made = LanguagePasses.transcribe(chunks, in: LanguageChoice("ko-KR"), run: fake.run)
        #expect(fake.passes == [LanguagePasses.Pass(chunks: chunks, language: "ko-KR", share: 0...1)])
        #expect(fake.passes.first?.progress(0.37) == 0.37)
        #expect(made.language == "ko-KR")
        #expect(made.output == FakeRuns(fake.texts).run(fake.passes[0]))
    }

    @Test func shortChunksGetTheLanguageOfTheLongOnes() {
        let chunks = [0.0...1.0, 2.0...8.0, 9.0...9.5, 10.0...16.0]
        // Someone says a sentence in English: it stays.
        let fake = FakeRuns([0: ("ねえ。", "네."), 2: (Self.korean, "?"), 9: ("Ne.", "네."), 10: (Self.english, "?")])
        let made = LanguagePasses.transcribe([chunks[0], chunks[1], chunks[2]], in: LanguageChoice("auto"), run: fake.run)
        #expect(made.language == "ko")
        #expect(fake.passes.map(\.language) == ["auto", "ko"])
        #expect(fake.passes.map(\.chunks) == [[chunks[1]], [chunks[0], chunks[2]]])
        #expect(made.output.utterances(joiner: " ").map(\.text) == ["네.", Self.korean, "네."])

        let mixed = LanguagePasses.transcribe([chunks[0], chunks[1], chunks[3]], in: LanguageChoice("auto"), run: fake.run)
        #expect(mixed.output.segments.contains { $0.text == Self.english })
        #expect(mixed.output.segments.allSatisfy { $0.text != "?" })
    }

    @Test func withoutLongChunksTheTextIsAGuess() {
        let chunks = [0.0...1.0, 3.0...4.0]
        let fake = FakeRuns([0: ("ねえ。", "네."), 3: ("맞아요.", "맞아요.")])
        let heard = LanguagePasses.transcribe(chunks, in: LanguageChoice("auto"), run: fake.run)
        #expect(fake.passes.map(\.language) == ["auto"])
        #expect(heard.language == nil)
        #expect(heard.guess == "ko")
    }

    /// Enough letters for English, all of them made up.
    @Test func manyWrongNodsAreOnlyAGuess() {
        let chunks = (0..<10).map { Double($0) * 5...Double($0) * 5 + 0.5 }
        let fake = FakeRuns(Dictionary(uniqueKeysWithValues: chunks.map { ($0.lowerBound, ("Ne.", "네.")) }))
        let heard = LanguagePasses.transcribe(chunks, in: LanguageChoice("auto"), run: fake.run)
        #expect(heard.language == nil)
        #expect(heard.guess == "en")
        let settled = LanguagePasses.transcribe(chunks, in: LanguageChoice("auto", ifUnclear: "ko"), run: fake.run)
        #expect(settled.output.segments.allSatisfy { $0.text == "네." })
    }

    @Test func tooLittleTextTakesTheGuess() {
        let chunks = [0.0...1.0, 3.0...6.0]
        let fake = FakeRuns([0: ("ねえ。", "네."), 3: ("OK.", "?")])
        let unclear = LanguagePasses.transcribe(chunks, in: LanguageChoice("auto"), run: fake.run)
        #expect(unclear.language == nil)
        #expect(unclear.guess == nil)
        #expect(unclear.output.segments.map(\.text) == ["ねえ。", "OK."])
        // The long one stays as it was heard here too.
        let guessed = LanguagePasses.transcribe(chunks, in: LanguageChoice("auto", ifUnclear: "ko"), run: fake.run)
        #expect(guessed.output.segments.map(\.text) == ["네.", "OK."])
    }

    @Test func onlyLongChunksAreHeardOnce() {
        let fake = FakeRuns([0: (Self.english, "?")])
        let made = LanguagePasses.transcribe([0.0...6.0], in: LanguageChoice("auto", ifUnclear: "ko"), run: fake.run)
        #expect(made.language == "en")
        #expect(fake.passes.map(\.share) == [0...1])
    }

    @Test func progressOnlyGoesUp() {
        let chunks = [0.0...1.0, 2.0...5.0, 6.0...7.0]
        for long in [Self.korean, "OK.", "ねえ、ねえ。"] {
            let fake = FakeRuns([0: ("ねえ。", "네."), 2: (long, "네, 네."), 6: ("Ne.", "네.")])
            _ = LanguagePasses.transcribe(chunks, in: LanguageChoice("auto", ifUnclear: "ko"), run: fake.run)
            let seen = fake.passes.flatMap { pass in [0, 0.5, 1].map(pass.progress) }
            #expect(seen == seen.sorted())
            #expect(seen.first == 0)
            #expect(seen.last == 1)
        }
    }

    /// Said closely, they are one chunk that is long enough to count as clear.
    @Test func severalShortAnswersInOneChunkAreTriedInKorean() {
        let chunks = [0.0...4.0, 5.0...5.5, 8.0...14.0, 15.0...19.0]
        let fake = FakeRuns([
            0: ("ねえ、まんねよ、ねえ。", "네, 맞아요, 네."), 5: ("ねえ。", "네."), 8: (Self.korean, "?"), 15: ("待んねよ。OK.", "맞네요. OK."),
        ])
        let heard = LanguagePasses.transcribe(chunks, in: LanguageChoice("auto"), run: fake.run)
        #expect(fake.passes.map(\.language) == ["auto", "ko", "ko"])
        #expect(fake.passes.map(\.chunks) == [[chunks[0], chunks[2], chunks[3]], [chunks[0], chunks[3]], [chunks[1]]])
        #expect(heard.language == "ko")
        #expect(heard.output.segments.map(\.text) == ["네, 맞아요, 네.", "네.", Self.korean, "맞네요. OK."])
        #expect(heard.output.words.map(\.text).joined(separator: " ") == heard.output.segments.map(\.text).joined(separator: " "))

        // Nothing else was said: they tell the language of the short one.
        let alone = LanguagePasses.transcribe(Array(chunks[0...1]), in: LanguageChoice("auto"), run: fake.run)
        #expect(alone.language == "ko")
        #expect(alone.output.segments.map(\.text) == ["네, 맞아요, 네.", "네."])
    }

    /// It comes out in Japanese again, but for a few words.
    @Test func japaneseStaysAsItWasHeard() {
        let chunks = [0.0...6.0, 7.0...10.0, 11.0...11.5]
        let japanese = "来週の会議は水曜日の午後三時から始めたいと思います。"
        let fake = FakeRuns([0: (japanese, japanese + "?"), 7: ("はい、いいですね。", "하이, 이리스네."), 11: ("はい。", "하이.")])
        let heard = LanguagePasses.transcribe(chunks, in: LanguageChoice("auto"), run: fake.run)
        #expect(heard.output.segments.map(\.text) == [japanese, "はい、いいですね。", "はい。"])
        #expect(heard.language == "auto")
    }

    @Test func aRunThatStopsStopsAll() {
        #expect(throws: CancellationError.self) {
            try LanguagePasses.transcribe([0.0...1.0, 2.0...9.0], in: LanguageChoice("auto")) { _ in throw CancellationError() }
        }
    }

    /// The engine splits a chunk now and then, so words are matched to what it made, not to what it was given.
    @Test func mergingKeepsWordsWithTheirSegment() {
        let long = ChunkOutput(
            words: [TimedWord(text: "a", start: 2, end: 3, chunk: 0), TimedWord(text: "b", start: 5, end: 6, chunk: 1)],
            segments: [Utterance(start: 2, end: 4, text: "a"), Utterance(start: 4, end: 7, text: "b")]
        )
        let short = ChunkOutput(
            words: [TimedWord(text: "c", start: 8, end: 8.2, chunk: 2), TimedWord(text: "d", start: 8.2, end: 8.4, chunk: 2)],
            segments: [
                Utterance(start: 0, end: 1, text: ""), Utterance(start: 4, end: 4, text: ""), Utterance(start: 8, end: 9, text: "c d"),
            ]
        )
        let merged = long.merged(with: short)
        #expect(merged.segments.map(\.start) == [0, 2, 4, 4, 8])
        #expect(merged.words.map(\.text) == ["a", "b", "c", "d"])
        #expect(merged.words.map(\.chunk) == [1, 2, 4, 4])
        #expect(merged.utterances(joiner: " ").map(\.text) == ["a", "b", "c d"])
    }

    @Test func withoutWordTimesEachChunkIsALine() {
        let output = ChunkOutput(segments: [Utterance(start: 0, end: 1, text: ""), Utterance(start: 2, end: 3, text: "a")])
        #expect(output.utterances(joiner: " ") == [Utterance(start: 2, end: 3, text: "a")])
    }
}

/// A track is told apart by its file: "talk" says its language, "nods" only when it is given one, and
/// "many nods" sound like English, "answers" like Korean.
private struct TwoTracks: Transcriber, AudioLoading {
    let modelID = "fake"

    func load(path: String) throws -> AudioSamples {
        let counts = ["talk": 160_000, "korean talk": 176_000, "many nods": 32_000, "answers": 48_000]
        return AudioSamples(samples: [Float](repeating: 0, count: counts[path] ?? 16_000))
    }

    func transcribe(
        _ audio: AudioSamples, language: LanguageChoice, turns: [SpeakerTurn], hotwords: [String], progress: @Sendable (Double) -> Void
    ) async throws -> Transcription {
        if audio.duration > 5 {
            return Transcription(utterances: [Utterance(start: 1, end: 9, text: "talk")], language: audio.duration > 10.5 ? "ko" : "en")
        }
        return Transcription(
            utterances: [Utterance(start: 0, end: 1, text: "nod \(language.ifUnclear ?? "?")")],
            language: language.code == SpokenLanguage.auto ? nil : language.code,
            guess: audio.duration > 2.5 ? "ko" : audio.duration > 1.5 ? "en" : nil
        )
    }
}

@Suite struct UnclearTrackTests {
    private func texts(_ paths: [String], language: String = "auto", fallback: String? = "ko") async throws -> [String] {
        let pipeline = EnginePipeline(transcriber: TwoTracks(), diarizer: FailingDiarizer(), loader: TwoTracks())
        let tracks = zip(TrackKind.allCases, paths).map { Track(kind: $0, path: $1) }
        let job = MeetingJob(tracks: tracks, language: language, fallbackLanguage: fallback, modelID: "m", modelDirectory: "/m")
        return try await pipeline.run(job) { _ in }.segments.map(\.text)
    }

    @Test func theOtherTrackTellsTheLanguage() async throws {
        #expect(try await texts(["nods", "talk"]) == ["nod en", "talk"])
        #expect(try await texts(["talk", "nods"]) == ["nod en", "talk"])
    }

    @Test func aClearTrackBeatsAGuess() async throws {
        #expect(try await texts(["many nods", "korean talk"]) == ["nod ko", "talk"])
        #expect(try await texts(["many nods"]) == ["nod en"])
        #expect(try await texts(["many nods", "nods"]).sorted() == ["nod en", "nod ko"])
    }

    /// Short Korean answers in an English call stay Korean, and tell it when neither track is clear.
    @Test func koreanIsNeverHeardByMistake() async throws {
        #expect(try await texts(["answers", "talk"], fallback: "en") == ["nod ko", "talk"])
        // The same words on both tracks are an echo, and shown once.
        #expect(try await texts(["many nods", "answers"], fallback: "en") == ["nod ko"])
    }

    @Test func aloneItTakesTheAppsLanguage() async throws {
        #expect(try await texts(["nods"]) == ["nod ko"])
        #expect(try await texts(["nods"], fallback: nil) == ["nod ?"])
    }

    @Test func aPickedLanguageIsNotAskedAgain() async throws {
        #expect(try await texts(["nods"], language: "en") == ["nod ?"])
    }
}
