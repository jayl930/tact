import Foundation

/// Live text while recording: the helper cuts what it hears into pieces at the pauses and transcribes each
/// once. Nothing of it is saved; the transcript is made from the files afterwards, as always.
public struct LiveJob: Codable, Sendable, Equatable {
    public var id: UUID
    public var language: String
    public var modelDirectory: String
    public var encoderDirectory: String?
    public var hotwords: [String]

    public init(
        id: UUID = UUID(),
        language: String,
        modelDirectory: String,
        encoderDirectory: String? = nil,
        hotwords: [String] = []
    ) {
        self.id = id
        self.language = language
        self.modelDirectory = modelDirectory
        self.encoderDirectory = encoderDirectory
        self.hotwords = hotwords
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

    public init(id: UUID = UUID(), track: TrackKind, start: Double, end: Double, text: String, wordStarts: [Double]? = nil) {
        self.id = id
        self.track = track
        self.start = start
        self.end = end
        self.text = text
        self.wordStarts = wordStarts
    }
}

/// What a live session reports, in order.
public enum LiveEvent: Codable, Sendable, Equatable {
    /// The model is loaded.
    case ready
    /// Someone began or stopped talking on a track.
    case speaking(TrackKind, Bool)
    case line(LiveLine)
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
