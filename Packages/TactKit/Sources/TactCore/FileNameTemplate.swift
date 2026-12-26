import Foundation

/// What a transcript's file is called, as pieces the user picks: "{date} {range} {meeting}" gives
/// "2026-12-11 1105~1140 Weekly data.md". Stored as that text; words not in braces are kept as typed.
public struct FileNameTemplate: Hashable, Sendable {
    public enum Piece: Hashable, Sendable {
        case date, weekday, start, end, range, meeting, language, mode, people
        /// Words the user typed, such as "Minutes".
        case text(String)

        /// Every piece but typed text, in the order the editor offers them.
        public static let offered: [Piece] = [.date, .weekday, .start, .end, .range, .meeting, .language, .mode, .people]

        public func title(_ language: AppLanguage) -> String {
            switch self {
            case .date: language.pick("Date", "날짜")
            case .weekday: language.pick("Weekday", "요일")
            case .start: language.pick("Start time", "시작 시간")
            case .end: language.pick("End time", "종료 시간")
            case .range: language.pick("Start~end", "시작~종료")
            case .meeting: language.pick("Meeting name", "회의 이름")
            case .language: language.pick("Language", "언어")
            case .mode: language.pick("Mode", "방식")
            case .people: language.pick("Attendee count", "참여자 수")
            case .text(let words): words
            }
        }

        fileprivate var token: String? {
            switch self {
            case .date: "date"
            case .weekday: "weekday"
            case .start: "start"
            case .end: "end"
            case .range: "range"
            case .meeting: "meeting"
            case .language: "language"
            case .mode: "mode"
            case .people: "people"
            case .text: nil
            }
        }
    }

    public var pieces: [Piece]

    public init(_ pieces: [Piece]) {
        self.pieces = pieces
    }

    /// The name files had before pieces could be picked.
    public static let standard = FileNameTemplate([.date, .meeting])

    public init(stored: String?) {
        guard let stored, !stored.trimmingCharacters(in: .whitespaces).isEmpty else {
            self = .standard
            return
        }
        pieces = stored.split(separator: " ").map { word in
            let word = String(word)
            if word.hasPrefix("{"), word.hasSuffix("}"),
               let piece = Piece.offered.first(where: { "{\($0.token ?? "")}" == word }) {
                return piece
            }
            return .text(word)
        }
    }

    /// The text kept in the library and the settings.
    public var stored: String {
        pieces.map { piece in piece.token.map { "{\($0)}" } ?? piece.title(.english) }.joined(separator: " ")
    }

    /// What one piece reads for this recording. Times are written 1105, since a file name can't hold ":".
    public static func value(
        of piece: Piece,
        for recording: Recording,
        languageName: String,
        language: AppLanguage,
        calendar: Calendar = .current
    ) -> String {
        let clock = { (date: Date) -> String in
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            return String(format: "%02d%02d", parts.hour ?? 0, parts.minute ?? 0)
        }
        switch piece {
        case .date:
            let parts = calendar.dateComponents([.year, .month, .day], from: recording.startedAt)
            return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        case .weekday:
            let index = calendar.component(.weekday, from: recording.startedAt) - 1
            let names = language.pick("Sun Mon Tue Wed Thu Fri Sat", "일 월 화 수 목 금 토").split(separator: " ")
            return names.indices.contains(index) ? String(names[index]) : ""
        case .start:
            return clock(recording.startedAt)
        case .end:
            return recording.end.map(clock) ?? ""
        case .range:
            return recording.end.map { "\(clock(recording.startedAt))~\(clock($0))" } ?? clock(recording.startedAt)
        case .meeting:
            return recording.title
        case .language:
            return languageName
        case .mode:
            return recording.mode.title(language)
        case .people:
            // The user is in every meeting but not among the attendees.
            let count = recording.attendeeIDs.count + 1
            return language.pick(count == 1 ? "1 person" : "\(count) people", "\(count)명")
        case .text(let words):
            return words
        }
    }

    /// "2026-12-11 1105~1140 Weekly data.md", made safe for the file system: no "/" or ":", at most
    /// 200 bytes before the extension, which leaves room for " 2".
    public func fileName(
        for recording: Recording,
        languageName: String,
        language: AppLanguage,
        calendar: Calendar = .current
    ) -> String {
        var name = pieces
            .map { Self.value(of: $0, for: recording, languageName: languageName, language: language, calendar: calendar) }
            .map { $0.components(separatedBy: CharacterSet(charactersIn: "/:\\\n\r\t")).joined(separator: "-") }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        while name.utf8.count > 200 {
            name.removeLast()
        }
        name = name.trimmingCharacters(in: .whitespaces)
        if name.hasPrefix(".") {
            name = "-" + name.dropFirst()
        }
        return "\(name.isEmpty ? "Meeting" : name).md"
    }
}
