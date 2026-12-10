import AppKit
import AVFoundation
import Foundation
import Observation
import os
import TactCore
import TactEngineKit

/// Builds and owns the app's services. Views get them through the SwiftUI environment.
@MainActor
@Observable
final class AppModel {
    let settings: AppSettings
    let library: Library
    let queue: ProcessingQueue
    let recorder: RecorderController
    let models: ModelStore
    let engine: EngineClient
    let voices: VoiceTeacher

    /// Old Tact uses the same folder (lowercase `recordings`, `models`), so new folder names must not
    /// collide with them on a case-insensitive disk.
    static let support: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Tact", isDirectory: true)
    }()

    init() throws {
        let settings = AppSettings()
        let db = try AppDatabase.open(at: Self.support.appendingPathComponent("Library.sqlite"))
        let library = Library(db: db)
        try library.seedIfEmpty()

        let engine = EngineClient()
        let models = ModelStore(
            directory: Self.support.appendingPathComponent("Transcription Models", isDirectory: true),
            speakerDirectory: Self.support.appendingPathComponent("Speaker Models", isDirectory: true),
            engine: engine
        )
        let queue = ProcessingQueue(library: library, engine: engine) { [settings, models] in
            // A model removed from disk makes recordings wait rather than fail.
            guard models.isReady(modelID: settings.modelID) else {
                return nil
            }
            return .init(
                modelID: settings.modelID,
                modelDirectory: models.folder(for: settings.modelID).path,
                languageName: { Languages.name($0) },
                terms: TermReplacements(settings.termReplacements),
                usesHotwords: ModelCatalog.info(settings.modelID).usesHotwords
            )
        }
        self.settings = settings
        self.library = library
        self.models = models
        self.engine = engine
        self.queue = queue
        models.onChange = { [weak queue] in
            queue?.kick()
        }
        settings.onModelChange = { [weak queue] in
            queue?.kick()
        }
        self.recorder = RecorderController(
            library: library,
            queue: queue,
            settings: settings,
            recordingsDirectory: Self.support.appendingPathComponent("Meeting Audio", isDirectory: true)
        )
        self.voices = VoiceTeacher(
            library: library,
            engine: engine,
            clipsDirectory: Self.support.appendingPathComponent("Voice Clips", isDirectory: true)
        )
    }

    func launch() {
        try? queue.start()
        measureRecoveredAudio()
        deleteExpiredAudio()
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.queue.macDidWake()
                self?.deleteExpiredAudio()
            }
        }
    }

    /// A recording cut short by a crash or power loss never got its length. Read it from the audio,
    /// which stays readable up to the crash, so the list shows it and it can be transcribed.
    private func measureRecoveredAudio() {
        for recording in library.recordings where recording.duration == 0 && recording.result == nil && recording.status == .waiting {
            let url = recording.micURL
            Task {
                let seconds = await Task.detached(priority: .utility) {
                    (try? AVAudioFile(forReading: url)).map { Double($0.length) / $0.processingFormat.sampleRate } ?? 0
                }.value
                guard seconds > 0 else {
                    return
                }
                try? library.update(recording.id) { $0.duration = seconds }
            }
        }
    }

    /// Audio is deleted after the chosen number of days; transcripts are kept forever.
    func deleteExpiredAudio() {
        let expired = RetentionPolicy.expiredAudio(
            in: library.recordings,
            keepDays: settings.keepRecordings.days,
            now: Date()
        )
        for recording in expired {
            try? FileManager.default.removeItem(atPath: recording.audioDirectory)
            try? library.update(recording.id) { $0.audioDeleted = true }
        }
    }

    /// Copies an audio file into the library and queues it like a recording.
    func importAudio(_ url: URL, draft: LaunchDraft) {
        let id = UUID()
        let directory = Self.support.appendingPathComponent("Meeting Audio/\(id.uuidString)", isDirectory: true)
        let target = directory.appendingPathComponent("mic.\(url.pathExtension.isEmpty ? "m4a" : url.pathExtension)")
        Task {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let seconds = try await FileCopy.copy(url, to: target)
                var recording = Recording(
                    id: id,
                    title: draft.title,
                    meetingID: draft.meetingID,
                    startedAt: (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date(),
                    mode: draft.mode,
                    language: draft.language,
                    folderID: draft.folderID,
                    attendeeIDs: draft.attendeeIDs,
                    audioDirectory: directory.path,
                    micFileName: target.lastPathComponent,
                    hasSystemTrack: false
                )
                recording.duration = seconds
                recording.status = .queued
                try library.save(recording)
                queue.kick()
            } catch {
                try? FileManager.default.removeItem(at: directory)
                Notifier.post(title: "Couldn't import audio", body: error.localizedDescription)
            }
        }
    }
}

/// Copies audio off the main thread (a long WAV can be gigabytes) and returns its length in seconds.
enum FileCopy {
    static func copy(_ source: URL, to target: URL) async throws -> Double {
        try await Task.detached(priority: .userInitiated) {
            try FileManager.default.copyItem(at: source, to: target)
            let file = try? AVAudioFile(forReading: target)
            return file.map { Double($0.length) / $0.processingFormat.sampleRate } ?? 0
        }.value
    }
}
