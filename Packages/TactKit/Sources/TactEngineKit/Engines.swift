import Foundation

/// 16 kHz mono float samples.
public struct AudioSamples: Sendable {
    public static let sampleRate: Double = 16_000

    public var samples: [Float]

    public init(samples: [Float]) {
        self.samples = samples
    }

    public var duration: Double { Double(samples.count) / Self.sampleRate }
}

public struct Utterance: Sendable, Equatable {
    public var start: Double
    public var end: Double
    public var text: String
    /// When each word of `text` starts, in seconds. Nil when the model gave no word times.
    public var wordStarts: [Double]?

    public init(start: Double, end: Double, text: String, wordStarts: [Double]? = nil) {
        self.start = start
        self.end = end
        self.text = text
        self.wordStarts = wordStarts
    }
}

public struct SpeakerTurn: Sendable, Equatable {
    public var start: Double
    public var end: Double
    /// Local speaker index within one diarization run.
    public var speaker: Int
    /// 0...1: how sure the diarizer is that this stretch is one clear voice. Low means noise or overlap.
    public var quality: Float

    public init(start: Double, end: Double, speaker: Int, quality: Float = 1) {
        self.start = start
        self.end = end
        self.speaker = speaker
        self.quality = quality
    }
}

public struct Diarization: Sendable, Equatable {
    public var turns: [SpeakerTurn]
    /// One embedding per local speaker index.
    public var embeddings: [Int: [Float]]

    public init(turns: [SpeakerTurn], embeddings: [Int: [Float]]) {
        self.turns = turns
        self.embeddings = embeddings
    }
}

public struct Transcription: Sendable, Equatable {
    public var utterances: [Utterance]
    /// The language it is in: the picked one, or for `SpokenLanguage.auto` what its longer speech tells. `auto`
    /// when it is in another than Tact offers or needs none, nil when it can be better with
    /// `LanguageChoice.ifUnclear`.
    public var language: String?
    /// When `language` is nil: what its short speech seems to be in, which is often wrong.
    public var guess: String?

    public init(utterances: [Utterance], language: String?, guess: String? = nil) {
        self.utterances = utterances
        self.language = language
        self.guess = guess
    }
}

/// Speech to text. The real implementation (transcribe2kr.cpp + Cohere Transcribe 2, VAD, loop guard)
/// is plugged in by the engine helper.
public protocol Transcriber: Sendable {
    var modelID: String { get }
    /// `turns`: speaker turns to cut the audio at, so no line mixes two speakers. Empty: the
    /// transcriber finds the speech itself. `hotwords`: names and terms to favour.
    func transcribe(
        _ audio: AudioSamples,
        language: LanguageChoice,
        turns: [SpeakerTurn],
        hotwords: [String],
        progress: @Sendable (Double) -> Void
    ) async throws -> Transcription
}

/// Who spoke when, plus one voice embedding per speaker.
public protocol Diarizer: Sendable {
    var embeddingModelID: String { get }
    func diarize(_ audio: AudioSamples, speakers: SpeakerBounds?, progress: @escaping @Sendable (Double) -> Void) async throws -> Diarization
    /// One voice embedding per span (seconds), in order: the same kind as `Diarization.embeddings`.
    func embed(_ audio: AudioSamples, spans: [TimeRange]) async throws -> [[Float]]
    /// Downloads and loads the models, so the first meeting needs no network.
    func install(progress: @escaping @Sendable (Double) -> Void) async throws
}

extension Diarizer {
    public func install(progress: @escaping @Sendable (Double) -> Void) async throws {
        progress(1)
    }
}

/// Gets the transcription model's Neural Engine part ready for its first use in this version of the helper.
public protocol EncoderPreparing: Sendable {
    func prepare(directory: String, progress: @escaping @Sendable (Double) -> Void) throws
}

public protocol AudioLoading: Sendable {
    func load(path: String) throws -> AudioSamples
}
