import Foundation
import TactEngineKit

/// Renders a finished recording as Markdown. The database stays the source of truth; this is the export.
public enum TranscriptRenderer {
    /// The person's name, or "Speaker N". A speaker without a number (its person was deleted, or it
    /// was set back to unknown) gets the next number no other speaker in this transcript uses.
    public static func label(for speaker: Speaker, in result: MeetingResult, names: [UUID: String]) -> String {
        if let id = speaker.personID, let name = names[id] {
            return name
        }
        if let number = speaker.unknownNumber {
            return "Speaker \(number)"
        }
        let used = result.speakers.compactMap(\.unknownNumber).max() ?? 0
        let unnumbered = result.speakers
            .filter { $0.unknownNumber == nil && $0.personID.flatMap { names[$0] } == nil }
            .map(\.index)
            .sorted()
        return "Speaker \(used + 1 + (unnumbered.firstIndex(of: speaker.index) ?? 0))"
    }

    public static func markdown(
        for recording: Recording,
        result: MeetingResult,
        names: [UUID: String],
        languageName: String,
        calendar: Calendar = .current
    ) -> String {
        var lines: [String] = []
        lines.append("# \(recording.title)")
        lines.append("")
        let minutes = Int((recording.duration / 60).rounded())
        lines.append([
            dateTime(recording.startedAt, calendar: calendar),
            "\(minutes) min",
            recording.mode.title,
            languageName,
        ].joined(separator: " · "))

        let labels = Dictionary(uniqueKeysWithValues: result.speakers.map { ($0.index, label(for: $0, in: result, names: names)) })
        let speakingOrder = result.segments.reduce(into: [String]()) { order, segment in
            if let name = labels[segment.speaker], !order.contains(name) {
                order.append(name)
            }
        }
        if !speakingOrder.isEmpty {
            lines.append("People: " + speakingOrder.joined(separator: ", "))
        }
        lines.append("")

        for block in merged(result.segments) {
            let name = labels[block.speaker] ?? "Speaker"
            lines.append("[\(timestamp(block.start))] **\(name)**: \(block.text)")
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    /// Consecutive lines from the same speaker become one paragraph.
    static func merged(_ segments: [Segment]) -> [Segment] {
        var result: [Segment] = []
        for segment in segments {
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                continue
            }
            if var last = result.last, last.speaker == segment.speaker, segment.start - last.end < 3 {
                last.text += " " + text
                last.end = segment.end
                result[result.count - 1] = last
            } else {
                var copy = segment
                copy.text = text
                result.append(copy)
            }
        }
        return result
    }

    public static func timestamp(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%02d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
    }

    static func dateTime(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return String(
            format: "%04d-%02d-%02d %02d:%02d",
            parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0
        )
    }
}

public enum FileNaming {
    /// "2026-12-08 Daily standup.md", made safe for the file system.
    public static func fileName(title: String, date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let day = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        var safe = title
            .components(separatedBy: CharacterSet(charactersIn: "/:\\\n\r\t"))
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        // macOS allows 255 bytes per name. Keep the title to 200, leaving room for the date and " 2".
        while safe.utf8.count > 200 {
            safe.removeLast()
        }
        safe = safe.trimmingCharacters(in: .whitespaces)
        return "\(day) \(safe.isEmpty ? "Meeting" : safe).md"
    }

    /// Appends " 2", " 3" … until the name is free.
    public static func unique(_ name: String, in folder: URL, exists: (URL) -> Bool) -> URL {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = folder.appendingPathComponent(name)
        var n = 2
        while exists(candidate) {
            candidate = folder.appendingPathComponent("\(base) \(n).\(ext)")
            n += 1
        }
        return candidate
    }
}
