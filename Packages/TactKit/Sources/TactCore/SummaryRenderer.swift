import Foundation
import TactEngineKit

/// What a plugin is sent about a recording, and the summary's file.
public enum SummaryRenderer {
    /// The values a plugin's text can use, for one finished recording.
    public static func values(
        for recording: Recording,
        result: MeetingResult,
        names: [UUID: String],
        languageName: String,
        meetingName: String? = nil,
        terms: [String] = [],
        language: AppLanguage,
        calendar: Calendar = Calendar(identifier: .gregorian)
    ) -> [PluginValue: String] {
        func lines(timed: Bool) -> String {
            TranscriptRenderer.lines(of: result, recording: recording, names: names, language: language, timed: timed)
                .joined(separator: "\n")
        }
        // "2026-12-11 11:05~11:40"
        let when = TranscriptRenderer.dateTime(recording.startedAt, end: recording.end, calendar: calendar).split(separator: " ")
        return [
            .transcript: lines(timed: false),
            .timedTranscript: lines(timed: true),
            .title: recording.title,
            .date: when.first.map(String.init) ?? "",
            .time: when.dropFirst().first.map(String.init) ?? "",
            .attendees: TranscriptRenderer.speakingOrder(in: result, names: names, language: language).joined(separator: ", "),
            .language: languageName,
            .meeting: meetingName ?? "",
            .terms: terms.joined(separator: ", "),
        ]
    }

    /// The summary's file: the lines a transcript's file starts with, who wrote the summary, then the
    /// summary as it came. Nothing in it leads to the transcript's file, which may be kept elsewhere
    /// and private.
    public static func markdown(
        for recording: Recording,
        summary: MeetingSummary,
        names: [UUID: String],
        languageName: String,
        language: AppLanguage = .english,
        calendar: Calendar = Calendar(identifier: .gregorian)
    ) -> String {
        var lines = ["# \(recording.title) \(language.pick("summary", "요약"))", ""]
        lines += TranscriptRenderer.head(for: recording, result: recording.result, names: names, languageName: languageName,
                                         language: language, calendar: calendar)
        lines.append(language.pick("Summary: ", "요약: ") + summary.pluginName)
        lines.append("")
        lines.append(summary.text.trimmingCharacters(in: .whitespacesAndNewlines))
        lines.append("")
        return lines.joined(separator: "\n")
    }

    /// "2026-12-11 0939~1030 Weekly.md" gives "2026-12-11 0939~1030 Weekly summary.md".
    public static func fileName(forTranscript name: String, language: AppLanguage) -> String {
        let base = (name as NSString).deletingPathExtension
        return "\(base) \(language.pick("summary", "요약")).md"
    }
}
