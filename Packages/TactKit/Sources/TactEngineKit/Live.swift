import Foundation

/// Live text while recording: the helper cuts what it hears into pieces at the pauses and transcribes each
/// once. Nothing of it is saved; the transcript is made from the files afterwards, as always.
/// Voice typing is such a session too, of the microphone alone.
public struct LiveJob: Codable, Sendable, Equatable {
    public enum Purpose: String, Codable, Sendable {
        /// The text of a recording, line by line as it is said. A line may be missing.
        case captions
        /// Words that go in at the cursor: all of them at once when it is over, or an error.
        case typing
    }

    public var id: UUID
    public var language: String
    public var modelDirectory: String
    public var encoderDirectory: String?
    public var hotwords: [String]
    /// The voices to tell people by. None: the speakers are only told apart.
    public var voiceprints: [Voiceprint]
    /// People expected in the meeting. Empty means match against everyone in `voiceprints`.
    public var expectedPeople: [UUID]
    /// Only the user is heard by the microphone, so its voices aren't told apart.
    public var micIsMe: Bool
    public var purpose: Purpose

    public init(
        id: UUID = UUID(),
        language: String,
        modelDirectory: String,
        encoderDirectory: String? = nil,
        hotwords: [String] = [],
        voiceprints: [Voiceprint] = [],
        expectedPeople: [UUID] = [],
        micIsMe: Bool = false,
        purpose: Purpose = .captions
    ) {
        self.id = id
        self.language = language
        self.modelDirectory = modelDirectory
        self.encoderDirectory = encoderDirectory
        self.hotwords = hotwords
        self.voiceprints = voiceprints
        self.expectedPeople = expectedPeople
        self.micIsMe = micIsMe
        self.purpose = purpose
    }

    /// A job without what tells people apart is read as one that has none of it, and one that doesn't say
    /// what it is for as captions.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        language = try values.decode(String.self, forKey: .language)
        modelDirectory = try values.decode(String.self, forKey: .modelDirectory)
        encoderDirectory = try values.decodeIfPresent(String.self, forKey: .encoderDirectory)
        hotwords = try values.decode([String].self, forKey: .hotwords)
        voiceprints = try values.decodeIfPresent([Voiceprint].self, forKey: .voiceprints) ?? []
        expectedPeople = try values.decodeIfPresent([UUID].self, forKey: .expectedPeople) ?? []
        micIsMe = try values.decodeIfPresent(Bool.self, forKey: .micIsMe) ?? false
        purpose = try values.decodeIfPresent(Purpose.self, forKey: .purpose) ?? .captions
    }
}

/// One voice on one track of a live session, in the order they were first heard there.
public struct LiveSpeaker: Codable, Sendable, Hashable {
    /// The `LiveJob` that heard it: another session counts from the start again.
    public var session: UUID
    public var track: TrackKind
    public var index: Int

    public init(session: UUID, track: TrackKind, index: Int) {
        self.session = session
        self.track = track
        self.index = index
    }
}

/// What was said between two pauses.
public struct LiveLine: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    /// Whose side it is: the microphone's, or what the Mac plays.
    public var track: TrackKind
    /// Seconds into the recording, without its pauses, like the times of the transcript.
    public var start: Double
    public var end: Double
    public var text: String
    /// As in `Utterance`, for telling an echo from what was said in the room.
    public var wordStarts: [Double]?
    /// Whose voice it is. Nil when that isn't told, or comes after the line (`LiveEvent.speaker`).
    public var speaker: LiveSpeaker?

    public init(
        id: UUID = UUID(),
        track: TrackKind,
        start: Double,
        end: Double,
        text: String,
        wordStarts: [Double]? = nil,
        speaker: LiveSpeaker? = nil
    ) {
        self.id = id
        self.track = track
        self.start = start
        self.end = end
        self.text = text
        self.wordStarts = wordStarts
        self.speaker = speaker
    }
}

/// What a live session reports, in order.
public enum LiveEvent: Codable, Sendable, Equatable {
    /// The model is loaded.
    case ready
    /// Someone began or stopped talking on a track.
    case speaking(TrackKind, Bool)
    /// What the Mac plays has speech from `start` on, in seconds into the recording, whose line is still to
    /// come. Sent without an end as it begins, and with one once it is over. An end at `start`: no line comes.
    case coming(start: Double, end: Double?)
    case line(LiveLine)
    /// Whose voice a line that was already sent is.
    case speaker(LiveSpeaker, line: UUID)
    /// Who a speaker is, or with nil that they are nobody Tact knows after all.
    case person(UUID?, LiveSpeaker)
    /// The session ended by itself: it can't transcribe.
    case failed(String)
    /// The helper went away. Told by the client, never by the helper.
    case crashed
}

/// A stretch of one track, 16 kHz mono, on its way to the helper.
public struct LiveAudio: Sendable, Equatable {
    public var track: TrackKind
    /// Where its first sample is in the recording, in seconds.
    public var start: Double
    public var samples: [Float]

    public init(track: TrackKind, start: Double, samples: [Float]) {
        self.track = track
        self.start = start
        self.samples = samples
    }

    public init(track: TrackKind, start: Double, data: Data) {
        var samples = [Float](repeating: 0, count: data.count / MemoryLayout<Float>.stride)
        _ = samples.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        self.init(track: track, start: start, samples: samples)
    }

    /// The samples as they travel: JSON would be several times the size.
    public var data: Data {
        samples.withUnsafeBytes { Data($0) }
    }
}
