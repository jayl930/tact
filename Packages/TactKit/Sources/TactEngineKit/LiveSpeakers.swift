import Foundation

/// Tells the voices of one track apart while it is recorded. Each piece gets its speaker once, when it is
/// cut, and keeps it. A piece is embedded in parts, and most of them decide: a second voice in it, or a part
/// that sounds like nobody, then doesn't. The pieces have to come in the order they were cut.
public struct LiveSpeakers: Sendable {
    public struct Naming: Sendable, Equatable {
        public var speaker: Int
        /// Nil: nobody known after all.
        public var person: UUID?
    }

    public struct Heard: Sendable, Equatable {
        /// Nil only before the first voice.
        public var speaker: Int?
        /// Whose name is another than before this piece. Names taken back come first.
        public var namings: [Naming]
    }

    /// Less similar than this to every voice so far is a new one.
    private static let threshold: Float = 0.3
    /// A piece shorter than this, in seconds, says too little to start a voice or to add to one.
    private static let short = 2.0
    private static let part = 1.5
    private static let step = 0.75

    /// By speaker: the sum of the unit vectors of their pieces, each times its seconds.
    private var voices: [[Float]] = []
    private var previous: Int?
    private var names: [Int: UUID] = [:]
    private let voiceprints: [Voiceprint]

    /// `voiceprints`: the ones that can be in the meeting (`VoiceMatching.eligible`).
    public init(voiceprints: [Voiceprint] = []) {
        self.voiceprints = voiceprints
    }

    /// What to embed of a piece this long, padding included: overlapping parts, the last of which ends with
    /// the piece, or all of it when it is short.
    public static func parts(ofPieceLasting seconds: Double) -> [TimeRange] {
        guard seconds > short else {
            return [TimeRange(start: 0, end: seconds)]
        }
        let last = seconds - part
        var starts = Array(stride(from: 0, through: last, by: step))
        if let end = starts.last, last - end > 0.05 {
            starts.append(last)
        }
        return starts.map { TimeRange(start: $0, end: min($0 + part, seconds)) }
    }

    /// `embeddings`: one for each of the piece's `parts`. Without them it gets the speaker before.
    public mutating func add(_ embeddings: [[Float]], seconds: Double) -> Heard {
        let units = embeddings.compactMap(Self.unit)
        guard units.count == Self.parts(ofPieceLasting: seconds).count, let first = units.first else {
            return Heard(speaker: previous, namings: [])
        }
        guard seconds >= Self.short else {
            previous = nearest(to: first) ?? previous
            return Heard(speaker: previous, namings: [])
        }
        let winner = vote(units)
        let speaker = winner.speaker ?? voices.count
        if speaker == voices.count {
            voices.append([Float](repeating: 0, count: first.count))
        }
        let sum = winner.units.dropFirst().reduce(winner.units[0]) { zip($0, $1).map(+) }
        if let mean = Self.unit(sum) {
            voices[speaker] = zip(voices[speaker], mean).map { $0 + $1 * Float(seconds) }
        }
        previous = speaker
        return Heard(speaker: speaker, namings: rename())
    }

    private struct Vote {
        /// Nil: a new one.
        var speaker: Int?
        var units: [[Float]]
    }

    /// Each part votes for its nearest voice, or for a new one. They are all equally long, so their number
    /// is their length. A new voice has to beat all the known ones; of two known ones with the same votes it
    /// is the one heard first in the piece.
    private func vote(_ units: [[Float]]) -> Vote {
        var votes: [Vote] = []
        for unit in units {
            let speaker = nearest(to: unit)
            if let index = votes.firstIndex(where: { $0.speaker == speaker }) {
                votes[index].units.append(unit)
            } else {
                votes.append(Vote(speaker: speaker, units: [unit]))
            }
        }
        return votes.dropFirst().reduce(votes[0]) { best, vote in
            let wins = vote.units.count > best.units.count
                || (vote.units.count == best.units.count && best.speaker == nil && vote.speaker != nil)
            return wins ? vote : best
        }
    }

    /// The most similar voice, the older one of equals. Nil when none is similar enough.
    private func nearest(to unit: [Float]) -> Int? {
        var best: (speaker: Int, similarity: Float)?
        for (speaker, voice) in voices.enumerated() {
            let similarity = VoiceMatching.cosine(unit, voice)
            if similarity >= Self.threshold, similarity > best?.similarity ?? -1 {
                best = (speaker, similarity)
            }
        }
        return best?.speaker
    }

    private mutating func rename() -> [Naming] {
        let before = names
        names = VoiceMatching.match(
            speakers: Dictionary(uniqueKeysWithValues: voices.enumerated().map { ($0.offset, $0.element) }),
            voiceprints: voiceprints,
            threshold: VoiceMatching.liveThreshold
        )
        let changed = voices.indices.filter { names[$0] != before[$0] }.map { Naming(speaker: $0, person: names[$0]) }
        // A name can go from one voice to another, and two never have it at once.
        return changed.filter { $0.person == nil } + changed.filter { $0.person != nil }
    }

    private static func unit(_ vector: [Float]) -> [Float]? {
        let norm = vector.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard norm > 0, norm.isFinite else {
            return nil
        }
        return vector.map { $0 / norm }
    }
}
