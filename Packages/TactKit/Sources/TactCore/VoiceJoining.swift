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

    /// A voice heard for less than this, too little for a print, makes nobody new in a call.
    static let straySeconds = 3.0

    /// `expected` has the user in it. Nobody expected joins nothing: it may well be another person then.
    /// `others` is how many come besides them, when the user said so.
    public static func join(_ result: MeetingResult, expected: [UUID], others: Int = 0, voiceprints: [Voiceprint],
                            threshold: Float = VoiceJoining.threshold) -> MeetingResult {
        guard !expected.isEmpty else {
            return result
        }
        let prints = VoiceMatching.eligible(voiceprints, modelID: result.embeddingModelID, expected: expected)
        var result = result
        while let (voice, target) = next(in: result, expected: Set(expected), others: others, prints: prints,
                                         threshold: threshold) {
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

    /// The same call when nobody said that no one else came: people who aren't listed may be in it. One clear
    /// voice on a side is the side's person, with its short voices; several are several people, and which of
    /// them is the one listed is anyone's guess. Without `other`, when a number of them came for sure, only
    /// the user's side is settled: the mic is the user's however many there are on the other.
    public static func joinOpenCall(_ result: MeetingResult, me: UUID, other: UUID?) -> MeetingResult {
        var result = result
        let tracks = tracks(in: result)
        for case let (track, person?) in [(TrackKind.mic, me), (.system, other)] {
            let own = result.speakers.indices.filter {
                tracks[result.speakers[$0].index] == track && result.speakers[$0].joined == nil
            }
            let clear = own.filter { result.speakers[$0].shortVoice == nil }
            if clear.count > 1 {
                joinStrays(among: own, to: clear, in: &result)
            } else if let root = clear.first ?? own.max(by: { result.speakers[$0].talkTime < result.speakers[$1].talkTime }) {
                joinSide(own, to: root, as: person, in: &result)
            }
        }
        return result
    }

    private static func joinSide(_ own: [Int], to root: Int, as person: UUID, in result: inout MeetingResult) {
        if result.speakers[root].personID == nil, result.speakers[root].named != true {
            result.speakers[root].personID = person
        }
        // It is someone else after all, so nothing is certain about the rest.
        guard result.speakers[root].personID == person else {
            return
        }
        for voice in own where voice != root && isOpen(result.speakers[voice]) {
            let short = result.speakers[voice].shortVoice ?? []
            guard short.isEmpty || VoiceMatching.cosine(short, result.speakers[root].embedding) >= unlike else {
                continue
            }
            result.speakers[voice].joined = result.speakers[root].index
            result.speakers[voice].personID = person
        }
    }

    /// A second or two is too little to tell a voice by, but it is somebody's on that side.
    private static func joinStrays(among own: [Int], to clear: [Int], in result: inout MeetingResult) {
        for voice in own where isOpen(result.speakers[voice]) {
            let stray = result.speakers[voice]
            guard stray.shortVoice?.isEmpty == true, stray.talkTime < straySeconds, !stray.embedding.isEmpty else {
                continue
            }
            let scores = clear.map { (target: $0, score: VoiceMatching.cosine(stray.embedding, result.speakers[$0].embedding)) }
            guard let closest = scores.max(by: { $0.score < $1.score }) else {
                continue
            }
            result.speakers[voice].joined = result.speakers[closest.target].index
            result.speakers[voice].personID = result.speakers[closest.target].personID
        }
    }

    /// Nobody's yet, and not taken apart by the user.
    private static func isOpen(_ speaker: Speaker) -> Bool {
        speaker.personID == nil && speaker.named != true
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
    private static func next(in result: MeetingResult, expected: Set<UUID>, others: Int, prints: [Voiceprint],
                             threshold: Float) -> (voice: Int, target: Int)? {
        let speakers = result.speakers
        let tracks = tracks(in: result)
        let missing = expected.subtracting(speakers.compactMap(\.personID))
        // More speakers than people: nobody is left to be one of them.
        let groups = result.groups
        let crowded = groups.count > expected.count + others
        let unlisted = groups.filter { $0.personID.map { !expected.contains($0) } ?? true }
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
            // One of the people who aren't listed may still be the short voice, until all of them are heard.
            let othersFound = unlisted.filter { !$0.contains(speakers[voice].index) }.count >= others
            if crowded && like < closest.score || missing.isSubset(of: known) && othersFound && like < unlike {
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
