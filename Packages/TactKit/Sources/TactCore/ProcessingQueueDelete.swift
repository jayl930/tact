import Foundation
import os

/// Deleting a recording, and undoing that.
extension ProcessingQueue {
    /// Moves a file to the Trash and says where it is there.
    public nonisolated static func trash(_ file: URL) throws -> URL? {
        var trashed: NSURL?
        try FileManager.default.trashItem(at: file, resultingItemURL: &trashed)
        return trashed as URL?
    }

    /// A deleted recording, for `restore`.
    public struct DeletedRecording: Sendable {
        let deleted: Deleted
        /// Where its files were, and where they are in the Trash.
        var files: [(from: String, trashed: URL)] = []
        /// The Markdown file, when it couldn't go to the Trash: some drives have none, and one that is only in
        /// iCloud may hold someone's edits.
        public internal(set) var left: URL?
    }

    /// Removes a recording from the library, stopping it first if it is transcribing. Its audio and
    /// its Markdown file go to the Trash. Returns what `restore` needs to undo it. Not while it is being recorded.
    @discardableResult
    public func delete(_ id: Recording.ID) throws -> DeletedRecording? {
        guard let recording = library.recording(id), recording.status != .recording else {
            return nil
        }
        var removed = DeletedRecording(deleted: try library.delete(recording))
        // Only now: one that couldn't be deleted goes on, or its finished transcript could be lost.
        if working == id {
            worker?.cancel()
        }
        unsaved.removeAll { $0.id == id }
        // Undone, it is a new try.
        refused.remove(id)
        // An empty path would mean the folder Tact happens to run in.
        if !recording.audioDirectory.isEmpty {
            try? remove(URL(fileURLWithPath: recording.audioDirectory, isDirectory: true), from: &removed)
        }
        // Its files go too, unless they were edited, renamed or moved outside Tact: those are someone's
        // now. One on a drive without a Trash stays, like the audio.
        if TranscriptExporter.owns(recording.summaryPath, hash: recording.summaryHash), let summary = recording.summaryPath {
            try? remove(URL(fileURLWithPath: summary), from: &removed)
        }
        guard let path = recording.exportPath, !files(besides: id).contains(path) else {
            return removed
        }
        let file = URL(fileURLWithPath: path)
        guard TranscriptExporter.owns(path, hash: recording.exportHash) else {
            if recording.exportHash != nil, FileFinder.isOnlyInCloud(path) {
                removed.left = file
            }
            return removed
        }
        do {
            try remove(file, from: &removed)
        } catch {
            logger.error("Could not move a transcript file to the Trash: \(error.localizedDescription, privacy: .private)")
            removed.left = file
        }
        return removed
    }

    private func remove(_ file: URL, from deleted: inout DeletedRecording) throws {
        if let trashed = try removeFile(file) {
            deleted.files.append((file.path, trashed))
        }
    }

    /// Undoes `delete`: the recording is back in the library and its files are back from the Trash. Where
    /// the Trash was emptied since, the Markdown files are written again and the recording has no audio.
    public func restore(_ removed: DeletedRecording, languageName: (String) -> String) throws {
        guard let recording = removed.deleted.record as? Recording else {
            return
        }
        try library.restore(removed.deleted)
        let files = FileManager.default
        var back: Set<String> = []
        for file in removed.files where !files.fileExists(atPath: file.from) {
            let place = URL(fileURLWithPath: file.from)
            try? files.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? files.moveItem(at: file.trashed, to: place)) != nil {
                back.insert(file.from)
            }
        }
        let trashed = Set(removed.files.map(\.from))
        // Another transcript may have taken a file's place: then this one gets a new file.
        let isBack = { (path: String?, hash: String?) in
            path.map { !trashed.contains($0) || back.contains($0) || TranscriptExporter.owns($0, hash: hash) } ?? true
        }
        let summaryIsBack = isBack(recording.summaryPath, recording.summaryHash)
        try library.update(recording.id) {
            $0.audioDeleted = $0.audioDeleted || !files.fileExists(atPath: $0.audioDirectory)
            if $0.status == .processing {
                $0.status = .queued
            }
            if !summaryIsBack {
                $0.summaryPath = nil
                $0.summaryHash = nil
                $0.summaryBookmark = nil
            }
        }
        let language = languageName(recording.language)
        if !isBack(recording.exportPath, recording.exportHash) {
            try saveAgain(recording.id, languageName: language)
        } else if !summaryIsBack {
            onExport?(recording.id, language)
        }
        kick()
    }
}
