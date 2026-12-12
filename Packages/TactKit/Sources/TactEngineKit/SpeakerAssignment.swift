import Foundation

/// Pure helpers used by the pipeline. Kept free of I/O so they are easy to test.
public enum SpeakerAssignment {
    /// The speaker whose turns overlap the utterance most; the nearest turn if none overlap.
    public static func speaker(for utterance: Utterance, in turns: [SpeakerTurn]) -> Int? {
        guard !turns.isEmpty else {
            return nil
        }
        var overlapBySpeaker: [Int: Double] = [:]
        for turn in turns {
            let overlap = min(utterance.end, turn.end) - max(utterance.start, turn.start)
            if overlap > 0 {
                overlapBySpeaker[turn.speaker, default: 0] += overlap
            }
        }
        if let best = overlapBySpeaker.max(by: { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }) {
            return best.key
        }
        let mid = (utterance.start + utterance.end) / 2
        let nearest = turns.min { distance(mid, $0) < distance(mid, $1) }
        return nearest?.speaker
    }

    /// The quality of the speaker's turn that overlaps the utterance most.
    public static func quality(of utterance: Utterance, speaker: Int, in turns: [SpeakerTurn]) -> Float? {
        let best = turns
            .filter { $0.speaker == speaker }
            .map { (turn: $0, overlap: min(utterance.end, $0.end) - max(utterance.start, $0.start)) }
            .filter { $0.overlap > 0 }
            .max { $0.overlap < $1.overlap }
        return best?.turn.quality
    }

    private static func distance(_ time: Double, _ turn: SpeakerTurn) -> Double {
        if time < turn.start {
            return turn.start - time
        }
        if time > turn.end {
            return time - turn.end
        }
        return 0
    }
}

public enum VoiceMatching {
    public static let defaultThreshold: Float = 0.7

    public static func cosine(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else {
            return 0
        }
        var dot: Float = 0
        var normA: Float = 0
        var normB: Float = 0
        for i in a.indices {
            dot += a[i] * b[i]
            normA += a[i] * a[i]
            normB += b[i] * b[i]
        }
        guard normA > 0, normB > 0 else {
            return 0
        }
        return dot / (normA.squareRoot() * normB.squareRoot())
    }

    /// Mean of unit-length embeddings, each weighted (by seconds of speech, say). Nil when empty.
    public static func weightedMean(_ embeddings: [[Float]], weights: [Double]) -> [Float]? {
        guard let first = embeddings.first, !first.isEmpty, embeddings.count == weights.count else {
            return nil
        }
        var sum = [Float](repeating: 0, count: first.count)
        var total: Float = 0
        for (embedding, weight) in zip(embeddings, weights) where embedding.count == first.count && weight > 0 {
            let norm = embedding.reduce(0) { $0 + $1 * $1 }.squareRoot()
            guard norm > 0 else {
                continue
            }
            let w = Float(weight)
            for i in sum.indices {
                sum[i] += embedding[i] / norm * w
            }
            total += w
        }
        guard total > 0 else {
            return nil
        }
        return sum.map { $0 / total }
    }

    /// Greedy one-to-one assignment of speakers to people, best similarity first.
    /// Returns speaker index -> person ID. Speakers below `threshold` stay unknown.
    public static func match(
        speakers: [Int: [Float]],
        voiceprints: [Voiceprint],
        threshold: Float = defaultThreshold
    ) -> [Int: UUID] {
        var candidates: [(speaker: Int, person: UUID, score: Float)] = []
        for (speaker, embedding) in speakers {
            for print in voiceprints {
                let score = cosine(embedding, print.embedding)
                if score >= threshold {
                    candidates.append((speaker, print.personID, score))
                }
            }
        }
        candidates.sort { $0.score > $1.score }
        var result: [Int: UUID] = [:]
        var usedPeople: Set<UUID> = []
        for candidate in candidates where result[candidate.speaker] == nil && !usedPeople.contains(candidate.person) {
            result[candidate.speaker] = candidate.person
            usedPeople.insert(candidate.person)
        }
        return result
    }
}

/// Removes mic lines that are the remote side leaking through the speakers.
/// Only used when a meeting has both a mic and a system track.
public enum EchoFilter {
    public static func dropEchoes(mic: [Utterance], system: [Utterance], slack: Double = 1.5) -> [Utterance] {
        mic.filter { line in
            // Cutting a long line for the echo at its start would lose what the room said after it.
            let heard = system.reduce(0) { sum, remote in
                sum + max(0, min(line.end, remote.end + slack) - max(line.start, remote.start - slack))
            }
            return line.end - line.start - heard > 3 || !system.contains { isEcho(line, of: $0, slack: slack) }
        }
    }

    /// An echo can come out as other words, so what it sounds like counts too. A line where someone in the
    /// room talks as well follows the system track less closely and stays. Set high on purpose: a leftover
    /// echo is clutter, a lost "네" is a lost answer.
    static func dropEchoes(mic: [Utterance], micLoudness: Loudness, systemLoudness: Loudness) -> [Utterance] {
        mic.filter { micLoudness.similarity(to: systemLoudness, from: $0.start, to: $0.end) < 0.95 }
    }

    private static func isEcho(_ line: Utterance, of remote: Utterance, slack: Double) -> Bool {
        let words = bigrams(line.text)
        // "네" after the other side's "네" is an answer. Something that short is only an echo when
        // both were said at the same moment.
        guard words.count >= 7 else {
            let overlap = min(line.end, remote.end) - max(line.start, remote.start)
            return overlap >= (line.end - line.start) / 2 && similarity(line.text, remote.text) >= 0.6
        }
        guard line.start <= remote.end + slack, remote.start <= line.end + slack else {
            return false
        }
        // The mic may hear one long remote line in pieces.
        return similarity(line.text, remote.text) >= 0.6
            || Double(shared(words, bigrams(remote.text))) / Double(words.count) >= 0.8
    }

    /// Dice coefficient over character bigrams, ignoring spaces and punctuation.
    public static func similarity(_ a: String, _ b: String) -> Double {
        let x = bigrams(a)
        let y = bigrams(b)
        guard !x.isEmpty, !y.isEmpty else {
            return 0
        }
        return 2 * Double(shared(x, y)) / Double(x.count + y.count)
    }

    private static func shared(_ x: [String], _ y: [String]) -> Int {
        var counts: [String: Int] = [:]
        for gram in x {
            counts[gram, default: 0] += 1
        }
        var shared = 0
        for gram in y {
            if let count = counts[gram], count > 0 {
                shared += 1
                counts[gram] = count - 1
            }
        }
        return shared
    }

    private static func bigrams(_ text: String) -> [String] {
        let chars = Array(text.lowercased().filter { $0.isLetter || $0.isNumber })
        guard chars.count >= 2 else {
            return chars.isEmpty ? [] : [String(chars)]
        }
        return (0..<(chars.count - 1)).map { String(chars[$0...($0 + 1)]) }
    }
}
