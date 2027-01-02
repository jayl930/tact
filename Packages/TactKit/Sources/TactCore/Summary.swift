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

    /// An answer on its way into the library.
    struct Answer {
        var summary: MeetingSummary
        /// The plugin as it was when it was asked.
        var plugin: Plugin
        /// The name of the recording's language, for the first lines of the file.
        var languageName: String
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
    /// False while Tact records or transcribes: a summary by a model on this Mac makes way for that. Each summary
    /// follows it while it is made, so what this goes by has to be observable.
    @ObservationIgnored public var macIsFree: @MainActor () -> Bool = { true }
    /// Whether this Mac has a way to the network. While it has none, what a rule wants of a plugin that needs one waits.
    /// The app calls `lookAgain` once it has one again.
    @ObservationIgnored public var isOnline: @MainActor () -> Bool = { true }
    /// How often this Mac has lost its way to the network since Tact opened.
    @ObservationIgnored public var networkLosses: @MainActor () -> Int = { 0 }
    /// Whether this recording is the one being transcribed, until its new transcript is saved and told.
    @ObservationIgnored public var isTranscribing: @MainActor (Recording.ID) -> Bool = { _ in false }
    /// The glossary's words, as the user wants them written.
    @ObservationIgnored public var glossary: @MainActor () -> [String] = { [] }
    /// The name of a recording's language, from its code.
    @ObservationIgnored public var languageName: @MainActor (String) -> String = { $0 }
    /// A summary that was asked for came back without one: the app says so outside the window too.
    @ObservationIgnored public var onFailure: (@MainActor (Recording.ID, Plugin, PluginFailure) -> Void)?
    /// The name a recording's transcript file gets while it has none.
    @ObservationIgnored public var transcriptFileName: (@MainActor (Recording, String) -> String)?
    @ObservationIgnored let library: Library
    @ObservationIgnored private let secrets: any PluginSecrets
    @ObservationIgnored let exporter: TranscriptExporter
    @ObservationIgnored private let send: Send
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let removeFile: @Sendable (URL) throws -> URL?
    @ObservationIgnored private(set) var running: [Recording.ID: Task<Void, Never>] = [:]
    /// Which of its summaries each one being made is: a step told by an earlier one is not its own.
    @ObservationIgnored private var runs: [Recording.ID: UUID] = [:]
    /// The plugin each one being made was asked of.
    @ObservationIgnored private(set) var asked: [Recording.ID: Plugin.ID] = [:]
    /// Answers the library couldn't take, because the disk is full, say. Each is kept until it is saved, and its
    /// plugin isn't asked again meanwhile. Quitting tries once more, and loses what still can't be saved.
    @ObservationIgnored private(set) var unsaved: [Recording.ID: Answer] = [:]
    /// Recordings whose rule asked once more at once, after the connection broke though the Mac had a way to the network.
    @ObservationIgnored var askedOnceMore: Set<Recording.ID> = []
    /// Recordings whose rule asked in vain for a reason that passes by itself, and the plugin it asked. That one isn't
    /// asked again until something happens that can have changed it: see `lookAgain`.
    @ObservationIgnored var held: [Recording.ID: Plugin.ID] = [:]
    /// The ones of them the user was told about, for as long as the rule wants their summary.
    @ObservationIgnored var toldHeld: Set<Recording.ID> = []
    /// How often something happened that can have changed why a plugin was asked in vain.
    @ObservationIgnored var changes = 0
    /// Recordings whose summary's file is still to be written, in this order, and what writes them.
    @ObservationIgnored var filesToWrite: [Recording.ID] = []
    @ObservationIgnored var fileWriting: Task<Void, Never>?
    /// Which folders `saveMissingFiles` found away since it was last called.
    @ObservationIgnored var awayFolders: AwayFolders
    /// How often the rule of each recording asked Ollama in vain, while it waits for Ollama to run.
    @ObservationIgnored var ollamaTries: [Recording.ID: Int] = [:]
    /// Looks whether Ollama runs by now; nil while no recording waits for that.
    @ObservationIgnored var ollamaLook: Task<Void, Never>?
    /// How long it waits before each look.
    @ObservationIgnored var ollamaPause: Duration = .seconds(60)
    /// The cheapest question there is to Ollama.
    @ObservationIgnored var ollamaRuns: @Sendable () async -> Bool = { await OllamaClient.isRunning() }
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
        awayFolders = AwayFolders(exporter)
        self.now = now
        self.removeFile = removeFile
        self.send = send
    }

    /// Sends the recording to the plugin. Only a plugin that passed its test and is on gets anything. One whose
    /// answer is here and only couldn't be saved isn't asked for another, unless it was changed since: that one is
    /// saved now.
    public func summarize(_ id: Recording.ID, with plugin: Plugin, languageName: String) {
        if running[id] == nil, let kept = unsaved[id], kept.plugin.asksAsBefore(plugin) {
            if !saveAnswer(of: id), unsaved[id] != nil {
                notSaved(id, plugin)
            }
            return
        }
        ask(id, plugin, byRule: false, languageName: languageName)
    }

    func ask(_ id: Recording.ID, _ plugin: Plugin, byRule: Bool, languageName: String) {
        guard plugin.isReady, running[id] == nil, let recording = library.recording(id), let result = recording.result else {
            return
        }
        let values = SummaryRenderer.values(for: recording, result: result, names: library.names, languageName: languageName,
                                            meetingName: meeting(of: recording)?.name, terms: glossary(), language: appLanguage)
        // Asked for by hand, the rule has nothing left to wait for. What the rule asked for itself waits
        // until it is answered, so quitting Tact meanwhile doesn't lose it.
        if !byRule {
            stopWaiting(id)
        }
        held[id] = nil
        let start = AskStart(byRule: byRule, changes: changes, losses: networkLosses())
        states[id] = .making(plugin.name)
        asked[id] = plugin.id
        startedAt[id] = now()
        let current = UUID()
        runs[id] = current
        // Through a stream, so steps are shown in the order they were told.
        let (told, progress) = AsyncStream.makeStream(of: SummaryStep?.self)
        let run = SummaryRun(progress: { progress.yield($0) },
                             macIsFree: LiveFlag(following: { [weak self] in self?.macIsFree() ?? true }))
        Task {
            for await step in told where runs[id] == current {
                steps[id] = step
                stayAwake()
            }
        }
        running[id] = Task { [send] in
            let answer: Result<String, PluginFailure>
            do throws(PluginFailure) {
                let keys = try secrets.keys(of: plugin)
                answer = await send(plugin, keys, values, run)
            } catch {
                answer = .failure(error)
            }
            progress.finish()
            guard !Task.isCancelled else {
                return
            }
            clear(id)
            states[id] = nil
            switch answer {
            case .success(let text):
                let summary = MeetingSummary(text: text, pluginID: plugin.id, pluginName: plugin.name, createdAt: now())
                await finish(id, plugin, Answer(summary: summary, plugin: plugin, languageName: languageName))
            case .failure(let failure):
                fail(id, plugin, failure, since: start)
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
        drop(id)
        unsaved[id] = nil
        stopWaiting(id)
    }

    /// It is no longer being made, and nothing is said about it. Whether its rule still wants one is another matter.
    func drop(_ id: Recording.ID) {
        running[id]?.cancel()
        clear(id)
        states[id] = nil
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

    private func fail(_ id: Recording.ID, _ plugin: Plugin, _ failure: PluginFailure, since start: AskStart) {
        // Deleted meanwhile: there is nothing to say about it.
        guard let recording = library.recording(id) else {
            return
        }
        switch outlook(after: failure, of: plugin, for: recording, since: start) {
        case .looksAgain:
            // Nothing is told: it is made by itself, and there is nothing for the user to do.
            check(id)
            return
        case .isHeld:
            held[id] = plugin.id
            states[id] = .failed(failure, plugin: plugin.id)
            if toldHeld.insert(id).inserted {
                onFailure?(id, plugin, failure)
            }
            return
        case .isOver:
            break
        }
        states[id] = .failed(failure, plugin: plugin.id)
        let tries = failure == .model(.ollamaNotRunning) ? waitForOllama(recording) : 0
        if tries == 0 {
            stopWaiting(id)
        }
        // Said once, for as long as it waits for Ollama.
        if tries < 2 {
            onFailure?(id, plugin, failure)
        }
    }

    // MARK: Saving

    /// Saves an answer that just came, or keeps it until it can be saved.
    private func finish(_ id: Recording.ID, _ plugin: Plugin, _ answer: Answer) async {
        // Deleted meanwhile: there is nothing to say about it.
        guard let recording = library.recording(id) else {
            return
        }
        guard store(answer, for: recording) else {
            unsaved[id] = answer
            notSaved(id, plugin)
            return
        }
        await writeFile(of: id, languageName: answer.languageName)
    }

    private func notSaved(_ id: Recording.ID, _ plugin: Plugin) {
        states[id] = .failed(.notSaved, plugin: plugin.id)
        onFailure?(id, plugin, .notSaved)
    }

    /// Saves the answers the library couldn't take when they came. Nothing says that there is room again, so
    /// this is tried whenever a recording changes, the Mac wakes or the user asks. Said once, when it came.
    func saveAnswers() {
        for id in Array(unsaved.keys) where running[id] == nil {
            saveAnswer(of: id)
        }
    }

    /// False when there is none any more, or the library still can't take it.
    @discardableResult
    private func saveAnswer(of id: Recording.ID) -> Bool {
        guard let answer = unsaved[id], let recording = library.recording(id) else {
            unsaved[id] = nil
            return false
        }
        guard store(answer, for: recording) else {
            return false
        }
        states[id] = nil
        Task { await writeFile(of: id, languageName: answer.languageName) }
        return true
    }

    /// Transcribed again: an answer that isn't saved yet is about the transcript before.
    func forgetAnswer(of id: Recording.ID) {
        unsaved[id] = nil
        if case .failed(.notSaved, _) = states[id] {
            states[id] = nil
        }
    }

    /// Tact quits, which loses the answers that still aren't saved. Their files are written here and now: nothing that is
    /// left for later gets its turn any more.
    public func saveBeforeQuitting() {
        for (id, answer) in unsaved where saveAnswer(of: id) {
            export(id, languageName: answer.languageName)
        }
    }

    /// Puts an answer in the library. False when that can't be written.
    private func store(_ answer: Answer, for recording: Recording) -> Bool {
        let id = recording.id
        let folder = place(of: recording)
        do {
            try library.update(id) {
                $0.summary = answer.summary
                $0.summaryFolderID = folder
                $0.summaryWaiting = nil
            }
        } catch {
            logger.error("Could not save a summary: \(error.localizedDescription, privacy: .public)")
            return false
        }
        unsaved[id] = nil
        forgetTries(of: id)
        return true
    }

    /// Writes the file of a summary that was just saved. Its files may have been moved while it wasn't open, and
    /// looking for them can mean reading every folder: by then the summary is safe in the library.
    private func writeFile(of id: Recording.ID, languageName: String) async {
        await library.findFiles(of: id)
        if !export(id, languageName: languageName) {
            // Made again over a file that was edited outside Tact: keep theirs, give the new one its own file.
            saveAgain(id, languageName: languageName)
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

    /// Saves the summary in another folder, or only in Tact (nil). The file goes along, or to the Trash;
    /// one that was edited, renamed or moved outside Tact stays, and the folder gets a new one.
    public func save(_ id: Recording.ID, in folderID: Folder.ID?, languageName: String) {
        guard let recording = library.recording(id), recording.summary != nil else {
            return
        }
        let isOurs = TranscriptExporter.owns(recording.summaryPath, hash: recording.summaryHash)
        do {
            // Only in iCloud it can't be told whether it is still Tact's. Taken for someone else's, it would get a second file.
            if recording.summaryHash != nil, let path = recording.summaryPath, FileFinder.isOnlyInCloud(path) {
                FileFinder.download(path)
                throw TranscriptExporter.Failure.onlyInCloud
            }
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

    /// Every other file Tact wrote, transcripts and summaries: no two may share one.
    private func files(besides id: Recording.ID) -> Set<String> {
        var files = Set(library.recordings.compactMap(\.exportPath))
        files.formUnion(library.recordings.lazy.filter { $0.id != id }.compactMap(\.summaryPath))
        return files
    }
}

private extension Plugin {
    /// Whether `other` is this plugin and would be asked for the same in the same way.
    func asksAsBefore(_ other: Plugin) -> Bool {
        id == other.id && text == other.text && !other.needsTest(after: self) && alli == other.alli
    }
}
