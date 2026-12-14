import AVFoundation
import Foundation
import Observation
import TactCore
import TactEngineKit
import UniformTypeIdentifiers

/// The Upload page's one file, from picking it to its transcript. Lives outside the page, so going to
/// another page or closing the window doesn't lose it.
@MainActor
@Observable
final class Uploader {
    /// The file to transcribe, until its transcript is done.
    private(set) var file: AudioFile?
    /// Set from Transcribe until the transcript is done, stopped or failed.
    private(set) var recordingID: UUID?
    private(set) var error: String?
    /// A file that was dropped or chosen but has no audio Tact can read.
    private(set) var unreadable: URL?
    var choice = Choice()
    /// The last files transcribed from here, newest first, for the Upload page to list.
    private(set) var recent: [UUID] = UserDefaults.standard.stringArray(forKey: "recentUploads")?.compactMap(UUID.init) ?? []

    /// What was picked for the file: a saved meeting, or a new one with a name and people.
    struct Choice {
        /// Nil is the first saved meeting.
        var meetingID: UUID?
        var isNew = false
        var name = ""
        var attendeeIDs: [UUID] = []
        /// Nil goes with the meeting.
        var language: String?
        var folderID: UUID?
    }

    @ObservationIgnored private let library: Library
    @ObservationIgnored private let queue: ProcessingQueue
    @ObservationIgnored private let audioDirectory: URL
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var copying: Task<Void, Never>?

    init(library: Library, queue: ProcessingQueue, audioDirectory: URL) {
        self.library = library
        self.queue = queue
        self.audioDirectory = audioDirectory
    }

    var isRunning: Bool { recordingID != nil }

    func pick(_ url: URL) {
        guard !isRunning else {
            return
        }
        error = nil
        unreadable = nil
        opening?.cancel()
        // Finding the length of a long file takes a moment.
        opening = Task {
            let opened = await Task.detached(priority: .userInitiated) { AudioFile(url: url) }.value
            guard !Task.isCancelled, !isRunning else {
                return
            }
            // A file that can't be read leaves the one already picked in place.
            if let opened {
                file = opened
                error = nil
            } else {
                unreadable = url
            }
        }
    }

    func clear() {
        guard !isRunning else {
            return
        }
        opening?.cancel()
        file = nil
        error = nil
        unreadable = nil
    }

    /// Copies the file into the library, then queues it like a recording.
    func start(_ draft: LaunchDraft) {
        guard let file, !isRunning else {
            return
        }
        let id = UUID()
        recordingID = id
        error = nil
        let directory = audioDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
        let target = directory.appendingPathComponent("mic.\(file.url.pathExtension.isEmpty ? "m4a" : file.url.pathExtension)")
        copying = Task {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let seconds = try await FileCopy.copy(file.url, to: target)
                try Task.checkCancellation()
                // Either may have been deleted during a long copy.
                let meeting = library.meetings.first { $0.id == draft.meetingID }
                var recording = Recording(
                    id: id,
                    title: draft.title,
                    meetingID: meeting?.id,
                    startedAt: file.recordedAt ?? Date(),
                    mode: draft.mode,
                    language: draft.language,
                    folderID: library.folder(draft.folderID)?.id,
                    attendeeIDs: draft.attendeeIDs,
                    audioDirectory: directory.path,
                    micFileName: target.lastPathComponent,
                    hasSystemTrack: false
                )
                recording.duration = seconds
                recording.status = .queued
                try library.save(recording)
                remember(id)
                queue.kick()
            } catch {
                try? FileManager.default.removeItem(at: directory)
                // After Cancel there may be another run by now; leave that one alone.
                if recordingID == id {
                    recordingID = nil
                    self.error = error.localizedDescription
                }
            }
            if recordingID == id {
                copying = nil
            }
        }
    }

    /// Stops and takes the recording out of the library again. The picked file stays, ready for another try.
    func cancel() {
        guard let id = recordingID else {
            return
        }
        recordingID = nil
        copying?.cancel()
        copying = nil
        _ = try? queue.delete(id)
    }

    private func remember(_ id: UUID) {
        recent = Array(([id] + recent.filter { $0 != id }).prefix(Self.recentCount))
        UserDefaults.standard.set(recent.map(\.uuidString), forKey: "recentUploads")
    }

    static let recentCount = 3

    /// Call when the recording's status changes. Returns its id once, when the transcript is done.
    func follow() -> UUID? {
        guard let id = recordingID, copying == nil else {
            return nil
        }
        switch library.recording(id)?.status {
        case .done:
            recordingID = nil
            file = nil
            choice = Choice()
            return id
        case .failed:
            error = library.recording(id)?.lastError
            recordingID = nil
            file = nil
        case nil, .waiting:
            // Deleted or stopped from its transcript.
            recordingID = nil
        case .queued, .processing, .recording:
            break
        }
        return nil
    }
}

/// An audio or video file Tact can decode.
struct AudioFile: Equatable, Sendable {
    let url: URL
    let duration: Double
    let recordedAt: Date?

    /// The file's name without its extension.
    var name: String { url.deletingPathExtension().lastPathComponent }

    /// Nil when there is no audio Tact can read in it.
    init?(url: URL) {
        guard let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .audio) || type.conforms(to: .movie),
              let file = try? AVAudioFile(forReading: url), file.seconds > 0 else {
            return nil
        }
        self.url = url
        duration = file.seconds
        recordedAt = try? url.resourceValues(forKeys: [.creationDateKey]).creationDate
    }
}
