import Foundation
import Observation
import os
import TactEngineKit

/// Runs transcription jobs one at a time, in the background, independent of recording.
@MainActor
@Observable
public final class ProcessingQueue {
    public struct Current: Equatable, Sendable {
        public var recordingID: UUID
        public var progress: EngineProgress
    }

    /// How far the recording that is being transcribed is, to show. It comes and goes together with `working`.
    public internal(set) var current: Current?
    /// The recording the worker is on. It goes from one to the next in one step while another is due, so nil means that
    /// nothing is being transcribed, nor about to be.
    public internal(set) var working: Recording.ID?

    /// The language of the words Tact adds to transcript files ("Speaker 1", "People").
    @ObservationIgnored public var appLanguage: AppLanguage = .english
    /// How files of recordings without a meeting are named; a meeting's own pieces win.
    @ObservationIgnored public var defaultFileName = FileNameTemplate.standard
    /// Called after a transcript was saved, whatever became of its file, with the language's name: its
    /// summary's file follows.
    @ObservationIgnored public var onExport: (@MainActor (Recording.ID, String) -> Void)?
    /// Called when a recording got its first transcript (true), and after its title or a speaker's
    /// name changed (false): its summary may have waited for that.
    @ObservationIgnored public var onChange: (@MainActor (Recording.ID, Bool) -> Void)?
    /// Called after a recording moved to another meeting, with the language's name: its summary's file
    /// moves with the transcript's, and the new meeting's rule may ask for a summary.
    @ObservationIgnored public var onMeetingChange: (@MainActor (Recording.ID, String) -> Void)?
    /// Called when a recording is given up, with the reason: no more tries come by themselves.
    @ObservationIgnored public var onFailure: (@MainActor (Recording.ID, String) -> Void)?
    /// Called once for a finished transcript that can't be saved for now, on a full disk say. It is kept, and
    /// tried again until it can be.
    @ObservationIgnored public var onUnsaved: (@MainActor (Recording.ID) -> Void)?
    /// Called when a recording was stopped and the library didn't take how it ended: that waits until it can, or is
    /// refused, perhaps only after it waited.
    @ObservationIgnored public var onUnsavedEnd: (@MainActor (Writing) -> Void)?
    /// Called once a recording that was cut short, as Tact quit in the middle of it, is saved as one that is over, with
    /// what it was before. On a full disk that isn't at launch.
    @ObservationIgnored public var onRecovered: (@MainActor (Recording) -> Void)?
    @ObservationIgnored public let library: Library
    @ObservationIgnored let engine: any Engine
    @ObservationIgnored private let exporter: TranscriptExporter
    /// Nil while no model is ready: recordings then stay queued until `kick()` is called again.
    @ObservationIgnored let context: @MainActor () -> Context?
    /// Whether live text can be why the helper crashed just now, see `LiveTranscript.explainsCrash`.
    @ObservationIgnored public var liveExplainsCrash: @MainActor () -> Bool = { false }
    @ObservationIgnored let now: @Sendable () -> Date
    @ObservationIgnored let removeFile: @Sendable (URL) throws -> URL?
    @ObservationIgnored var worker: Task<Void, Never>?
    @ObservationIgnored private var retryTimer: Task<Void, Never>?
    /// How long the user is asked about a recording, in seconds after they last did something at the question.
    @ObservationIgnored public var answerTime = 180.0
    @ObservationIgnored var lastAnswering = Date.distantPast
    @ObservationIgnored var holdTimer: Task<Void, Never>?
    /// Called before a recording nobody answered for is let go: what is still being typed for it is kept.
    @ObservationIgnored public var onNoAnswer: (@MainActor () -> Void)?
    /// How long to wait, in seconds, before the library is written again when that failed. Nothing tells when a full
    /// disk has room again.
    @ObservationIgnored var saveWait = 30.0
    /// What the library couldn't take yet, oldest first; see `write`.
    @ObservationIgnored var unsaved: [Unsaved] = []
    /// Recordings the library takes no change of, and another try wouldn't help: that was told, and they are left
    /// alone until they are asked for again.
    @ObservationIgnored var refused: Set<Recording.ID> = []
    /// What `saveMissingFiles` still has to write, and the task that does.
    @ObservationIgnored private var filesToSave: [Recording.ID] = []
    @ObservationIgnored private var savingFiles: Task<Void, Never>?
    /// Which folders it found away since it was last called.
    @ObservationIgnored private var awayFolders: AwayFolders
    @ObservationIgnored let logger = Logger(subsystem: "Kryptic.Tact", category: "Queue")

    public init(
        library: Library,
        engine: any Engine,
        exporter: TranscriptExporter = TranscriptExporter(),
        now: @escaping @Sendable () -> Date = { Date() },
        removeFile: @escaping @Sendable (URL) throws -> URL? = ProcessingQueue.trash,
        context: @escaping @MainActor () -> Context?
    ) {
        self.library = library
        self.engine = engine
        self.exporter = exporter
        awayFolders = AwayFolders(exporter)
        self.now = now
        self.removeFile = removeFile
        self.context = context
    }

    public var waitingCount: Int {
        library.recordings.filter { $0.status == .queued }.count
    }

    /// The recording the user is asked about, which meeting it was; see `hold`.
    public internal(set) var held: Recording.ID?

    /// Call once at launch. Starting the Mac again counts as a return, like waking it.
    public func start() {
        for recording in library.recordings where QueuePolicy.recoverAfterLaunch(recording) != nil {
            write(recording.id) {
                if let recovered = QueuePolicy.recoverAfterLaunch($0) {
                    $0 = recovered
                }
            } saved: { [weak self] in
                if recording.status == .recording {
                    self?.onRecovered?(recording)
                }
            }
        }
        userIsBack()
    }

    /// The Mac woke, its display did, or it was unlocked: run everything that waited for "On return". One that is
    /// asked about right now waits for that too, as any other does. One whose end isn't saved yet has waited all the same.
    public func userIsBack() {
        let waiting = library.recordings.filter { upcoming($0).waitsForReturn }.map(\.id)
        for id in waiting {
            write(id) {
                if $0.waitsForReturn {
                    $0.enqueue()
                }
            }
        }
        kick()
    }

    /// Transcribe (or transcribe again) one recording now, if its audio is still there. Throws when that can't be
    /// saved: nothing is transcribed then.
    public func transcribeNow(_ id: Recording.ID) throws {
        guard let recording = library.row(id), !recording.audioDeleted,
              [.waiting, .queued, .failed, .done].contains(recording.status) else {
            return
        }
        try library.update(id) { $0.enqueue() }
        // This is the last thing the person said about it.
        unsaved.removeAll { $0.id == id }
        refused.remove(id)
        if held == id {
            held = nil
        }
        kick()
    }

    /// Stops a running or queued transcription. The recording then waits for Transcribe; one that
    /// already had a transcript keeps it.
    public func stop(_ id: Recording.ID) {
        if working == id {
            worker?.cancel()
            return
        }
        write(id) {
            // Processing without a worker: the library didn't take how that ended.
            guard $0.status == .queued || $0.status == .processing else {
                return
            }
            $0.markStopped()
        }
    }

    /// Renames a recording. Its Markdown file is renamed to match, and rewritten unless the user
    /// edited it. Returns false if they did, so the caller can ask before overwriting.
    @discardableResult
    public func rename(_ id: Recording.ID, to title: String, languageName: String) throws -> Bool {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let recording = library.recording(id), recording.title != title else {
            return true
        }
        try library.update(id) { $0.title = title }
        defer { onChange?(id, false) }
        if let path = recording.exportPath, TranscriptExporter.owns(path, hash: recording.exportHash) {
            let old = URL(fileURLWithPath: path)
            var renamed = recording
            renamed.title = title
            do {
                try FileNaming.move(old, named: fileName(for: renamed, languageName: languageName),
                                    to: old.deletingLastPathComponent(), taken: files(besides: id)) { file in
                    try library.update(id) {
                        $0.exportPath = file.path
                        $0.exportBookmark = FileFinder.bookmark(for: file.path)
                    }
                }
            } catch {
                note(error, on: id)
                return true
            }
        }
        return export(id, languageName: languageName)
    }

    /// The files of all other transcripts, even ones moved away in Finder: no two may share one.
    func files(besides id: Recording.ID) -> Set<String> {
        Set(library.recordings.lazy.filter { $0.id != id }.compactMap(\.exportPath))
            .union(library.recordings.compactMap(\.summaryPath))
    }

    /// Saves what couldn't be saved yet, then starts the worker if it is idle and something is due.
    public func kick() {
        guard saveUnsaved() else {
            kick(after: saveWait)
            return
        }
        guard worker == nil, let context = context() else {
            return
        }
        guard let next = QueuePolicy.next(in: library.recordings, now: now(), except: leftOut) else {
            scheduleRetryWake()
            return
        }
        switch begin(next.id) {
        case .done:
            work(on: next.id, context)
        case .waits:
            // It is still next.
            kick(after: saveWait)
        case .refused(let reason):
            refused.insert(next.id)
            onFailure?(next.id, reason)
            kick()
        }
    }

    private func work(on id: Recording.ID, _ context: Context) {
        working = id
        current = Current(recordingID: id, progress: EngineProgress(stage: .loading, fraction: 0))
        worker = Task { [weak self] in
            let ending = await self?.process(id, context: context)
            guard let self, let ending else {
                return
            }
            // In one step: whoever goes by `working` or `current` sees no moment without work while another one is due.
            worker = nil
            working = nil
            kick()
            if ending == .transcribed {
                await writeFile(of: id, languageName: context.languageName)
            }
        }
    }

    /// Not to be started, whatever their time is: the one that is asked about until that is over, and those the
    /// library takes no change of.
    private var leftOut: Set<Recording.ID> {
        held.map { refused.union([$0]) } ?? refused
    }

    func kick(after seconds: Double) {
        retryTimer?.cancel()
        retryTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else {
                return
            }
            self?.kick()
        }
    }

    private func scheduleRetryWake() {
        retryTimer?.cancel()
        let leftOut = self.leftOut
        let due = library.recordings.filter { $0.status == .queued && !leftOut.contains($0.id) }.compactMap(\.nextAttemptAt).min()
        guard let due else {
            return
        }
        kick(after: max(1, due.timeIntervalSince(now())))
    }

    /// The attendees' names and the glossary's words, so the model spells them right. The unnamed
    /// default "Me" is no help.
    func hotwords(attendees: [Person.ID], words: [String] = []) -> [String] {
        let names = attendees.compactMap { id -> String? in
            guard let person = library.person(id), !person.isUnnamedMe else {
                return nil
            }
            let name = person.name.trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? nil : name
        }
        var all: [String] = []
        for word in names + words where !all.contains(word) {
            all.append(word)
        }
        return all
    }

    /// Writes (or rewrites) the Markdown for a finished recording. Returns false if the file was edited,
    /// renamed or moved outside Tact: it is left as it is. One that is gone isn't made again. One that
    /// can't be written is noted on the recording, and tried again by `saveMissingFiles`. A transcript
    /// without a folder is only in Tact, which is fine.
    @discardableResult
    public func export(_ id: Recording.ID, languageName: String) -> Bool {
        guard let recording = library.recording(id), let result = recording.result else {
            return true
        }
        defer { onExport?(id, languageName) }
        let markdown = TranscriptRenderer.markdown(
            for: recording,
            result: result,
            names: library.names,
            languageName: languageName,
            language: appLanguage
        )
        do {
            let outcome = try exporter.export(
                markdown: markdown,
                recording: recording,
                fileName: fileName(for: recording, languageName: languageName),
                folder: library.folder(recording.folderID)?.url,
                taken: files(besides: id)
            )
            switch outcome {
            case .written(let path, let hash):
                try library.update(id) {
                    $0.exportPath = path
                    $0.exportHash = hash
                    $0.exportBookmark = FileFinder.bookmark(for: path)
                    $0.lastError = nil
                }
            case .leftAlone(let path):
                if path != recording.exportPath {
                    // Renamed or moved since: point to it there, and leave it.
                    try library.update(id) {
                        $0.exportPath = path
                        $0.exportHash = nil
                        $0.exportBookmark = FileFinder.bookmark(for: path)
                    }
                }
                return false
            case .missing:
                break
            case .inTact:
                if recording.lastError != nil {
                    try library.update(id) { $0.lastError = nil }
                }
            }
        } catch {
            note(error, on: id)
        }
        return true
    }

    /// The name a new file of this recording gets: its meeting's pieces, or the default ones.
    public func fileName(for recording: Recording, languageName: String) -> String {
        let meeting = recording.meetingID.flatMap { id in library.meetings.first { $0.id == id } }
        let template = meeting?.fileName.map(FileNameTemplate.init(stored:)) ?? defaultFileName
        return template.fileName(for: recording, languageName: languageName, language: appLanguage)
    }

    /// The system's message has the meeting's title in it, so it stays private in the log.
    func note(_ error: any Error, on id: Recording.ID) {
        logger.error("Could not write the transcript file: \(error.localizedDescription, privacy: .private)")
        try? library.update(id) { $0.lastError = Recording.fileErrorPrefix + error.localizedDescription }
    }

    /// Writes a new file for the transcript, in its folder: its file is gone, or was left to someone else.
    /// The file it had, if any, is no longer Tact's.
    @discardableResult
    public func saveAgain(_ id: Recording.ID, languageName: String) throws -> Bool {
        try library.update(id) {
            $0.exportPath = nil
            $0.exportHash = nil
            $0.exportBookmark = nil
        }
        return export(id, languageName: languageName)
    }

    /// Names a speaker in one transcript, with all their voices, and rewrites its file.
    @discardableResult
    public func relabel(_ id: Recording.ID, speaker index: Int, as person: Person.ID?, languageName: String) throws -> Bool {
        if var result = library.recording(id)?.result, let group = result.group(of: index) {
            for position in result.speakers.indices where group.contains(result.speakers[position].index) {
                result.speakers[position].personID = person
                result.speakers[position].named = true
            }
            try library.update(id) { $0.result = result }
        }
        defer { onChange?(id, false) }
        return export(id, languageName: languageName)
    }

    /// Replaces the text of some lines (a paragraph) in one transcript and rewrites its file.
    /// Returns false if the user edited the file, as `rename` does.
    @discardableResult
    public func edit(_ id: Recording.ID, lines: [Int], text: String, languageName: String) throws -> Bool {
        guard let recording = library.recording(id), let result = recording.result,
              lines.allSatisfy(result.segments.indices.contains) else {
            return true
        }
        let edited = Transcript.edit(result, lines: lines, text: text, language: recording.language)
        guard edited != result else {
            return true
        }
        try library.update(id) { $0.result = edited }
        return export(id, languageName: languageName)
    }
}

extension Recording {
    /// It is transcribed when the user is back.
    fileprivate var waitsForReturn: Bool { status == .waiting && waitReason == .onReturn }

    /// It has a transcript and a folder, and no file there, or one that is out of date.
    fileprivate var lacksFile: Bool {
        fileNotSaved || status == .done && transcribed && folderID != nil && exportPath == nil
    }

    /// To be transcribed as soon as its turn comes.
    fileprivate mutating func enqueue() {
        status = .queued
        waitReason = nil
        nextAttemptAt = nil
        attempts = 0
    }

    /// `uncount` gives back the attempt a stopped job used, since stopping isn't a failure.
    mutating func markStopped(uncount: Bool = false) {
        if uncount {
            attempts = max(0, attempts - 1)
        }
        status = transcribed ? .done : .waiting
        waitReason = transcribed ? nil : .manual
        nextAttemptAt = nil
        lastError = nil
    }
}

extension ProcessingQueue {
    /// Writes a corrected word at those places of one transcript (Replace all) and rewrites its file.
    /// Returns false if the user edited the file, as `rename` does.
    @discardableResult
    public func replace(_ id: Recording.ID, places: [WordPlace], with correction: WordCorrection, languageName: String) throws -> Bool {
        guard let result = library.recording(id)?.result else {
            return true
        }
        return try put(id, Transcript.replacing(places, with: correction, in: result), languageName: languageName)
    }

    /// Puts back the words `replace` changed in the transcript that was `before`, and rewrites its file.
    public func undoReplace(_ id: Recording.ID, places: [WordPlace], with correction: WordCorrection, before: MeetingResult,
                            languageName: String) throws -> Bool {
        guard let result = library.recording(id)?.result else {
            return true
        }
        return try put(id, Transcript.undoing(places, with: correction, from: before, in: result), languageName: languageName)
    }

    private func put(_ id: Recording.ID, _ result: MeetingResult, languageName: String) throws -> Bool {
        guard library.recording(id)?.result != result else {
            return true
        }
        try library.update(id) { $0.result = result }
        return export(id, languageName: languageName)
    }
}

extension ProcessingQueue {
    /// What a transcription needs from the app's settings and installed models.
    public struct Context: Sendable {
        public var modelID: String
        public var modelDirectory: String
        /// Set once the Neural Engine models are prepared; nil transcribes on the GPU.
        public var encoderDirectory: String?
        public var languageName: @Sendable (String) -> String
        /// Applied to each new transcript before it is saved: what the glossary's words were heard as.
        public var terms: TermReplacements
        /// The glossary's words, favoured like the attendees' names.
        public var words: [String]
        /// Whether the model can use the attendees' names as hotwords (2B yes, Nano no).
        public var usesHotwords: Bool

        public init(
            modelID: String,
            modelDirectory: String,
            encoderDirectory: String? = nil,
            languageName: @escaping @Sendable (String) -> String,
            terms: TermReplacements = TermReplacements(),
            words: [String] = [],
            usesHotwords: Bool = false
        ) {
            self.modelID = modelID
            self.modelDirectory = modelDirectory
            self.encoderDirectory = encoderDirectory
            self.languageName = languageName
            self.terms = terms
            self.words = words
            self.usesHotwords = usesHotwords
        }
    }
}

extension ProcessingQueue {
    /// Writes the files that couldn't be written before: the drive may be back, or a folder that was taken off the
    /// list. One by one, so the app stays smooth. Called again meanwhile, the same run goes on with what is missing by
    /// then: one that failed is tried again, and none is written twice. The task ends with the last of them.
    /// One that says already why it has no file is passed over while its folder is away: nothing of it is read.
    @discardableResult
    public func saveMissingFiles(languageName: @escaping @MainActor (String) -> String) -> Task<Void, Never> {
        filesToSave = library.recordings.filter(\.lacksFile).map(\.id)
        awayFolders = AwayFolders(exporter)
        if let savingFiles {
            return savingFiles
        }
        let task = Task {
            while !filesToSave.isEmpty {
                let id = filesToSave.removeFirst()
                // It may have got its file meanwhile.
                if let recording = library.row(id), recording.lacksFile,
                   !(recording.fileNotSaved && awayFolders.contains(placeOfFile(of: recording))) {
                    export(id, languageName: languageName(recording.language))
                }
                await Task.yield()
            }
            savingFiles = nil
        }
        savingFiles = task
        return task
    }

    /// The folder its file is written in: the one it is in already, or else the one it belongs in.
    private func placeOfFile(of recording: Recording) -> String? {
        recording.exportPath.map { ($0 as NSString).deletingLastPathComponent } ?? library.folder(recording.folderID)?.path
    }

    /// After a person was renamed or deleted: puts that in their transcripts' files too, one by one so
    /// the app stays smooth. Files edited, moved or removed outside Tact are left alone.
    public func rewriteFiles(naming person: Person.ID, languageName: @escaping @MainActor (String) -> String) {
        let ids = library.recordings.filter { recording in
            recording.namedSpeakers.contains(person)
        }.map(\.id)
        Task {
            for id in ids {
                if let recording = library.recording(id) {
                    export(id, languageName: languageName(recording.language))
                }
                await Task.yield()
            }
        }
    }
}
