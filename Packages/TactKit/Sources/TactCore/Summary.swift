import Foundation
import Observation
import os
import TactEngineKit

/// What a plugin wrote about one recording. The library keeps it; its file is an export of it.
public struct MeetingSummary: Codable, Sendable, Hashable {
    /// As the plugin gave it, usually Markdown.
    public var text: String
    /// The plugin that wrote it, by the name it had then: it may be renamed or deleted since.
    public var pluginID: UUID?
    public var pluginName: String
    public var createdAt: Date

    public init(text: String, pluginID: UUID?, pluginName: String, createdAt: Date) {
        self.text = text
        self.pluginID = pluginID
        self.pluginName = pluginName
        self.createdAt = createdAt
    }
}

/// What a plugin is sent about a recording, and the summary's file.
public enum SummaryRenderer {
    /// The values a plugin's text can use, for one finished recording.
    public static func values(
        for recording: Recording,
        result: MeetingResult,
        names: [UUID: String],
        languageName: String,
        meetingName: String? = nil,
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

/// Asks a plugin for the summary of a recording, keeps it, and writes its file.
@MainActor
@Observable
public final class Summarizer {
    public enum State: Equatable, Sendable {
        /// Holds the plugin's name.
        case making(String)
        /// Why, and the plugin that was asked.
        case failed(PluginFailure, plugin: Plugin.ID)
    }

    public typealias Send = @Sendable (APIConnection, [String: String], [PluginValue: String]) async -> Result<String, PluginFailure>

    /// Summaries being made, and ones that failed since Tact opened.
    public private(set) var states: [Recording.ID: State] = [:]
    /// Summaries whose file couldn't be written, and why. They are kept in Tact either way.
    public private(set) var fileErrors: [Recording.ID: String] = [:]

    /// The language of the words Tact adds to a summary's file.
    @ObservationIgnored public var appLanguage: AppLanguage = .english
    /// The folder summaries go to; nil puts each beside its transcript.
    @ObservationIgnored public var folderID: Folder.ID?
    /// The name a recording's transcript file gets while it has none.
    @ObservationIgnored public var transcriptFileName: (@MainActor (Recording, String) -> String)?
    @ObservationIgnored private let library: Library
    @ObservationIgnored private let secrets: any PluginSecrets
    @ObservationIgnored private let exporter: TranscriptExporter
    @ObservationIgnored private let send: Send
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var running: [Recording.ID: Task<Void, Never>] = [:]
    @ObservationIgnored private let logger = Logger(subsystem: "Kryptic.Tact", category: "Summary")

    public init(
        library: Library,
        secrets: any PluginSecrets,
        exporter: TranscriptExporter = TranscriptExporter(),
        now: @escaping @Sendable () -> Date = { Date() },
        send: @escaping Send = { await PluginClient.summarize($0, secrets: $1, values: $2) }
    ) {
        self.library = library
        self.secrets = secrets
        self.exporter = exporter
        self.now = now
        self.send = send
    }

    /// Sends the recording to the plugin. Only a plugin that passed its test and is on gets anything.
    public func summarize(_ id: Recording.ID, with plugin: Plugin, languageName: String) {
        guard plugin.isReady, running[id] == nil, let recording = library.recording(id), let result = recording.result else {
            return
        }
        let meeting = recording.meetingID.flatMap { id in library.meetings.first { $0.id == id } }
        let values = SummaryRenderer.values(for: recording, result: result, names: library.names, languageName: languageName,
                                            meetingName: meeting?.name, language: appLanguage)
        let keys = secrets.values(of: plugin.id)
        states[id] = .making(plugin.name)
        running[id] = Task { [send] in
            let answer = await send(plugin.connection, keys, values)
            if !Task.isCancelled {
                finish(id, plugin: plugin, answer, languageName: languageName)
            }
        }
    }

    /// Stops waiting for the plugin. What it already received can't be taken back.
    public func cancel(_ id: Recording.ID) {
        running[id]?.cancel()
        running[id] = nil
        states[id] = nil
    }

    /// Puts a failure away, back to what was there before.
    public func dismiss(_ id: Recording.ID) {
        if case .failed = states[id] {
            states[id] = nil
        }
    }

    private func finish(_ id: Recording.ID, plugin: Plugin, _ answer: Result<String, PluginFailure>, languageName: String) {
        running[id] = nil
        switch answer {
        case .failure(let failure):
            states[id] = .failed(failure, plugin: plugin.id)
        case .success(let text):
            states[id] = nil
            let summary = MeetingSummary(text: text, pluginID: plugin.id, pluginName: plugin.name, createdAt: now())
            try? library.update(id) { $0.summary = summary }
            if !export(id, languageName: languageName, force: false) {
                // Made again over a file the user edited: keep theirs, give the new one its own file.
                try? library.update(id) {
                    $0.summaryPath = nil
                    $0.summaryHash = nil
                }
                export(id, languageName: languageName, force: false)
            }
        }
    }

    /// Writes (or rewrites) the summary's file. Returns false if the user edited the file. One that
    /// can't be written is noted in `fileErrors`.
    @discardableResult
    public func export(_ id: Recording.ID, languageName: String, force: Bool) -> Bool {
        guard let recording = library.recording(id), let summary = recording.summary else {
            return true
        }
        let markdown = SummaryRenderer.markdown(for: recording, summary: summary, names: library.names, languageName: languageName,
                                                language: appLanguage)
        do {
            let outcome = try exporter.write(markdown, over: recording.summaryPath, hash: recording.summaryHash,
                                             fileName: fileName(for: recording, languageName: languageName),
                                             folder: folder(for: recording), taken: files(besides: id), force: force)
            guard case .written(let path, let hash) = outcome else {
                return false
            }
            try library.update(id) {
                $0.summaryPath = path
                $0.summaryHash = hash
            }
            fileErrors[id] = nil
        } catch {
            // The system's message can have the meeting's title in it, so it stays private in the log.
            logger.error("Could not write the summary file: \(error.localizedDescription, privacy: .private)")
            fileErrors[id] = error.localizedDescription
        }
        return true
    }

    /// After the transcript's file was written again, for a new title or a new name of a speaker: the
    /// summary's file follows its name and its first lines, unless the user edited or removed it.
    public func follow(_ id: Recording.ID, languageName: String) {
        guard let recording = library.recording(id), recording.summary != nil else {
            return
        }
        guard let path = recording.summaryPath else {
            // Never written, for a folder that was away: try again.
            export(id, languageName: languageName, force: false)
            return
        }
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: path) else {
            return
        }
        let old = URL(fileURLWithPath: path)
        let name = fileName(for: recording, languageName: languageName)
        if name != old.lastPathComponent {
            let folder = old.deletingLastPathComponent()
            let taken = files(besides: id)
            let target = name.lowercased() == old.lastPathComponent.lowercased()
                ? folder.appendingPathComponent(name)
                : FileNaming.unique(name, in: folder) { fileManager.fileExists(atPath: $0.path) || taken.contains($0.path) }
            do {
                try fileManager.moveItem(at: old, to: target)
                try library.update(id) { $0.summaryPath = target.path }
            } catch {
                logger.error("Could not rename the summary file: \(error.localizedDescription, privacy: .private)")
                return
            }
        }
        export(id, languageName: languageName, force: false)
    }

    /// Its transcript file's name with " summary" after it.
    func fileName(for recording: Recording, languageName: String) -> String {
        let transcript = recording.exportPath.map { ($0 as NSString).lastPathComponent }
            ?? transcriptFileName?(recording, languageName)
            ?? "\(recording.title).md"
        return SummaryRenderer.fileName(forTranscript: transcript, language: appLanguage)
    }

    /// The chosen folder, or the one its transcript is in. A chosen folder that was taken off the list
    /// counts as none: `Library.folder` would answer with the first one instead.
    private func folder(for recording: Recording) -> URL? {
        if let folder = library.folders.first(where: { $0.id == folderID }) {
            return folder.url
        }
        if let path = recording.exportPath {
            return URL(fileURLWithPath: path).deletingLastPathComponent()
        }
        return library.folder(recording.folderID)?.url
    }

    /// Every other file Tact wrote, transcripts and summaries: no two may share one.
    private func files(besides id: Recording.ID) -> Set<String> {
        var files = Set(library.recordings.compactMap(\.exportPath))
        files.formUnion(library.recordings.lazy.filter { $0.id != id }.compactMap(\.summaryPath))
        return files
    }
}
