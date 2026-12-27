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
    /// For live captions. Lower than for a transcript: a voice there has only what was said so far, so it is
    /// less like its print.
    public static let liveThreshold: Float = 0.5

    /// The voices that can be told in a meeting: made by the same model, of someone expected. Nobody
    /// expected means everyone.
    public static func eligible(_ voiceprints: [Voiceprint], modelID: String, expected: [UUID]) -> [Voiceprint] {
        voiceprints.filter { $0.embeddingModelID == modelID && (expected.isEmpty || expected.contains($0.personID)) }
    }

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
            let share = Float(weight)
            for i in sum.indices {
                sum[i] += embedding[i] / norm * share
            }
            total += share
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
        struct Candidate {
            var speaker: Int
            var person: UUID
            var score: Float
        }
        var candidates: [Candidate] = []
        for (speaker, embedding) in speakers {
            for print in voiceprints {
                let score = cosine(embedding, print.embedding)
                if score >= threshold {
                    candidates.append(Candidate(speaker: speaker, person: print.personID, score: score))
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
        mic.compactMap { dropEchoedWords($0, system: system) }.filter { line in
            // Dropping a long line for the echo at its start would lose what the room said after it.
            let heard = system.reduce(0) { sum, remote in
                sum + max(0, min(line.end, remote.end + slack) - max(line.start, remote.start - slack))
            }
            return line.end - line.start - heard > 3 || !system.contains { isEcho(line, of: $0, slack: slack) }
        }
    }

    /// A line can start with the other side's last words and go on with what the room said once they
    /// stopped. The words said while the other side spoke, and that match it, go; the rest stays.
    /// Without word times the line is kept whole.
    static func dropEchoedWords(_ line: Utterance, system: [Utterance]) -> Utterance? {
        let words = line.text.split(separator: " ").map(String.init)
        guard let starts = line.wordStarts, starts.count == words.count else {
            return line
        }
        var dropped = Array(repeating: false, count: words.count)
        for remote in system {
            let during = words.indices.filter { starts[$0] >= remote.start - 0.3 && starts[$0] < remote.end + 0.3 }
            let heard = during.map { words[$0] }.joined()
            // Fewer than five letters can't tell an echo from someone in the room saying the same "네".
            guard letters(heard).count >= 5, share(of: heard, in: remote.text) >= 0.6 else {
                continue
            }
            for i in during {
                dropped[i] = true
            }
        }
        let kept = words.indices.filter { !dropped[$0] }
        guard let first = kept.first, let last = kept.last else {
            return nil
        }
        guard kept.count < words.count else {
            return line
        }
        return Utterance(
            start: starts[first],
            end: last == words.count - 1 ? line.end : starts[last + 1],
            text: kept.map { words[$0] }.joined(separator: " "),
            wordStarts: kept.map { starts[$0] }
        )
    }

    /// An echo can come out as other words, so what it sounds like counts too. A line where someone in the
    /// room talks as well follows the system track less closely and stays. Set high on purpose: a leftover
    /// echo is clutter, a lost "네" is a lost answer.
    /// With noise suppression on, macOS takes most of the echo out and what is left follows the system
    /// track only loosely, but it stays far quieter than anyone talking in the room. 20 dB keeps a quiet
    /// "네" said over the other side: at 15 dB one in five of those went.
    static func dropEchoes(mic: [Utterance], micLoudness: Loudness, systemLoudness: Loudness) -> [Utterance] {
        mic.filter { line in
            let similarity = micLoudness.similarity(to: systemLoudness, from: line.start, to: line.end)
            let quieter = systemLoudness.level(from: line.start, to: line.end) - micLoudness.level(from: line.start, to: line.end)
            return similarity < 0.95 && !(similarity >= 0.3 && quieter >= 20)
        }
    }

    private static func isEcho(_ line: Utterance, of remote: Utterance, slack: Double) -> Bool {
        // "네" after the other side's "네" is an answer. Something that short is only an echo when
        // both were said at the same moment.
        guard letters(line.text).count >= 8 else {
            let overlap = min(line.end, remote.end) - max(line.start, remote.start)
            return overlap >= (line.end - line.start) / 2 && similarity(line.text, remote.text) >= 0.6
        }
        guard line.start <= remote.end + slack, remote.start <= line.end + slack else {
            return false
        }
        // The mic may hear one long remote line in pieces.
        return similarity(line.text, remote.text) >= 0.6
            || share(of: line.text, in: remote.text) >= 0.8
    }

    /// Dice coefficient over character bigrams, ignoring spaces and punctuation.
    public static func similarity(_ a: String, _ b: String) -> Double {
        let x = grams(a, of: 2)
        let y = grams(b, of: 2)
        guard !x.isEmpty, !y.isEmpty else {
            return 0
        }
        return 2 * Double(shared(x, y)) / Double(x.count + y.count)
    }

    /// How much of a text is also in another one, usually a longer one. A long English sentence has most pairs
    /// of letters somewhere, also those of words nobody said in it, so there it takes three in a row.
    /// A Korean letter is a whole syllable: two are enough.
    static func share(of text: String, in other: String) -> Double {
        let said = letters(text)
        let size = said.count { $0.isASCII } * 2 > said.count ? 3 : 2
        let parts = grams(text, of: size)
        return parts.isEmpty ? 0 : Double(shared(parts, grams(other, of: size))) / Double(parts.count)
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

    private static func letters(_ text: String) -> [Character] {
        Array(text.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    /// Every run of `size` letters, or the whole text if it is shorter.
    private static func grams(_ text: String, of size: Int) -> [String] {
        let chars = letters(text)
        guard chars.count >= size else {
            return chars.isEmpty ? [] : [String(chars)]
        }
        return (0...(chars.count - size)).map { String(chars[$0..<($0 + size)]) }
    }
}
