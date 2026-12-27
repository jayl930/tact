import Foundation
import TactEngineKit

/// Who says a line of live text.
public enum LiveLabel: Equatable, Sendable {
    case me
    case named(String)
    case number(Int)

    public func text(_ language: AppLanguage) -> String {
        switch self {
        case .me: Person.defaultMeName(language)
        case .named(let name): name
        case .number(let number): TranscriptRenderer.unknown(number, language)
        }
    }
}

/// Who says each line, as it is known now.
public struct LiveNames: Equatable, Sendable {
    private var voices: [LiveSpeaker: LiveLabel] = [:]
    /// All the microphone hears is the user, and its lines have no speaker.
    private var micIsMe = false

    public init() {}

    init(voices: [LiveSpeaker: LiveLabel], micIsMe: Bool) {
        self.voices = voices
        self.micIsMe = micIsMe
    }

    /// Nil when it isn't told, or not yet.
    public func label(of line: LiveLine) -> LiveLabel? {
        if micIsMe, line.track == .mic {
            return .me
        }
        return line.speaker.flatMap { voices[$0] }
    }
}

/// The voices of a recording's live text and the numbers of those without a name. A voice belongs to its
/// session: the next one counts from the start again, and who is who isn't known across the two.
struct LiveNumbers {
    private var people: [LiveSpeaker: Person.ID] = [:]
    private var numbers: [LiveSpeaker: Int] = [:]

    /// Can come before the voice's first line.
    mutating func name(_ speaker: LiveSpeaker, as personID: Person.ID?) {
        people[speaker] = personID
    }

    /// Voices count in the order of their first line. One that needs a number gets the lowest free one. It
    /// keeps it while it has a name, so nobody else is called by it and it is there again should the name be
    /// taken back. Only a voice without lines gives it up: it was the other side, heard through the speakers.
    mutating func labels(
        of lines: [LiveLine],
        knowsSides: Bool,
        person: (Person.ID) -> Person?
    ) -> [LiveSpeaker: LiveLabel] {
        let shown = Self.speakers(of: lines)
        // More than one voice in a session, and an unknown one there can be anyone. The newest line doesn't
        // tell yet: it can be the other side, heard through the speakers just before its own line comes.
        let settled = Self.micVoices(Self.speakers(of: lines.dropLast()))
        let micIsMe = knowsSides && settled.values.allSatisfy { $0.count == 1 }
        let mine = Self.micVoices(shown).compactMapValues(\.first)
        numbers = numbers.filter { shown.contains($0.key) }
        var labels: [LiveSpeaker: LiveLabel] = [:]
        for speaker in shown {
            let personID = people[speaker]
            if let known = personID.flatMap(person) {
                labels[speaker] = known.isMe ? .me : .named(known.name)
            } else if personID == nil, micIsMe, mine[speaker.session] == speaker {
                labels[speaker] = .me
            } else {
                // Also someone deleted meanwhile: still not the user.
                labels[speaker] = .number(number(of: speaker))
            }
        }
        return labels
    }

    private static func speakers(of lines: some Sequence<LiveLine>) -> [LiveSpeaker] {
        var seen: Set<LiveSpeaker> = []
        return lines.compactMap(\.speaker).filter { seen.insert($0).inserted }
    }

    /// By session.
    private static func micVoices(_ speakers: [LiveSpeaker]) -> [UUID: [LiveSpeaker]] {
        Dictionary(grouping: speakers.filter { $0.track == .mic }, by: \.session)
    }

    private mutating func number(of speaker: LiveSpeaker) -> Int {
        if let number = numbers[speaker] {
            return number
        }
        let used = Set(numbers.values)
        var number = 1
        while used.contains(number) {
            number += 1
        }
        numbers[speaker] = number
        return number
    }
}
