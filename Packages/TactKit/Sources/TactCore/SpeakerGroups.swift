import Foundation
import TactEngineKit

/// One speaker as the user sees it: a person, or a voice nobody named, with every voice Tact heard them as.
public struct SpeakerGroup: Hashable, Sendable {
    /// The voice that stands for all of them: the one that spoke most.
    public var main: Speaker
    /// The other voices, most talk first.
    public var others: [Speaker]

    public var voices: [Speaker] { [main] + others }
    public var personID: UUID? { main.personID }
    public var talkTime: Double { voices.reduce(0) { $0 + $1.talkTime } }

    public func contains(_ index: Int) -> Bool {
        main.index == index || others.contains { $0.index == index }
    }
}

public extension MeetingResult {
    /// The speakers of the transcript, most talk first. Voices of the same person are one, and so are those
    /// that Tact found to be one voice it had split.
    var groups: [SpeakerGroup] {
        let byIndex = Dictionary(speakers.map { ($0.index, $0) }) { first, _ in first }
        var order: [String] = []
        var voices: [String: [Speaker]] = [:]
        for speaker in speakers {
            let root = speaker.joined.flatMap { byIndex[$0] } ?? speaker
            let key = root.personID?.uuidString ?? "\(root.index)"
            if voices[key] == nil {
                order.append(key)
            }
            voices[key, default: []].append(speaker)
        }
        return order.compactMap { key -> SpeakerGroup? in
            // A voice that was joined to another never stands for both.
            let sorted = (voices[key] ?? []).sorted {
                ($0.joined == nil) == ($1.joined == nil) ? $0.talkTime > $1.talkTime : $0.joined == nil
            }
            return sorted.first.map { SpeakerGroup(main: $0, others: Array(sorted.dropFirst())) }
        }
        .sorted { $0.talkTime > $1.talkTime }
    }

    func group(of index: Int) -> SpeakerGroup? {
        groups.first { $0.contains(index) }
    }
}

extension ProcessingQueue {
    /// Takes the voices of one speaker apart again: the one that spoke most keeps the name, the others are
    /// unknown speakers. The user said so, so they aren't joined by themselves again.
    @discardableResult
    public func split(_ id: Recording.ID, speaker index: Int, languageName: String) throws -> Bool {
        guard var result = library.recording(id)?.result, let group = result.group(of: index), !group.others.isEmpty else {
            return true
        }
        for position in result.speakers.indices where group.others.contains(where: { $0.index == result.speakers[position].index }) {
            result.speakers[position].joined = nil
            result.speakers[position].personID = nil
            result.speakers[position].named = true
        }
        try library.update(id) { $0.result = result }
        defer { onChange?(id, false) }
        return export(id, languageName: languageName)
    }
}
