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

    /// Asks a plugin, with its keys, for the summary of these values.
    public typealias Send = @Sendable (Plugin, [String: String], [PluginValue: String], SummaryRun) async
        -> Result<String, PluginFailure>

    /// Summaries being made, and ones that failed since Tact opened.
    public private(set) var states: [Recording.ID: State] = [:]
    /// When each summary being made was asked for, to say how long it has taken so far.
    public private(set) var startedAt: [Recording.ID: Date] = [:]
    /// What each summary being made is doing, where its plugin says so.
    public private(set) var steps: [Recording.ID: SummaryStep] = [:]
    /// Summaries whose file couldn't be written, and why. They are kept in Tact either way.
    public private(set) var fileErrors: [Recording.ID: String] = [:]

    /// The language of the words Tact adds to a summary's file.
    @ObservationIgnored public var appLanguage: AppLanguage = .english
    /// The rule for recordings without a meeting, with the plugin every rule falls back to: the ones in
    /// Settings.
    @ObservationIgnored public var defaultRule: @MainActor () -> SummaryRule = { SummaryRule() }
    /// Where transcripts of recordings without a meeting are saved: the folder in Settings.
    @ObservationIgnored public var transcriptFolderID: @MainActor () -> Folder.ID? = { nil }
    /// False while plugins are switched off: no rule asks for anything then.
    @ObservationIgnored public var isEnabled: @MainActor () -> Bool = { true }
    /// False while Tact records or transcribes: a summary by a model on this Mac waits for that.
    @ObservationIgnored public var macIsFree: @MainActor () -> Bool = { true }
    /// The glossary's words, as the user wants them written.
    @ObservationIgnored public var glossary: @MainActor () -> [String] = { [] }
    /// The name of a recording's language, from its code.
    @ObservationIgnored public var languageName: @MainActor (String) -> String = { $0 }
    /// A summary that was asked for came back without one: the app says so outside the window too.
    @ObservationIgnored public var onFailure: (@MainActor (Recording.ID, Plugin, PluginFailure) -> Void)?
    /// The name a recording's transcript file gets while it has none.
    @ObservationIgnored public var transcriptFileName: (@MainActor (Recording, String) -> String)?
    @ObservationIgnored private let library: Library
    @ObservationIgnored private let secrets: any PluginSecrets
    @ObservationIgnored private let exporter: TranscriptExporter
    @ObservationIgnored private let send: Send
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let removeFile: @Sendable (URL) throws -> URL?
    @ObservationIgnored private var running: [Recording.ID: Task<Void, Never>] = [:]
    /// Which of its summaries each one being made is: a step told by an earlier one is not its own.
    @ObservationIgnored private var runs: [Recording.ID: UUID] = [:]
    /// The plugin each one being made was asked of.
    @ObservationIgnored private var asked: [Recording.ID: Plugin.ID] = [:]
    /// Held while the Mac has to stay awake for a summary.
    @ObservationIgnored private(set) var activity: (any NSObjectProtocol)?
    @ObservationIgnored private let logger = Logger(subsystem: "Kryptic.Tact", category: "Summary")

    public init(
        library: Library,
        secrets: any PluginSecrets,
        exporter: TranscriptExporter = TranscriptExporter(),
        now: @escaping @Sendable () -> Date = { Date() },
        removeFile: @escaping @Sendable (URL) throws -> URL? = ProcessingQueue.trash,
        send: @escaping Send = { await $0.summarize(secrets: $1, values: $2, run: $3) }
    ) {
        self.library = library
        self.secrets = secrets
        self.exporter = exporter
        self.now = now
        self.removeFile = removeFile
        self.send = send
    }

    /// Sends the recording to the plugin. Only a plugin that passed its test and is on gets anything.
    public func summarize(_ id: Recording.ID, with plugin: Plugin, languageName: String) {
        ask(id, plugin, byRule: false, languageName: languageName)
    }

    private func ask(_ id: Recording.ID, _ plugin: Plugin, byRule: Bool, languageName: String) {
        guard plugin.isReady, running[id] == nil, let recording = library.recording(id), let result = recording.result else {
            return
        }
        let values = SummaryRenderer.values(for: recording, result: result, names: library.names, languageName: languageName,
                                            meetingName: meeting(of: recording)?.name, terms: glossary(), language: appLanguage)
        let keys = secrets.values(of: plugin.id)
        // Asked for by hand, the rule has nothing left to wait for. What the rule asked for itself waits
        // until it is answered, so quitting Tact meanwhile doesn't lose it.
        if !byRule {
            stopWaiting(id)
        }
        states[id] = .making(plugin.name)
        asked[id] = plugin.id
        startedAt[id] = now()
        let current = UUID()
        runs[id] = current
        // Through a stream, so steps are shown in the order they were told.
        let (told, progress) = AsyncStream.makeStream(of: SummaryStep?.self)
        let run = SummaryRun(progress: { progress.yield($0) }, macIsFree: { @MainActor [weak self] in self?.macIsFree() ?? true })
        Task {
            for await step in told where runs[id] == current {
                steps[id] = step
                stayAwake()
            }
        }
        running[id] = Task { [send] in
            let answer = await send(plugin, keys, values, run)
            progress.finish()
            // Its files may have been moved while it wasn't open.
            await library.findFiles(of: id)
            if !Task.isCancelled {
                finish(id, plugin: plugin, answer, languageName: languageName)
            }
        }
        stayAwake()
    }

    /// The Mac doesn't fall asleep while a summary is being made, but it may while all there are wait for
    /// something else. One in line for Codex or Claude Code counts: the one before it is being made.
    private func stayAwake() {
        let isMaking = asked.keys.contains { steps[$0] != .waiting }
        if isMaking, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Summarizing a meeting")
        } else if !isMaking, let held = activity {
            ProcessInfo.processInfo.endActivity(held)
            activity = nil
        }
    }

    /// Stops waiting for the plugin. What it already received can't be taken back.
    public func cancel(_ id: Recording.ID) {
        running[id]?.cancel()
        clear(id)
        states[id] = nil
        stopWaiting(id)
    }

    /// Puts a failure away, back to what was there before.
    public func dismiss(_ id: Recording.ID) {
        if case .failed = states[id] {
            states[id] = nil
        }
    }

    /// It is no longer being made.
    private func clear(_ id: Recording.ID) {
        running[id] = nil
        runs[id] = nil
        asked[id] = nil
        startedAt[id] = nil
        steps[id] = nil
        stayAwake()
    }

    private func finish(_ id: Recording.ID, plugin: Plugin, _ answer: Result<String, PluginFailure>, languageName: String) {
        clear(id)
        states[id] = nil
        // Deleted meanwhile: there is nothing to say about it.
        guard let recording = library.recording(id) else {
            return
        }
        switch answer {
        case .failure(let failure):
            states[id] = .failed(failure, plugin: plugin.id)
            stopWaiting(id)
            onFailure?(id, plugin, failure)
        case .success(let text):
            let summary = MeetingSummary(text: text, pluginID: plugin.id, pluginName: plugin.name, createdAt: now())
            let folder = place(of: recording)
            do {
                try library.update(id) {
                    $0.summary = summary
                    $0.summaryFolderID = folder
                    $0.summaryWaiting = nil
                }
            } catch {
                // What a rule asked for goes on waiting, so it is asked for again.
                logger.error("Could not save a summary: \(error.localizedDescription, privacy: .public)")
                states[id] = .failed(.notSaved, plugin: plugin.id)
                onFailure?(id, plugin, .notSaved)
                return
            }
            if !export(id, languageName: languageName) {
                // Made again over a file that was edited outside Tact: keep theirs, give the new one its own file.
                saveAgain(id, languageName: languageName)
            }
        }
    }

    /// The folder a new summary goes to. Made again, it stays where it is; the first one follows its rule,
    /// unless the user kept this transcript in Tact though others like it go to a folder.
    private func place(of recording: Recording) -> Folder.ID? {
        guard recording.summary == nil, recording.summaryFolderID == nil else {
            return recording.summaryFolderID
        }
        let usual = recording.meetingID == nil ? transcriptFolderID() : meeting(of: recording)?.folderID
        if recording.folderID == nil, recording.exportPath == nil, library.folder(usual) != nil {
            return nil
        }
        return library.folder(rule(for: recording).folderID)?.id
    }

    /// Writes (or rewrites) the summary's file. Returns false if the file was edited, renamed or moved
    /// outside Tact: it is left as it is. One that is gone isn't made again. One that can't be written
    /// is noted in `fileErrors`. One without a folder is only in Tact.
    @discardableResult
    public func export(_ id: Recording.ID, languageName: String) -> Bool {
        guard let recording = library.recording(id), let summary = recording.summary else {
            return true
        }
        let markdown = SummaryRenderer.markdown(for: recording, summary: summary, names: library.names, languageName: languageName,
                                                language: appLanguage)
        do {
            let outcome = try exporter.write(TranscriptExporter.marked(markdown, FileKind.summary.mark(id)),
                                             over: recording.summaryPath, hash: recording.summaryHash,
                                             bookmark: recording.summaryBookmark,
                                             fileName: fileName(for: recording, languageName: languageName),
                                             folder: library.folder(recording.summaryFolderID)?.url, taken: files(besides: id))
            switch outcome {
            case .written(let path, let hash):
                try library.update(id) {
                    $0.summaryPath = path
                    $0.summaryHash = hash
                    $0.summaryBookmark = FileFinder.bookmark(for: path)
                }
            case .leftAlone(let path):
                if path != recording.summaryPath {
                    // Renamed or moved since: point to it there, and leave it.
                    try library.update(id) {
                        $0.summaryPath = path
                        $0.summaryHash = nil
                        $0.summaryBookmark = FileFinder.bookmark(for: path)
                    }
                }
                return false
            case .missing, .inTact:
                break
            }
            fileErrors[id] = nil
        } catch {
            // The system's message can have the meeting's title in it, so it stays private in the log.
            logger.error("Could not write the summary file: \(error.localizedDescription, privacy: .private)")
            fileErrors[id] = error.localizedDescription
        }
        return true
    }

    /// Writes a new file for the summary: its file is gone, or was left to someone else. The file it had,
    /// if any, is no longer Tact's.
    @discardableResult
    public func saveAgain(_ id: Recording.ID, languageName: String) -> Bool {
        try? forgetFile(of: id)
        return export(id, languageName: languageName)
    }

    /// After the transcript was saved again, for a new title or a new name of a speaker: the
    /// summary's file follows its name and its first lines, unless it was edited, renamed, moved or
    /// removed outside Tact.
    public func follow(_ id: Recording.ID, languageName: String) {
        guard let recording = library.recording(id), recording.summary != nil else {
            return
        }
        guard let path = recording.summaryPath else {
            // Only in Tact, or never written for a folder that was away: try again.
            export(id, languageName: languageName)
            return
        }
        guard TranscriptExporter.owns(path, hash: recording.summaryHash) else {
            return
        }
        let old = URL(fileURLWithPath: path)
        do {
            try move(old, of: recording, to: old.deletingLastPathComponent(), languageName: languageName)
        } catch {
            logger.error("Could not rename the summary file: \(error.localizedDescription, privacy: .private)")
            return
        }
        export(id, languageName: languageName)
    }

    /// After its transcript moved to another meeting: the summary's file goes to the folder of the new
    /// meeting's rule, if it has one, under the transcript's new name, unless it was edited, renamed or
    /// moved outside Tact or that folder is away. A recording without a summary follows the new meeting's rule from now on.
    public func moved(_ id: Recording.ID, languageName: String) {
        guard let recording = library.recording(id) else {
            return
        }
        guard recording.summary != nil else {
            try? library.update(id) { $0.summaryFolderID = nil }
            if recording.summaryWaiting == true {
                check(id)
            } else {
                transcribed(id)
            }
            return
        }
        let isOurs = recording.summaryPath == nil || TranscriptExporter.owns(recording.summaryPath, hash: recording.summaryHash)
        // Without a meeting nobody asked for it to go anywhere: like the transcript, it stays.
        if isOurs, recording.meetingID != nil, let folder = library.folder(rule(for: recording).folderID),
           FileManager.default.fileExists(atPath: folder.path) {
            save(id, in: folder.id, languageName: languageName)
        }
        follow(id, languageName: languageName)
    }

    /// Saves the summary in another folder, or only in Tact (nil). The file goes along, or to the Trash;
    /// one that was edited, renamed or moved outside Tact stays, and the folder gets a new one.
    public func save(_ id: Recording.ID, in folderID: Folder.ID?, languageName: String) {
        guard let recording = library.recording(id), recording.summary != nil else {
            return
        }
        let isOurs = TranscriptExporter.owns(recording.summaryPath, hash: recording.summaryHash)
        do {
            if let folder = library.folder(folderID) {
                if !folder.holds(recording.summaryPath) {
                    if isOurs, let path = recording.summaryPath {
                        try move(URL(fileURLWithPath: path), of: recording, to: folder.url, languageName: languageName)
                    } else {
                        try forgetFile(of: id)
                    }
                }
                try library.update(id) { $0.summaryFolderID = folder.id }
                export(id, languageName: languageName)
            } else if folderID == nil {
                try forgetFile(of: id)
                try library.update(id) { $0.summaryFolderID = nil }
                fileErrors[id] = nil
                if isOurs, let path = recording.summaryPath {
                    trash(path)
                }
            }
        } catch {
            logger.error("Could not save the summary elsewhere: \(error.localizedDescription, privacy: .private)")
            fileErrors[id] = error.localizedDescription
        }
    }

    /// Writes the files that couldn't be written before, as `ProcessingQueue.saveMissingFiles` does.
    public func saveMissingFiles() {
        for recording in library.recordings where recording.hasSummary && recording.summaryFolderID != nil && recording.summaryPath == nil {
            export(recording.id, languageName: languageName(recording.language))
        }
    }

    private func trash(_ path: String) {
        do {
            _ = try removeFile(URL(fileURLWithPath: path))
        } catch {
            logger.error("Could not move a summary file to the Trash: \(error.localizedDescription, privacy: .private)")
        }
    }

    private func move(_ old: URL, of recording: Recording, to folder: URL, languageName: String) throws {
        guard FileManager.default.fileExists(atPath: folder.path) else {
            throw TranscriptExporter.Failure.missingFolder(folder.lastPathComponent)
        }
        try FileNaming.move(old, named: fileName(for: recording, languageName: languageName), to: folder,
                            taken: files(besides: recording.id)) { file in
            try library.update(recording.id) {
                $0.summaryPath = file.path
                $0.summaryBookmark = FileFinder.bookmark(for: file.path)
            }
        }
    }

    /// The file it had, if any, is no longer Tact's.
    private func forgetFile(of id: Recording.ID) throws {
        try library.update(id) {
            $0.summaryPath = nil
            $0.summaryHash = nil
            $0.summaryBookmark = nil
        }
    }

    /// Its transcript file's name with " summary" after it. A file that is gone, or was changed outside
    /// Tact, keeps an old name: the summary goes by the one a new file would get.
    public func fileName(for recording: Recording, languageName: String) -> String {
        let transcript = recording.exportPath.flatMap {
            TranscriptExporter.owns($0, hash: recording.exportHash) ? ($0 as NSString).lastPathComponent : nil
        } ?? transcriptFileName?(recording, languageName)
            ?? "\(recording.title).md"
        return SummaryRenderer.fileName(forTranscript: transcript, language: appLanguage)
    }

    // MARK: Rules

    private func meeting(of recording: Recording) -> Meeting? {
        recording.meetingID.flatMap { id in library.meetings.first { $0.id == id } }
    }

    /// The rule a recording follows: its meeting's, or the one for recordings without a meeting. The
    /// plugin a meeting leaves to Settings is filled in from there.
    public func rule(for recording: Recording) -> SummaryRule {
        let standard = defaultRule()
        guard let meeting = meeting(of: recording) else {
            return standard
        }
        var rule = meeting.summaryRule ?? SummaryRule()
        // A plugin that was deleted since is no choice any more.
        if !library.plugins.contains(where: { $0.id == rule.pluginID }) {
            rule.pluginID = standard.pluginID
        }
        return rule
    }

    /// The plugin its rule names, if that passed its test and is on. A meeting's own plugin that is off
    /// is never replaced by another one: that would send the meeting where it wasn't meant to go.
    public func plugin(for recording: Recording) -> Plugin? {
        plugin(for: recording, where: \.isReady)
    }

    private func plugin(for recording: Recording, where canBeAsked: (Plugin) -> Bool) -> Plugin? {
        if let chosen = meeting(of: recording)?.summaryRule?.pluginID, let plugin = library.plugins.first(where: { $0.id == chosen }) {
            return canBeAsked(plugin) ? plugin : nil
        }
        let plugins = library.plugins.filter(canBeAsked)
        return plugins.first { $0.id == defaultRule().pluginID } ?? plugins.first
    }

    /// What a recording still lacks before "when ready" asks for its summary.
    public func needs(of recording: Recording) -> [SummaryNeed] {
        SummaryNeed.needs(of: recording, wait: rule(for: recording).wait, names: library.names)
    }

    /// A recording got its first transcript: from now on its rule may ask for the summary. Nothing
    /// starts to wait while plugins are off or no plugin could be asked, so switching plugins on later
    /// never sends old meetings anywhere.
    public func transcribed(_ id: Recording.ID) {
        guard isEnabled(), let recording = library.recording(id), recording.summary == nil,
              let result = recording.result, Transcript.hasSpeech(result),
              rule(for: recording).auto != .manual, plugin(for: recording) != nil else {
            return
        }
        try? library.update(id) { $0.summaryWaiting = true }
        check(id)
    }

    /// Asks for the summary of a recording that waits for it, once nothing it waits for is missing.
    /// Each recording is asked about once, or again at launch if Tact quit before the answer: making it
    /// again is up to the user.
    public func check(_ id: Recording.ID) {
        guard let recording = library.recording(id), recording.summaryWaiting == true else {
            return
        }
        let rule = rule(for: recording)
        // Transcribed again and silent after all: there is nothing to send. Without a plugin that is switched
        // on it ends too, so switching one on later sends no old meetings. One that only has to pass its test
        // again is waited for.
        guard recording.summary == nil, let result = recording.result, Transcript.hasSpeech(result),
              rule.auto != .manual, plugin(for: recording, where: \.isOn) != nil else {
            stopWaiting(id)
            return
        }
        guard isEnabled(), running[id] == nil, let plugin = plugin(for: recording) else {
            return
        }
        if rule.auto == .whenReady, !needs(of: recording).isEmpty {
            return
        }
        ask(id, plugin, byRule: true, languageName: languageName(recording.language))
    }

    /// After a rule changed, or at launch: every recording that waits is looked at again.
    public func checkWaiting() {
        for recording in library.recordings where recording.summaryWaiting == true {
            check(recording.id)
        }
    }

    /// The user doesn't want this one summarized by itself after all.
    public func stopWaiting(_ id: Recording.ID) {
        if library.recording(id)?.summaryWaiting == true {
            try? library.update(id) { $0.summaryWaiting = nil }
        }
    }

    /// A plugin was changed, tested or deleted; `old` is how it was. One that can't be asked any more stops
    /// what was asked of it, and ends the wait of what its rule names it for once it is off or gone. One
    /// that can be asked from now on is asked for what waits for it. A new name or text changes nothing.
    public func pluginChanged(from old: Plugin) {
        let plugin = library.plugins.first { $0.id == old.id }
        guard plugin == nil || plugin?.isReady != old.isReady else {
            return
        }
        if plugin?.isReady != true {
            for (id, pluginID) in asked where pluginID == old.id {
                cancel(id)
            }
        }
        if plugin?.isOn != true {
            for recording in library.recordings where recording.summaryWaiting == true {
                if (meeting(of: recording)?.summaryRule?.pluginID ?? defaultRule().pluginID) == old.id {
                    stopWaiting(recording.id)
                }
            }
        }
        checkWaiting()
    }

    /// Plugins were switched off: nothing is being made or waits for a summary any more, and switching them
    /// on again doesn't bring that back.
    public func stopAllWaiting() {
        for id in asked.keys {
            cancel(id)
        }
        for recording in library.recordings where recording.summaryWaiting == true {
            stopWaiting(recording.id)
        }
    }

    /// Every other file Tact wrote, transcripts and summaries: no two may share one.
    private func files(besides id: Recording.ID) -> Set<String> {
        var files = Set(library.recordings.compactMap(\.exportPath))
        files.formUnion(library.recordings.lazy.filter { $0.id != id }.compactMap(\.summaryPath))
        return files
    }
}
