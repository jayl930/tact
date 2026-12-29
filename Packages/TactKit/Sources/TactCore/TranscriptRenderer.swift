import Foundation
import TactEngineKit

/// Renders a finished recording as Markdown. The database stays the source of truth; this is the export.
public enum TranscriptRenderer {
    /// The person's name, or "Speaker N".
    public static func label(
        for speaker: Speaker,
        in result: MeetingResult,
        names: [UUID: String],
        language: AppLanguage = .english
    ) -> String {
        if let id = speaker.personID, let name = names[id] {
            return name
        }
        return unknown(number(of: speaker, in: result, names: names), language)
    }

    /// The N in "Speaker N". A speaker without a number (its person was deleted, or it was set back to
    /// unknown) gets the next number no other speaker in this transcript uses.
    public static func number(of speaker: Speaker, in result: MeetingResult, names: [UUID: String]) -> Int {
        if let joined = speaker.joined, let root = result.speakers.first(where: { $0.index == joined && $0.joined == nil }) {
            return number(of: root, in: result, names: names)
        }
        if let number = speaker.unknownNumber {
            return number
        }
        let used = result.speakers.compactMap(\.unknownNumber).max() ?? 0
        let unnumbered = result.speakers
            .filter { $0.unknownNumber == nil && $0.joined == nil && $0.personID.flatMap { names[$0] } == nil }
            .map(\.index)
            .sorted()
        return used + 1 + (unnumbered.firstIndex(of: speaker.index) ?? 0)
    }

    public static func unknown(_ number: Int, _ language: AppLanguage) -> String {
        language.pick("Speaker \(number)", "참여자 \(number)")
    }

    public static func markdown(
        for recording: Recording,
        result: MeetingResult,
        names: [UUID: String],
        languageName: String,
        language: AppLanguage = .english,
        calendar: Calendar = Calendar(identifier: .gregorian)
    ) -> String {
        var lines = ["# \(recording.title)", ""]
        lines += head(for: recording, result: result, names: names, languageName: languageName, language: language, calendar: calendar)
        lines.append("")
        let labels = Self.labels(in: result, names: names, language: language)

        for paragraph in Transcript.paragraphs(result) {
            let name = labels[paragraph.speaker] ?? language.pick("Speaker", "참여자")
            let text = Transcript.text(of: paragraph, in: result.segments, language: recording.language)
            lines.append("[\(timestamp(paragraph.start))] **\(name)**: \(text)")
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    /// The lines under the title: when, how long, how and in which language, then who spoke.
    static func head(
        for recording: Recording,
        result: MeetingResult?,
        names: [UUID: String],
        languageName: String,
        language: AppLanguage,
        calendar: Calendar = Calendar(identifier: .gregorian)
    ) -> [String] {
        var lines = [[
            dateTime(recording.startedAt, end: recording.end, calendar: calendar),
            language.length(recording.duration),
            recording.mode.title(language),
            languageName,
        ].joined(separator: " · ")]
        let people = result.map { speakingOrder(in: $0, names: names, language: language) } ?? []
        if !people.isEmpty {
            lines.append(language.pick("People: ", "참여자: ") + people.joined(separator: ", "))
        }
        return lines
    }

    static func labels(in result: MeetingResult, names: [UUID: String], language: AppLanguage) -> [Int: String] {
        Dictionary(uniqueKeysWithValues: result.speakers.map { speaker in
            (speaker.index, label(for: speaker, in: result, names: names, language: language))
        })
    }

    /// Everyone who spoke, by who spoke first.
    static func speakingOrder(in result: MeetingResult, names: [UUID: String], language: AppLanguage) -> [String] {
        let labels = Self.labels(in: result, names: names, language: language)
        return result.segments.reduce(into: [String]()) { order, segment in
            if let name = labels[segment.speaker], !order.contains(name) {
                order.append(name)
            }
        }
    }

    /// The conversation as plain lines, "Name: what they said", with the time in front when asked.
    static func lines(of result: MeetingResult, recording: Recording, names: [UUID: String], language: AppLanguage, timed: Bool) -> [String] {
        let labels = Self.labels(in: result, names: names, language: language)
        return Transcript.paragraphs(result).map { paragraph in
            let name = labels[paragraph.speaker] ?? language.pick("Speaker", "참여자")
            let text = Transcript.text(of: paragraph, in: result.segments, language: recording.language)
            return (timed ? "[\(timestamp(paragraph.start))] " : "") + "\(name): \(text)"
        }
    }

    public static func timestamp(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%02d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
    }

    /// "2026-12-11 11:05~11:40": start and end, so two meetings of one morning differ.
    static func dateTime(_ date: Date, end: Date?, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let start = String(
            format: "%04d-%02d-%02d %02d:%02d",
            parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0
        )
        guard let end else {
            return start
        }
        let last = calendar.dateComponents([.hour, .minute], from: end)
        return start + String(format: "~%02d:%02d", last.hour ?? 0, last.minute ?? 0)
    }
}

public enum FileNaming {
    /// Where a file goes to be `name` in `folder`: nil when it is that already, the same place when only
    /// the case of its letters changes, else the first free name there. `taken` is asked for only when the
    /// name changes: it goes through the whole library.
    public static func target(for old: URL, named name: String, in folder: URL, taken: @autoclosure () -> Set<String>) -> URL? {
        let here = folder.standardizedFileURL.path == old.deletingLastPathComponent().standardizedFileURL.path
        if here, name == old.lastPathComponent {
            return nil
        }
        if here, name.lowercased() == old.lastPathComponent.lowercased() {
            return folder.appendingPathComponent(name)
        }
        // Its own name is free to it: "Weekly 2.md" keeps its number while there is a "Weekly.md".
        let own = here ? old.lastPathComponent.lowercased() : nil
        let taken = taken()
        let place = unique(name, in: folder) {
            $0.lastPathComponent.lowercased() != own && (FileManager.default.fileExists(atPath: $0.path) || taken.contains($0.path))
        }
        return here && place.lastPathComponent == old.lastPathComponent ? nil : place
    }

    /// Moves a file to be `name` in `folder`, or the first free name there. `record` notes where it is
    /// then; when it can't, the file goes back, so Tact doesn't take it for one the user moved.
    static func move(_ old: URL, named name: String, to folder: URL, taken: @autoclosure () -> Set<String>,
                     record: (URL) throws -> Void) throws {
        guard let target = target(for: old, named: name, in: folder, taken: taken()) else {
            return
        }
        try FileManager.default.moveItem(at: old, to: target)
        do {
            try record(target)
        } catch {
            try? FileManager.default.moveItem(at: target, to: old)
            throw error
        }
    }

    /// Appends " 2", " 3" … until the name is free.
    public static func unique(_ name: String, in folder: URL, exists: (URL) -> Bool) -> URL {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = folder.appendingPathComponent(name)
        var number = 2
        while exists(candidate) {
            candidate = folder.appendingPathComponent("\(base) \(number).\(ext)")
            number += 1
        }
        return candidate
    }
}
