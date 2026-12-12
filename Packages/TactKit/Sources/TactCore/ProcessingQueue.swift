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

    public struct Context: Sendable {
        public var modelID: String
        public var modelDirectory: String
        public var languageName: @Sendable (String) -> String
        /// Applied to each new transcript before it is saved.
        public var terms: TermReplacements
        /// Whether the model can use the attendees' names as hotwords (2B yes, Nano no).
        public var usesHotwords: Bool

        public init(
            modelID: String,
            modelDirectory: String,
            languageName: @escaping @Sendable (String) -> String,
            terms: TermReplacements = TermReplacements(),
            usesHotwords: Bool = false
        ) {
            self.modelID = modelID
            self.modelDirectory = modelDirectory
            self.languageName = languageName
            self.terms = terms
            self.usesHotwords = usesHotwords
        }
    }

    public private(set) var current: Current?

    /// The language of the words Tact adds to transcript files ("Speaker 1", "People").
    @ObservationIgnored public var appLanguage: AppLanguage = .english
    @ObservationIgnored private let library: Library
    @ObservationIgnored private let engine: any Engine
    @ObservationIgnored private let exporter: TranscriptExporter
    /// Nil while no model is ready: recordings then stay queued until `kick()` is called again.
    @ObservationIgnored private let context: @MainActor () -> Context?
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let removeFile: @Sendable (URL) -> Void
    @ObservationIgnored private var worker: Task<Void, Never>?
    /// The recording the worker is on, set as soon as it starts (before `current`).
    @ObservationIgnored private var working: Recording.ID?
    @ObservationIgnored private var retryTimer: Task<Void, Never>?
    @ObservationIgnored private let logger = Logger(subsystem: "Kryptic.Tact", category: "Queue")

    public init(
        library: Library,
        engine: any Engine,
        exporter: TranscriptExporter = TranscriptExporter(),
        now: @escaping @Sendable () -> Date = { Date() },
        removeFile: @escaping @Sendable (URL) -> Void = { try? FileManager.default.trashItem(at: $0, resultingItemURL: nil) },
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
        library.recordings.filter { $0.status == .queued || $0.status == .waiting }.count
    }

    /// Call once at launch.
    public func start() throws {
        for recording in library.recordings {
            if let recovered = QueuePolicy.recoverAfterLaunch(recording) {
                try library.save(recovered)
            }
        }
        kick()
    }

    /// The Mac woke from sleep: run everything that waited for "On return".
    public func macDidWake() {
        try? promote { $0.status == .waiting && $0.waitReason == .onReturn }
    }

    /// Transcribe (or transcribe again) one recording now, if its audio is still there.
    public func transcribeNow(_ id: Recording.ID) {
        try? promote { $0.id == id && !$0.audioDeleted && [.waiting, .failed, .done].contains($0.status) }
    }

    /// Stops a running or queued transcription. The recording then waits for Transcribe; one that
    /// already had a transcript keeps it.
    public func stop(_ id: Recording.ID) {
        if working == id {
            worker?.cancel()
            return
        }
        try? library.update(id) {
            guard $0.status == .queued else {
                return
            }
            Self.markStopped(&$0)
        }
    }

    /// Removes a recording from the library, stopping it first if it is transcribing. Its audio and
    /// its Markdown file go to the Trash.
    public func delete(_ id: Recording.ID) throws {
        guard let recording = library.recording(id) else {
            return
        }
        if working == id {
            worker?.cancel()
        }
        try library.delete(recording)
        removeFile(URL(fileURLWithPath: recording.audioDirectory, isDirectory: true))
        if let path = recording.exportPath, FileManager.default.fileExists(atPath: path) {
            removeFile(URL(fileURLWithPath: path))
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
        if let path = recording.exportPath, FileManager.default.fileExists(atPath: path) {
            let old = URL(fileURLWithPath: path)
            let name = FileNaming.fileName(title: title, date: recording.startedAt)
            if name != old.lastPathComponent {
                let folder = old.deletingLastPathComponent()
                let target = name.lowercased() == old.lastPathComponent.lowercased()
                    ? folder.appendingPathComponent(name)
                    : FileNaming.unique(name, in: folder) { FileManager.default.fileExists(atPath: $0.path) }
                try FileManager.default.moveItem(at: old, to: target)
                try library.update(id) { $0.exportPath = target.path }
            }
        }
        return try export(id, languageName: languageName, force: false)
    }

    /// `uncount` gives back the attempt a stopped job used, since stopping isn't a failure.
    private static func markStopped(_ recording: inout Recording, uncount: Bool = false) {
        if uncount {
            recording.attempts = max(0, recording.attempts - 1)
        }
        let finished = recording.result != nil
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
                if $0.attempts >= QueuePolicy.maxAttempts {
                    $0.attempts = 0
                }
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
        worker = Task { [weak self] in
            await self?.process(next.id, context: context)
            self?.worker = nil
            self?.working = nil
            self?.kick()
        }
    }

    private func scheduleRetryWake() {
        retryTimer?.cancel()
        let due = library.recordings.compactMap { $0.status == .queued ? $0.nextAttemptAt : nil }.min()
        guard let due else {
            return
        }
        let delay = max(1, due.timeIntervalSince(now()))
        retryTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            self?.kick()
        }
    }

    private func process(_ id: Recording.ID, context: Context) async {
        guard let recording = library.recording(id) else {
            return
        }
        do {
            try library.update(id) {
                $0.status = .processing
                $0.attempts += 1
                $0.lastError = nil
            }
        } catch {
            logger.error("Could not mark processing: \(error.localizedDescription, privacy: .public)")
            return
        }
        current = Current(recordingID: id, progress: EngineProgress(stage: .loading, fraction: 0))

        let job = EngineJob.transcribeMeeting(MeetingJob(
            id: id,
            tracks: recording.tracks,
            language: recording.language,
            modelID: context.modelID,
            modelDirectory: context.modelDirectory,
            voiceprints: library.voiceprints,
            expectedPeople: library.expectedPeople(in: recording),
            hotwords: context.usesHotwords ? hotwords(for: recording) : []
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
            guard case .meeting(let meeting) = result else {
                throw EngineError.failed("Unexpected engine result.")
            }
            try finish(id, with: context.terms.apply(to: meeting), languageName: context.languageName(recording.language))
        } catch is CancellationError {
            try? library.update(id) { Self.markStopped(&$0, uncount: true) }
        } catch EngineError.cancelled {
            try? library.update(id) { Self.markStopped(&$0, uncount: true) }
        } catch {
            logger.error("Job failed: \(error.localizedDescription, privacy: .public)")
            if let latest = library.recording(id) {
                let final = (error as? EngineError) == .unreadableAudio
                try? library.save(QueuePolicy.afterFailure(latest, error: error.localizedDescription, final: final, now: now()))
            }
        }
    }

    /// The attendees' names, so the model spells them right. The unnamed default "Me" is no help.
    func hotwords(for recording: Recording) -> [String] {
        recording.attendeeIDs.compactMap { id in
            guard let person = library.person(id), !person.isUnnamedMe else {
                return nil
            }
            let name = person.name.trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? nil : name
        }
    }

    /// Saves the transcript, then its file. A file that can't be written doesn't undo the transcript:
    /// it is noted on the recording and written again on the next rename or relabel.
    private func finish(_ id: Recording.ID, with result: MeetingResult, languageName: String) throws {
        try library.update(id) {
            $0.result = result
            $0.modelUsed = result.modelID
            $0.status = .done
            $0.nextAttemptAt = nil
            $0.lastError = nil
        }
        do {
            if try !export(id, languageName: languageName, force: false) {
                // Transcribed again over a file the user edited: keep theirs, give the new one its own file.
                try library.update(id) {
                    $0.exportPath = nil
                    $0.exportHash = nil
                }
                try export(id, languageName: languageName, force: false)
            }
        } catch {
            logger.error("Could not write the transcript file: \(error.localizedDescription, privacy: .public)")
            try? library.update(id) { $0.lastError = "Couldn't save the file: \(error.localizedDescription)" }
        }
    }

    /// Writes (or rewrites) the Markdown for a finished recording. Returns false if the user edited the file.
    @discardableResult
    public func export(_ id: Recording.ID, languageName: String, force: Bool) throws -> Bool {
        guard let recording = library.recording(id), let result = recording.result,
              let folder = library.folder(recording.folderID) else {
            return true
        }
        let markdown = TranscriptRenderer.markdown(
            for: recording,
            result: result,
            names: library.names,
            languageName: languageName,
            language: appLanguage
        )
        switch try exporter.export(markdown: markdown, recording: recording, folder: folder.url, force: force) {
        case .written(let path, let hash):
            try library.update(id) {
                $0.exportPath = path
                $0.exportHash = hash
                $0.lastError = nil
            }
            return true
        case .editedByUser:
            return false
        }
    }

    /// Names an unknown speaker in one transcript and rewrites its file.
    @discardableResult
    public func relabel(_ id: Recording.ID, speaker index: Int, as person: Person.ID?, languageName: String) throws -> Bool {
        try library.update(id) { recording in
            guard var result = recording.result,
                  let position = result.speakers.firstIndex(where: { $0.index == index }) else {
                return
            }
            result.speakers[position].personID = person
            recording.result = result
        }
        return try export(id, languageName: languageName, force: false)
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
        return try export(id, languageName: languageName, force: false)
    }
}
