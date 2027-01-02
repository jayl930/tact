import Foundation

/// What becomes of the files of summaries when something else changes: their folder, or their meeting.
extension Summarizer {
    /// Writes what couldn't be written before, as `ProcessingQueue.saveMissingFiles` does: answers, then files. There can
    /// be hundreds of those, so they are written one by one and the app stays smooth. Called again meanwhile, it adds
    /// only what isn't in line already, and looks again which folders are there. A summary whose error is known already
    /// is passed over while its folder is away: nothing of it is read.
    public func saveMissingFiles() {
        saveAnswers()
        let inLine = Set(filesToWrite)
        filesToWrite += library.recordings.filter { $0.lacksSummaryFile && !inLine.contains($0.id) }.map(\.id)
        awayFolders = AwayFolders(exporter)
        guard fileWriting == nil, !filesToWrite.isEmpty else {
            return
        }
        fileWriting = Task {
            while let id = filesToWrite.first {
                filesToWrite.removeFirst()
                // It may have got its file while it was in line, or be gone.
                if let recording = library.row(id), recording.lacksSummaryFile,
                   !(fileErrors[id] != nil && awayFolders.contains(library.folder(recording.summaryFolderID)?.path)) {
                    export(id, languageName: languageName(recording.language))
                }
                await Task.yield()
            }
            fileWriting = nil
        }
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
}

private extension Recording {
    /// Its summary belongs in a folder and has no file there yet.
    var lacksSummaryFile: Bool { hasSummary && summaryFolderID != nil && summaryPath == nil }
}
