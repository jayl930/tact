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

    public private(set) var current: Current?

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
    @ObservationIgnored public let library: Library
    @ObservationIgnored private let engine: any Engine
    @ObservationIgnored private let exporter: TranscriptExporter
    /// Nil while no model is ready: recordings then stay queued until `kick()` is called again.
    @ObservationIgnored let context: @MainActor () -> Context?
    /// Whether live text can be why the helper crashed just now, see `LiveTranscript.explainsCrash`.
    @ObservationIgnored public var liveExplainsCrash: @MainActor () -> Bool = { false }
    @ObservationIgnored let now: @Sendable () -> Date
    @ObservationIgnored let removeFile: @Sendable (URL) throws -> URL?
    @ObservationIgnored var worker: Task<Void, Never>?
    /// The recording the worker is on, set as soon as it starts (before `current`).
    @ObservationIgnored var working: Recording.ID?
    @ObservationIgnored private var retryTimer: Task<Void, Never>?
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
        self.now = now
        self.removeFile = removeFile
        self.context = context
    }

    public var waitingCount: Int {
        library.recordings.filter { $0.status == .queued }.count
    }

    /// The recording that waits for the user to say which meeting it was; see `hold`.
    public internal(set) var held: Recording.ID?

    /// Call once at launch. Starting the Mac again counts as a return, like waking it.
    public func start() throws {
        for recording in library.recordings {
            if let recovered = QueuePolicy.recoverAfterLaunch(recording) {
                try library.save(recovered)
            }
        }
        userIsBack()
    }

    /// The Mac woke, its display did, or it was unlocked: run everything that waited for "On return".
    public func userIsBack() {
        try? promote { $0.status == .waiting && $0.waitReason == .onReturn }
    }

    /// Transcribe (or transcribe again) one recording now, if its audio is still there.
    public func transcribeNow(_ id: Recording.ID) {
        try? promote { $0.id == id && !$0.audioDeleted && [.waiting, .queued, .failed, .done].contains($0.status) }
    }

    /// Stops a running or queued transcription. The recording then waits for Transcribe; one that
    /// already had a transcript keeps it.
    public func stop(_ id: Recording.ID) {
        if working == id {
            worker?.cancel()
            return
        }
        try? library.update(id) {
            // Processing without a worker: its end couldn't be saved, say on a full disk.
            guard $0.status == .queued || $0.status == .processing else {
                return
            }
            Self.markStopped(&$0)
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

    /// `uncount` gives back the attempt a stopped job used, since stopping isn't a failure.
    private static func markStopped(_ recording: inout Recording, uncount: Bool = false) {
        if uncount {
            recording.attempts = max(0, recording.attempts - 1)
        }
        let finished = recording.transcribed
        recording.status = finished ? .done : .waiting
        recording.waitReason = finished ? nil : .manual
        recording.nextAttemptAt = nil
        recording.lastError = nil
    }

    private func promote(_ matches: (Recording) -> Bool) throws {
        for recording in library.recordings where matches(recording) {
            try library.update(recording.id) {
                $0.status = .queued
                $0.waitReason = nil
                $0.nextAttemptAt = nil
                $0.attempts = 0
            }
        }
        kick()
    }

    /// Starts the worker if it is idle and something is due.
    public func kick() {
        guard worker == nil, let context = context() else {
            return
        }
        guard let next = QueuePolicy.next(in: library.recordings, now: now()) else {
            scheduleRetryWake()
            return
        }
        working = next.id
        if held == next.id {
            held = nil
        }
        worker = Task { [weak self] in
            let saved = await self?.process(next.id, context: context) ?? false
            self?.worker = nil
            self?.working = nil
            if saved {
                self?.kick()
            } else {
                self?.kick(after: 30)
            }
        }
    }

    private func kick(after seconds: Double) {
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
        let due = library.recordings.compactMap { $0.status == .queued ? $0.nextAttemptAt : nil }.min()
        guard let due else {
            return
        }
        kick(after: max(1, due.timeIntervalSince(now())))
    }

    /// False when the library couldn't be written (a full disk, say): the same recording is still next
    /// then, so the queue has to wait a little.
    private func process(_ id: Recording.ID, context: Context) async -> Bool {
        guard let recording = library.recording(id) else {
            return true
        }
        do {
            try library.update(id) {
                $0.status = .processing
                $0.attempts += 1
                $0.lastError = nil
            }
        } catch {
            logger.error("Could not mark processing: \(error.localizedDescription, privacy: .public)")
            return false
        }
        current = Current(recordingID: id, progress: EngineProgress(stage: .loading, fraction: 0))

        let named = namedVoices(in: recording)
        let expected = library.expectedPeople(in: recording)
        let job = EngineJob.transcribeMeeting(MeetingJob(
            tracks: library.boundedTracks(of: recording),
            language: recording.languageToHear,
            fallbackLanguage: recording.languageToHear == SpokenLanguage.auto ? appLanguage.rawValue : nil,
            modelID: context.modelID,
            modelDirectory: context.modelDirectory,
            encoderDirectory: context.encoderDirectory,
            voiceprints: library.voiceprints + named,
            expectedPeople: expected.isEmpty ? [] : expected + named.map(\.personID),
            hotwords: context.usesHotwords ? hotwords(attendees: recording.attendeeIDs, words: context.words) : [],
            sharesEngine: context.isLiveOn
        ))

        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Transcribing a meeting")
        defer {
            ProcessInfo.processInfo.endActivity(activity)
            current = nil
        }

        do {
            let result = try await engine.run(job) { [weak self] progress in
                Task { @MainActor in
                    self?.current?.progress = progress
                }
            }
            guard case .meeting(var meeting) = result else {
                throw EngineError.failed("Unexpected engine result.")
            }
            for index in meeting.speakers.indices where named.contains(where: { $0.personID == meeting.speakers[index].personID }) {
                meeting.speakers[index].named = true
            }
            // Its file may have been moved while it wasn't open.
            await library.findFiles(of: id)
            meeting = matchMoved(meeting, in: id, expected: expected, named: named)
            meeting = settleVoices(meeting, of: id, replacing: recording.result)
            try finish(id, with: context.terms.apply(to: meeting), languageName: context.languageName)
        } catch is CancellationError, EngineError.cancelled {
            try? library.update(id) { Self.markStopped(&$0, uncount: true) }
        } catch where Task.isCancelled {
            // Stopped while the engine was failing anyway: still a stop, so it doesn't start again.
            try? library.update(id) { Self.markStopped(&$0, uncount: true) }
        } catch {
            failed(id, with: error)
        }
        return true
    }

    private func failed(_ id: Recording.ID, with error: any Error) {
        logger.error("Job failed: \(error.localizedDescription, privacy: .public)")
        let now = now()
        if (error as? EngineError) == .crashed, liveExplainsCrash() {
            // Not this transcription's fault, so it costs no attempt. It lets live text begin again first.
            try? library.update(id) {
                $0.status = .queued
                $0.attempts = max(0, $0.attempts - 1)
                $0.nextAttemptAt = now.addingTimeInterval(10)
            }
            return
        }
        let final = (error as? EngineError) == .unreadableAudio
        var gaveUp = false
        try? library.update(id) {
            $0 = QueuePolicy.afterFailure($0, error: error.localizedDescription, final: final, now: now)
            gaveUp = $0.status != .queued
        }
        if gaveUp {
            onFailure?(id, error.localizedDescription)
        }
    }

    /// The voices the user named in the transcript being replaced, so transcribing again keeps the names.
    private func namedVoices(in recording: Recording) -> [Voiceprint] {
        guard let result = recording.result else {
            return []
        }
        return result.speakers.compactMap { speaker in
            guard speaker.named == true, let person = speaker.personID, library.person(person) != nil else {
                return nil
            }
            return Voiceprint(personID: person, embedding: speaker.embedding, embeddingModelID: result.embeddingModelID)
        }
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

    /// Saves the transcript, with the language and the mode it turned out to be in, then its file.
    private func finish(_ id: Recording.ID, with result: MeetingResult, languageName name: (String) -> String) throws {
        guard let before = library.recording(id) else {
            return
        }
        let language = SpokenLanguage.settled(before.languageToHear, in: result, fallback: appLanguage)
        let languageName = name(language)
        defer { onChange?(id, before.result == nil) }
        try library.update(id) {
            $0.result = result
            $0.language = language
            $0.detectsLanguage = before.languageToHear == SpokenLanguage.auto
            $0.mode = before.settledMode(in: result)
            $0.modelUsed = result.modelID
            $0.status = .done
            $0.attempts = 0
            $0.nextAttemptAt = nil
            $0.lastError = nil
        }
        if !export(id, languageName: languageName) {
            // Transcribed again over a file that was edited outside Tact: keep theirs, give the new one its own file.
            try saveAgain(id, languageName: languageName)
        }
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

    /// Writes the files that couldn't be written before: the drive may be back, or a folder that was
    /// taken off the list.
    public func saveMissingFiles(languageName: (String) -> String) {
        for recording in library.recordings where recording.fileNotSaved
            || recording.status == .done && recording.transcribed && recording.folderID != nil && recording.exportPath == nil {
            export(recording.id, languageName: languageName(recording.language))
        }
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
        /// Live text can be made while a transcription runs, so that lets a recording meanwhile have its turns.
        public var isLiveOn: Bool

        public init(
            modelID: String,
            modelDirectory: String,
            encoderDirectory: String? = nil,
            languageName: @escaping @Sendable (String) -> String,
            terms: TermReplacements = TermReplacements(),
            words: [String] = [],
            usesHotwords: Bool = false,
            isLiveOn: Bool = false
        ) {
            self.modelID = modelID
            self.modelDirectory = modelDirectory
            self.encoderDirectory = encoderDirectory
            self.languageName = languageName
            self.terms = terms
            self.words = words
            self.usesHotwords = usesHotwords
            self.isLiveOn = isLiveOn
        }
    }
}
