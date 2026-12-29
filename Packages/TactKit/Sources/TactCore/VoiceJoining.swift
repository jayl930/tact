import Foundation
import TactEngineKit

/// Someone who often says only a word or two can be heard as two voices. With the people of the meeting
/// known, the short voice joins the one it sounds like, unless it can be someone else who was expected.
/// The list says who may have come, never how many did.
public enum VoiceJoining {
    /// Stricter than for a name: in a few seconds of short words, two different voices came as close as 0.70.
    public static let threshold: Float = 0.75
    /// Below this a voice is surely not the person of a print. Between this and the threshold it may be.
    static let unlike: Float = 0.5

    /// `expected` has the user in it. Nobody expected joins nothing: it may well be another person then.
    public static func join(_ result: MeetingResult, expected: [UUID], voiceprints: [Voiceprint],
                            threshold: Float = VoiceJoining.threshold) -> MeetingResult {
        guard !expected.isEmpty else {
            return result
        }
        let prints = VoiceMatching.eligible(voiceprints, modelID: result.embeddingModelID, expected: expected)
        var result = result
        while let (voice, target) = next(in: result, expected: Set(expected), prints: prints, threshold: threshold) {
            result.speakers[voice].joined = result.speakers[target].index
            result.speakers[voice].personID = result.speakers[target].personID
        }
        return result
    }

    /// An online meeting of the user and one other person: whatever the mic heard is the user, and whatever
    /// the Mac played is the other one. Only when both were said by the user, the mode and the person.
    public static func joinCall(_ result: MeetingResult, me: UUID, other: UUID) -> MeetingResult {
        var result = result
        let tracks = tracks(in: result)
        for (track, person) in [(TrackKind.mic, me), (.system, other)] {
            let own = result.speakers.indices.filter { tracks[result.speakers[$0].index] == track }
            guard let root = own.filter({ result.speakers[$0].joined == nil })
                .max(by: { result.speakers[$0].talkTime < result.speakers[$1].talkTime }) else {
                continue
            }
            if result.speakers[root].personID == nil, result.speakers[root].named != true {
                result.speakers[root].personID = person
            }
            // It is someone else after all, so nothing is certain about the rest.
            guard result.speakers[root].personID == person else {
                continue
            }
            for voice in own where voice != root && result.speakers[voice].named != true && result.speakers[voice].personID == nil {
                result.speakers[voice].joined = result.speakers[root].index
                result.speakers[voice].personID = person
            }
        }
        return result
    }

    /// Unknown speakers get their numbers in the order they first speak, without gaps for joined voices.
    /// Only for a new transcript: numbers people have seen stay.
    static func number(_ result: MeetingResult) -> MeetingResult {
        var result = result
        let unknown = Set(result.speakers.filter { $0.personID == nil && $0.joined == nil }.map(\.index))
        var numbers: [Int: Int] = [:]
        for segment in result.segments where unknown.contains(segment.speaker) && numbers[segment.speaker] == nil {
            numbers[segment.speaker] = numbers.count + 1
        }
        for position in result.speakers.indices {
            result.speakers[position].unknownNumber = numbers[result.speakers[position].index]
        }
        return result
    }

    static func tracks(in result: MeetingResult) -> [Int: TrackKind] {
        Dictionary(result.segments.map { ($0.speaker, $0.track) }) { first, _ in first }
    }

    /// The short voice most like a clear one of its track, among those that may join. Positions in `speakers`.
    private static func next(in result: MeetingResult, expected: Set<UUID>, prints: [Voiceprint],
                             threshold: Float) -> (voice: Int, target: Int)? {
        let speakers = result.speakers
        let tracks = tracks(in: result)
        let missing = expected.subtracting(speakers.compactMap(\.personID))
        // More speakers than people: nobody is left to be one of them.
        let crowded = result.groups.count > expected.count
        var best: (voice: Int, target: Int)?
        var bestScore: Float = 0
        for voice in speakers.indices {
            guard let short = speakers[voice].shortVoice, !short.isEmpty, speakers[voice].joined == nil,
                  speakers[voice].personID == nil, speakers[voice].named != true else {
                continue
            }
            let clear = speakers.indices.filter {
                speakers[$0].shortVoice == nil && speakers[$0].joined == nil && tracks[speakers[$0].index] == tracks[speakers[voice].index]
            }
            let scores = clear.map { (target: $0, score: VoiceMatching.cosine(short, speakers[$0].embedding)) }
            guard let closest = scores.max(by: { $0.score < $1.score }), closest.score >= threshold,
                  closest.score > bestScore else {
                continue
            }
            let like = prints.filter { missing.contains($0.personID) }.map { VoiceMatching.cosine(short, $0.embedding) }.max() ?? 0
            let known = Set(prints.map(\.personID))
            if crowded && like < closest.score || missing.isSubset(of: known) && like < unlike {
                best = (voice, closest.target)
                bestScore = closest.score
            }
        }
        return best
    }
}

/// What the user said about the voices of a transcript, for the one that replaces it.
enum VoiceMemory {
    /// Two voices of the same recording are the same one again from here on.
    private static let same: Float = 0.9

    /// The engine gives a person to one voice of a track. Someone the user had put together from several
    /// voices gets them all back, and a voice the user took apart stays apart.
    static func carry(_ old: MeetingResult?, into result: MeetingResult, people: Set<UUID>) -> MeetingResult {
        guard let old, old.embeddingModelID == result.embeddingModelID else {
            return result
        }
        let (before, now) = (VoiceJoining.tracks(in: old), VoiceJoining.tracks(in: result))
        let split = old.groups.filter { !$0.others.isEmpty && $0.voices.contains { $0.named == true } }.flatMap(\.voices)
        let apart = old.speakers.filter { $0.named == true && $0.personID == nil }
        var result = result
        for position in result.speakers.indices {
            let speaker = result.speakers[position]
            func isAgain(_ voice: Speaker) -> Bool {
                before[voice.index] == now[speaker.index] && VoiceMatching.cosine(voice.embedding, speaker.embedding) >= same
            }
            if apart.contains(where: isAgain) {
                result.speakers[position].personID = nil
                result.speakers[position].named = true
            } else if speaker.personID == nil, let person = split.first(where: isAgain)?.personID, people.contains(person) {
                result.speakers[position].personID = person
                result.speakers[position].named = true
            }
        }
        return result
    }
}
