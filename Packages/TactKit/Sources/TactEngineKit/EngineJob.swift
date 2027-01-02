import Foundation

/// Work sent to the engine helper. The helper is stateless: everything it needs is in the job.
public enum EngineJob: Codable, Sendable, Equatable {
    case transcribeMeeting(MeetingJob)
    /// Voice learning: split an imported clip by speaker and return embeddings.
    case diarizeClip(ClipJob)
    /// Download and compile the speaker models (first launch). The job is its id.
    case installSpeakerModels(UUID)
    /// Voice learning: one voice embedding from the parts of a file the user kept.
    case embedParts(PartsJob)
    /// Have macOS prepare the Neural Engine models, which takes about a minute, before a meeting needs them.
    case prepareEncoder(EncoderJob)

    public var id: UUID {
        switch self {
        case .transcribeMeeting(let job): job.id
        case .diarizeClip(let job): job.id
        case .installSpeakerModels(let id): id
        case .embedParts(let job): job.id
        case .prepareEncoder(let job): job.id
        }
    }
}

public enum EngineResult: Codable, Sendable, Equatable {
    case meeting(MeetingResult)
    case clip(ClipResult)
    case installed
    case voice(VoiceEmbedding)
}

public enum TrackKind: String, Codable, Sendable, CaseIterable {
    /// The Mac's microphone: the room, or the user on a call.
    case mic
    /// Everything the Mac plays: remote people on a call.
    case system
}

/// How many speakers a track can have. Nil leaves that end open.
public struct SpeakerBounds: Codable, Sendable, Equatable {
    public var least: Int?
    public var most: Int?

    public init(least: Int? = nil, most: Int? = nil) {
        self.least = least
        self.most = most
    }
}

/// One recorded track. All tracks of a meeting start at the same instant (the writer pads with silence),
/// so no offsets are needed.
public struct Track: Codable, Sendable, Equatable {
    public var kind: TrackKind
    public var path: String
    /// Nil: the voices alone tell how many there are.
    public var speakers: SpeakerBounds?

    public init(kind: TrackKind, path: String, speakers: SpeakerBounds? = nil) {
        self.kind = kind
        self.path = path
        self.speakers = speakers
    }
}

public struct Voiceprint: Codable, Sendable, Equatable {
    public var personID: UUID
    public var embedding: [Float]
    /// Embeddings from different diarizer models are not comparable.
    public var embeddingModelID: String

    public init(personID: UUID, embedding: [Float], embeddingModelID: String) {
        self.personID = personID
        self.embedding = embedding
        self.embeddingModelID = embeddingModelID
    }
}

public struct MeetingJob: Codable, Sendable, Equatable {
    public var id: UUID
    public var tracks: [Track]
    /// BCP-47 code, e.g. "ko", "en", or `SpokenLanguage.auto`.
    public var language: String
    /// With `auto`: the language of short parts when nothing in the meeting tells it.
    public var fallbackLanguage: String?
    public var modelID: String
    public var modelDirectory: String
    /// The model's encoder for the Neural Engine, once macOS has prepared it. Nil runs all of it on the GPU.
    public var encoderDirectory: String?
    public var voiceprints: [Voiceprint]
    /// People expected in the meeting. Empty means match against everyone in `voiceprints`.
    public var expectedPeople: [UUID]
    /// Names and terms the transcriber should favour (the attendees' names). Only the 2B model uses them.
    public var hotwords: [String]

    public init(
        id: UUID = UUID(),
        tracks: [Track],
        language: String,
        fallbackLanguage: String? = nil,
        modelID: String,
        modelDirectory: String,
        encoderDirectory: String? = nil,
        voiceprints: [Voiceprint] = [],
        expectedPeople: [UUID] = [],
        hotwords: [String] = []
    ) {
        self.id = id
        self.tracks = tracks
        self.language = language
        self.fallbackLanguage = fallbackLanguage
        self.modelID = modelID
        self.modelDirectory = modelDirectory
        self.encoderDirectory = encoderDirectory
        self.voiceprints = voiceprints
        self.expectedPeople = expectedPeople
        self.hotwords = hotwords
    }
}

public struct Segment: Codable, Sendable, Hashable {
    public var start: Double
    public var end: Double
    public var text: String
    /// Index into `MeetingResult.speakers`.
    public var speaker: Int
    public var track: TrackKind
    /// The diarizer's confidence in this line's turn (0...1). Nil in transcripts made before it was kept.
    public var quality: Float?
    /// When each word of `text` starts, for following along during playback. Nil in transcripts made
    /// before it was kept; ignored when the count no longer matches the text.
    public var wordStarts: [Double]?

    public init(
        start: Double,
        end: Double,
        text: String,
        speaker: Int,
        track: TrackKind,
        quality: Float? = nil,
        wordStarts: [Double]? = nil
    ) {
        self.start = start
        self.end = end
        self.text = text
        self.speaker = speaker
        self.track = track
        self.quality = quality
        self.wordStarts = wordStarts
    }
}

public struct Speaker: Codable, Sendable, Hashable {
    public var index: Int
    /// Set when the voice matched a known person.
    public var personID: UUID?
    /// "Speaker N" number for unknown voices, fixed at transcription time so relabeling never renumbers.
    public var unknownNumber: Int?
    public var embedding: [Float]
    public var talkTime: Double
    /// True once the user said who this is, so transcribing again keeps it.
    public var named: Bool?
    /// Set when this voice speaks too little at a time to be told well: its print made from all its lines
    /// together, or empty when they are too short even for that.
    public var shortVoice: [Float]?
    /// The index of the speaker this voice was found to be, though it was heard as another one.
    public var joined: Int?

    public init(index: Int, personID: UUID?, unknownNumber: Int?, embedding: [Float], talkTime: Double) {
        self.index = index
        self.personID = personID
        self.unknownNumber = unknownNumber
        self.embedding = embedding
        self.talkTime = talkTime
    }
}

public struct MeetingResult: Codable, Sendable, Hashable {
    public var segments: [Segment]
    public var speakers: [Speaker]
    public var modelID: String
    public var embeddingModelID: String
    /// True once the user corrected the text, so transcribing again can ask first.
    public var edited: Bool?
    /// True when the voices couldn't be told apart, so everything is under one speaker per track.
    public var speakersFailed: Bool?
    /// Set when one of several tracks couldn't be read, so that side of the conversation isn't in here.
    public var missingTrack: TrackKind?

    public init(segments: [Segment], speakers: [Speaker], modelID: String, embeddingModelID: String) {
        self.segments = segments
        self.speakers = speakers
        self.modelID = modelID
        self.embeddingModelID = embeddingModelID
    }
}

public struct EncoderJob: Codable, Sendable, Equatable {
    public var id: UUID
    public var directory: String

    public init(id: UUID = UUID(), directory: String) {
        self.id = id
        self.directory = directory
    }
}

public struct ClipJob: Codable, Sendable, Equatable {
    public var id: UUID
    public var path: String

    public init(id: UUID = UUID(), path: String) {
        self.id = id
        self.path = path
    }
}

public struct TimeRange: Codable, Sendable, Equatable, Hashable {
    public var start: Double
    public var end: Double
    /// The diarizer's confidence that this is one clear voice (0...1), when known.
    public var quality: Float?

    public init(start: Double, end: Double, quality: Float? = nil) {
        self.start = start
        self.end = end
        self.quality = quality
    }

    public var duration: Double { max(0, end - start) }
}

public struct ClipSpeaker: Codable, Sendable, Equatable {
    public var index: Int
    public var turns: [TimeRange]
    public var embedding: [Float]

    public init(index: Int, turns: [TimeRange], embedding: [Float]) {
        self.index = index
        self.turns = turns
        self.embedding = embedding
    }

    public var talkTime: Double { turns.reduce(0) { $0 + $1.duration } }
}

/// The parts of one audio file to learn a voice from.
public struct PartsJob: Codable, Sendable, Equatable {
    public var id: UUID
    public var path: String
    public var parts: [TimeRange]

    public init(id: UUID = UUID(), path: String, parts: [TimeRange]) {
        self.id = id
        self.path = path
        self.parts = parts
    }
}

public struct VoiceEmbedding: Codable, Sendable, Equatable {
    public var embedding: [Float]
    public var embeddingModelID: String
    /// Seconds of speech it was made from.
    public var seconds: Double

    public init(embedding: [Float], embeddingModelID: String, seconds: Double) {
        self.embedding = embedding
        self.embeddingModelID = embeddingModelID
        self.seconds = seconds
    }
}

public struct ClipResult: Codable, Sendable, Equatable {
    public var speakers: [ClipSpeaker]
    public var embeddingModelID: String

    public init(speakers: [ClipSpeaker], embeddingModelID: String) {
        self.speakers = speakers
        self.embeddingModelID = embeddingModelID
    }
}

public struct EngineProgress: Sendable, Equatable {
    public enum Stage: String, Sendable, Codable {
        case loading
        case transcribing
        case findingSpeakers
        case downloading
    }

    public var stage: Stage
    /// 0...1 across the whole job.
    public var fraction: Double

    public init(stage: Stage, fraction: Double) {
        self.stage = stage
        self.fraction = fraction
    }
}

public enum EngineError: Error, Sendable, Equatable, LocalizedError {
    case crashed
    case cancelled
    /// The audio can't be decoded. Retrying won't help.
    case unreadableAudio
    /// The parts a voice is to be learned from hold no speech, or too little to tell the voice.
    case noSpeech
    case unclearVoice
    /// Another try may go better: the cause isn't known, or it can be gone by then.
    case failed(String)
    /// The same job fails the same way every time.
    case permanent(String)

    /// What the helper replies instead of a result for errors the app handles specially.
    public static let cancelledReply = "cancelled"
    public static let unreadableReply = "unreadable"
    /// Comes before the words of a `permanent` failure.
    private static let permanentMark = "permanent:"

    /// What the helper's reply says went wrong. Any other error arrives as its description.
    public init(reply: String?) {
        let known: [Self] = [.noSpeech, .unclearVoice]
        self = switch reply {
        case Self.cancelledReply: .cancelled
        case Self.unreadableReply: .unreadableAudio
        case let reply? where reply.hasPrefix(Self.permanentMark):
            .permanent(String(reply.dropFirst(Self.permanentMark.count)))
        default: known.first { $0.errorDescription == reply } ?? .failed(reply ?? "The transcription engine returned no result.")
        }
    }

    /// What the helper replies for an error, for `init(reply:)` to read.
    public static func reply(to error: any Error) -> String {
        switch error as? Self {
        case .cancelled: cancelledReply
        case .unreadableAudio: unreadableReply
        case .permanent(let message): permanentMark + message
        case .crashed, .noSpeech, .unclearVoice, .failed, nil: error.localizedDescription
        }
    }

    /// Another try would fail the same way: it is about the job itself, or what its audio holds.
    public var isFinal: Bool {
        switch self {
        case .unreadableAudio, .noSpeech, .unclearVoice, .permanent: true
        case .crashed, .cancelled, .failed: false
        }
    }

    public var errorDescription: String? {
        switch self {
        case .crashed: "The transcription engine stopped unexpectedly."
        case .cancelled: "Cancelled."
        case .unreadableAudio: "Tact can't read audio from this file."
        case .noSpeech: "No speech in the selected segments."
        case .unclearVoice: "Couldn't learn a voice from the selected segments."
        case .failed(let message), .permanent(let message): message
        }
    }
}
