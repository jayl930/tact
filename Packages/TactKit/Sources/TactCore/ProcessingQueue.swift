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

    @ObservationIgnored private let library: Library
    @ObservationIgnored private let engine: any Engine
    @ObservationIgnored private let exporter: TranscriptExporter
    @ObservationIgnored private let context: @MainActor () -> Context
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var retryTimer: Task<Void, Never>?
    @ObservationIgnored private let logger = Logger(subsystem: "Kryptic.Tact", category: "Queue")

    public init(
        library: Library,
        engine: any Engine,
        exporter: TranscriptExporter = TranscriptExporter(),
        now: @escaping @Sendable () -> Date = { Date() },
        context: @escaping @MainActor () -> Context
    ) {
        self.library = library
        self.engine = engine
        self.exporter = exporter
        self.now = now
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

    public func transcribeNow(_ id: Recording.ID) {
        try? promote { $0.id == id && ($0.status == .waiting || $0.status == .failed) }
    }

    public func cancelCurrent() {
        worker?.cancel()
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
        guard worker == nil else {
            return
        }
        guard let next = QueuePolicy.next(in: library.recordings, now: now()) else {
            scheduleRetryWake()
            return
        }
        worker = Task { [weak self] in
            await self?.process(next.id)
            self?.worker = nil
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

    private func process(_ id: Recording.ID) async {
        guard let recording = library.recording(id) else {
            return
        }
        let context = context()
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
            expectedPeople: recording.attendeeIDs,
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
            try? library.update(id) { $0.status = .waiting; $0.waitReason = .manual; $0.lastError = "Cancelled" }
        } catch EngineError.cancelled {
            try? library.update(id) { $0.status = .waiting; $0.waitReason = .manual; $0.lastError = "Cancelled" }
        } catch {
            logger.error("Job failed: \(error.localizedDescription, privacy: .public)")
            if let latest = library.recording(id) {
                try? library.save(QueuePolicy.afterFailure(latest, error: error.localizedDescription, now: now()))
            }
        }
    }

    /// The attendees' names, so the model spells them right. The unnamed default "Me" is no help.
    func hotwords(for recording: Recording) -> [String] {
        recording.attendeeIDs.compactMap { id in
            guard let person = library.person(id), !(person.isMe && person.name == Person.defaultMeName) else {
                return nil
            }
            let name = person.name.trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? nil : name
        }
    }

    private func finish(_ id: Recording.ID, with result: MeetingResult, languageName: String) throws {
        try library.update(id) {
            $0.result = result
            $0.modelUsed = result.modelID
            $0.status = .done
            $0.nextAttemptAt = nil
        }
        try export(id, languageName: languageName, force: false)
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
            languageName: languageName
        )
        switch try exporter.export(markdown: markdown, recording: recording, folder: folder.url, force: force) {
        case .written(let path, let hash):
            try library.update(id) {
                $0.exportPath = path
                $0.exportHash = hash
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
}
