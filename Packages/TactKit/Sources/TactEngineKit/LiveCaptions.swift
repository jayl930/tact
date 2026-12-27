import Foundation

/// Puts what was said and whose voice it is together: they are found side by side, and either can be first.
/// Every call returns what to send now, in order.
public struct LiveCaptions: Sendable {
    /// A piece whose voice is still to come, or came before its text.
    private enum Piece {
        case open
        case voiced(LiveSpeaker?)
        case waiting(LiveLine)
        /// Sent without its speaker.
        case sent
    }

    /// By the id of the line it becomes.
    private var pieces: [UUID: Piece] = [:]

    public init() {}

    /// The voice of this piece will be told, even if only as nil. Lines of other pieces go out at once.
    public mutating func expectVoice(of id: UUID) {
        pieces[id] = .open
    }

    /// Nothing to send means that the line waits for its speaker, until `stopWaiting`.
    public mutating func add(_ line: LiveLine) -> [LiveEvent] {
        switch pieces[line.id] {
        case .open:
            pieces[line.id] = .waiting(line)
            return []
        case .voiced(let speaker):
            pieces[line.id] = nil
            return [.line(line, by: speaker)]
        case .waiting, .sent, nil:
            return [.line(line)]
        }
    }

    /// The piece becomes no line: there were no words in it, or no time for it.
    public mutating func leaveOut(_ id: UUID) {
        pieces[id] = nil
    }

    /// The line has waited long enough. Its speaker follows.
    public mutating func stopWaiting(for id: UUID) -> [LiveEvent] {
        guard case .waiting(let line) = pieces[id] else {
            return []
        }
        pieces[id] = .sent
        return [.line(line)]
    }

    /// The voice of a piece, or nil when it can't be told.
    public mutating func add(_ speaker: LiveSpeaker?, of id: UUID) -> [LiveEvent] {
        switch pieces[id] {
        case .open:
            pieces[id] = .voiced(speaker)
            return []
        case .waiting(let line):
            pieces[id] = nil
            return [.line(line, by: speaker)]
        case .sent:
            pieces[id] = nil
            return speaker.map { [.speaker($0, line: id)] } ?? []
        case .voiced, nil:
            return []
        }
    }
}

extension LiveEvent {
    fileprivate static func line(_ line: LiveLine, by speaker: LiveSpeaker?) -> LiveEvent {
        var line = line
        line.speaker = speaker
        return .line(line)
    }
}
