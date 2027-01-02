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
    /// A voice with lines.
    private struct Voice {
        var speaker: LiveSpeaker
        var lines = 0
        /// Where its first line begins, in seconds into the recording.
        var first = Double.infinity
    }

    /// Kept with every line, so that what a line changes takes no longer late in a meeting than early.
    private var voices: [Voice] = []
    private var people: [LiveSpeaker: Person.ID] = [:]
    private var numbers: [LiveSpeaker: Int] = [:]

    /// A line is there.
    mutating func add(_ line: LiveLine) {
        guard let speaker = line.speaker else {
            return
        }
        if !voices.contains(where: { $0.speaker == speaker }) {
            voices.append(Voice(speaker: speaker))
        }
        for index in voices.indices where voices[index].speaker == speaker {
            voices[index].lines += 1
            voices[index].first = min(voices[index].first, line.start)
        }
    }

    /// A line is gone. `lines`: the ones that are left.
    mutating func remove(_ line: LiveLine, from lines: [LiveLine]) {
        guard let index = voices.firstIndex(where: { $0.speaker == line.speaker }) else {
            return
        }
        voices[index].lines -= 1
        if voices[index].lines == 0 {
            voices.remove(at: index)
        } else if line.start == voices[index].first, let next = lines.first(where: { $0.speaker == line.speaker }) {
            voices[index].first = next.start
        }
    }

    /// Can come before the voice's first line.
    mutating func name(_ speaker: LiveSpeaker, as personID: Person.ID?) {
        people[speaker] = personID
    }

    /// Voices count in the order of their first line. One that needs a number gets the lowest free one. It
    /// keeps it while it has a name, so nobody else is called by it and it is there again should the name be
    /// taken back. Only a voice without lines gives it up: it was the other side, heard through the speakers.
    /// `newest`: who says the last line.
    mutating func labels(
        newest: LiveSpeaker?,
        knowsSides: Bool,
        person: (Person.ID) -> Person?
    ) -> [LiveSpeaker: LiveLabel] {
        let shown = voices.sorted { $0.first < $1.first }
        // More than one voice in a session, and an unknown one there can be anyone. The newest line doesn't
        // tell yet: it can be the other side, heard through the speakers just before its own line comes.
        let settled = Self.micVoices(shown.filter { $0.lines > 1 || $0.speaker != newest })
        let micIsMe = knowsSides && settled.values.allSatisfy { $0.count == 1 }
        let mine = Self.micVoices(shown).compactMapValues(\.first)
        numbers = numbers.filter { number in voices.contains { $0.speaker == number.key } }
        var labels: [LiveSpeaker: LiveLabel] = [:]
        for speaker in shown.map(\.speaker) {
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

    /// By session.
    private static func micVoices(_ voices: [Voice]) -> [UUID: [LiveSpeaker]] {
        Dictionary(grouping: voices.map(\.speaker).filter { $0.track == .mic }, by: \.session)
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
