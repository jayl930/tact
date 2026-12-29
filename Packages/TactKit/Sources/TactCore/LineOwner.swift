import Foundation
import TactEngineKit

/// Who some lines of a transcript are given to.
public enum LineOwner: Hashable, Sendable {
    case person(Person.ID)
    /// A speaker of the transcript, by the index of any of their voices: one nobody named has no person.
    case speaker(Int)
}

extension MeetingResult {
    /// Gives some lines to someone else and leaves the rest of their speaker's lines alone. A voice only
    /// ever gets lines of its own track: its audio is read from one file. Lines that are theirs already
    /// stay as they are. Without such lines or such a speaker nothing changes.
    func reassigning(_ lines: [Int], to owner: LineOwner) -> MeetingResult {
        let target = group(of: owner)
        guard lines.allSatisfy(segments.indices.contains), target != nil || owner.isPerson else {
            return self
        }
        let tracks = VoiceJoining.tracks(in: self)
        var result = self
        var theirs = Set(target?.voices.map(\.index) ?? [])
        var added: [TrackKind: Int] = [:]
        var left: Set<Int> = []
        for line in lines where !theirs.contains(result.segments[line].speaker) {
            let segment = result.segments[line]
            let voice: Int
            // Their voices come with the main one first.
            if let known = added[segment.track] ?? target?.voices.first(where: { tracks[$0.index] == segment.track })?.index {
                voice = known
            } else {
                voice = result.addVoice(of: owner, in: target)
                added[segment.track] = voice
                theirs.insert(voice)
            }
            left.insert(segment.speaker)
            result.move(line, to: voice)
        }
        guard !left.isEmpty else {
            return self
        }
        result.remove(left.subtracting(result.segments.map(\.speaker)))
        // Transcribing again would lose this, so it has to ask.
        result.edited = true
        return result
    }

    private func group(of owner: LineOwner) -> SpeakerGroup? {
        switch owner {
        case .person(let person): groups.first { $0.personID == person }
        case .speaker(let index): group(of: index)
        }
    }

    /// A voice for lines on a track where the owner has none yet. Nothing was heard of it, so it has no
    /// voice print. One of a speaker nobody named is joined to them, or it would be another unknown speaker.
    private mutating func addVoice(of owner: LineOwner, in target: SpeakerGroup?) -> Int {
        let index = (speakers.map(\.index).max() ?? -1) + 1
        var voice = Speaker(index: index, personID: target?.personID, unknownNumber: nil, embedding: [], talkTime: 0)
        switch owner {
        case .person(let person): voice.personID = person
        case .speaker: voice.joined = target?.main.index
        }
        voice.named = true
        speakers.append(voice)
        return index
    }

    private mutating func move(_ line: Int, to voice: Int) {
        let seconds = max(0, segments[line].end - segments[line].start)
        let old = segments[line].speaker
        segments[line].speaker = voice
        for position in speakers.indices {
            if speakers[position].index == old {
                speakers[position].talkTime = max(0, speakers[position].talkTime - seconds)
            } else if speakers[position].index == voice {
                speakers[position].talkTime += seconds
                // The user said it is them.
                if speakers[position].personID != nil {
                    speakers[position].named = true
                }
            }
        }
    }

    /// Takes out speakers. Voices that were joined to one of them stay together: the one that speaks most
    /// stands for them from then on, with the name or number they were shown with.
    private mutating func remove(_ gone: Set<Int>) {
        let removed = speakers.filter { gone.contains($0.index) }
        speakers.removeAll { gone.contains($0.index) }
        for old in removed {
            let joined = speakers.indices.filter { speakers[$0].joined == old.index }
            guard let root = joined.max(by: { speakers[$0].talkTime < speakers[$1].talkTime }) else {
                continue
            }
            for position in joined {
                speakers[position].joined = position == root ? nil : speakers[root].index
            }
            speakers[root].personID = speakers[root].personID ?? old.personID
            speakers[root].unknownNumber = speakers[root].unknownNumber ?? old.unknownNumber
            speakers[root].named = speakers[root].named ?? old.named
        }
    }
}

private extension LineOwner {
    var isPerson: Bool {
        if case .person = self {
            return true
        }
        return false
    }
}

extension ProcessingQueue {
    /// Gives some lines (a paragraph) of one transcript to someone else, without naming the whole speaker,
    /// and rewrites its file. Returns false if the user edited the file, as `rename` does.
    @discardableResult
    public func reassign(_ id: Recording.ID, lines: [Int], to owner: LineOwner, languageName: String) throws -> Bool {
        guard let result = library.recording(id)?.result else {
            return true
        }
        let reassigned = result.reassigning(lines, to: owner)
        guard reassigned != result else {
            return true
        }
        try library.update(id) { $0.result = reassigned }
        defer { onChange?(id, false) }
        return export(id, languageName: languageName)
    }
}
