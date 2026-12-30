import Foundation
import TactEngineKit

/// Someone to pick as who is speaking: a person, or for some lines also a speaker of the transcript nobody named.
public enum SpeakerCandidate: Identifiable, Hashable, Sendable {
    case person(Person)
    case voice(Int, number: Int, name: String)

    public var id: LineOwner {
        switch self {
        case .person(let person): .person(person.id)
        case .voice(let speaker, _, _): .speaker(speaker)
        }
    }

    public var name: String {
        switch self {
        case .person(let person): person.name
        case .voice(_, _, let name): name
        }
    }
}

/// Who there is to pick for a speaker of a transcript, or for some of their lines.
public struct SpeakerCandidates: Sendable {
    /// With nothing typed: who it is now, then everyone by their last meeting. For the whole speaker that is
    /// without the other speakers here. Some lines often belong to one of those, so for lines they come first.
    public let all: [SpeakerCandidate]
    /// Whom a search looks through: the other speakers too, for a voice that was split in two.
    private let searched: [SpeakerCandidate]

    /// - Parameters:
    ///   - forLines: It is about some lines, not the whole speaker.
    ///   - people: Everyone, by their last meeting.
    public init(for group: SpeakerGroup, forLines: Bool, in result: MeetingResult, people: [Person], language: AppLanguage) {
        let names = Dictionary(people.map { ($0.id, $0.name) }) { first, _ in first }
        let byID = Dictionary(people.map { ($0.id, $0) }) { first, _ in first }
        let others = result.groups.filter { $0.main.index != group.main.index }
        let speaking = others.compactMap { $0.personID.flatMap { byID[$0] } }
        let here = Set(speaking.map(\.id))
        let voices = others.filter { $0.personID.flatMap { byID[$0] } == nil }.map { other in
            SpeakerCandidate.voice(other.main.index, number: TranscriptRenderer.number(of: other.main, in: result, names: names),
                                   name: TranscriptRenderer.label(for: other.main, in: result, names: names, language: language))
        }
        let now = people.filter { $0.id == group.personID }
        let rest = people.filter { $0.id != group.personID && !here.contains($0.id) }
        all = (now + (forLines ? speaking : [])).map(SpeakerCandidate.person) + (forLines ? voices : [])
            + rest.map(SpeakerCandidate.person)
        searched = people.map(SpeakerCandidate.person) + (forLines ? voices : [])
    }

    public func matching(_ typed: String) -> [SpeakerCandidate] {
        typed.isEmpty ? all : searched.filter { $0.name.localizedCaseInsensitiveContains(typed) }
    }
}
