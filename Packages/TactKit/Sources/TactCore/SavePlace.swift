import Foundation

extension Folder {
    /// The file at `path` is right in this folder.
    public func holds(_ path: String?) -> Bool {
        guard let path, FileManager.default.fileExists(atPath: path) else {
            return false
        }
        return URL(fileURLWithPath: path).deletingLastPathComponent().standardizedFileURL.path == url.standardizedFileURL.path
    }
}

extension Library {
    /// A meeting's transcripts, or their summaries, that are only in Tact: a folder picked for the meeting
    /// later can have them too. One that still waits to be transcribed counts.
    public func onlyInTact(_ kind: FileKind, of meeting: Meeting.ID) -> [Recording.ID] {
        recordings.filter { recording in
            guard recording.meetingID == meeting else {
                return false
            }
            switch kind {
            case .transcript: return recording.status != .recording && recording.folderID == nil && recording.exportPath == nil
            case .summary: return recording.hasSummary && recording.summaryFolderID == nil && recording.summaryPath == nil
            }
        }.map(\.id)
    }
}

extension Recording {
    /// A summary that isn't made yet goes where its rule says then, not where it would have gone before.
    fileprivate mutating func keepTranscript(in folder: Folder.ID?) {
        folderID = folder
        if !hasSummary {
            summaryFolderID = nil
        }
    }
}

extension ProcessingQueue {
    /// Saves the transcript in another folder, or only in Tact (nil). The file goes along, or to the Trash;
    /// one that was edited, renamed or moved outside Tact stays, and the folder gets a new one. Not while
    /// it is being recorded.
    public func save(_ id: Recording.ID, in folderID: Folder.ID?, languageName: String) {
        guard let recording = library.recording(id), recording.status != .recording else {
            return
        }
        do {
            // Only in iCloud it can't be told whether it is still Tact's. Taken for someone else's, it would get a second file.
            if recording.exportHash != nil, let path = recording.exportPath, FileFinder.isOnlyInCloud(path) {
                FileFinder.download(path)
                throw TranscriptExporter.Failure.onlyInCloud
            }
            if let folder = library.folder(folderID) {
                try move(recording, to: folder, languageName: languageName)
                export(id, languageName: languageName)
            } else if folderID == nil {
                try keepInTact(recording)
            }
        } catch {
            note(error, on: id)
        }
    }

    private func move(_ recording: Recording, to folder: Folder, languageName: String) throws {
        let point = { [library] (file: URL?) in
            try library.update(recording.id) {
                $0.keepTranscript(in: folder.id)
                $0.exportPath = file?.path
                $0.exportBookmark = file.flatMap { FileFinder.bookmark(for: $0.path) }
                if file == nil {
                    $0.exportHash = nil
                }
            }
        }
        if folder.holds(recording.exportPath) {
            try library.update(recording.id) { $0.keepTranscript(in: folder.id) }
        } else if let path = recording.exportPath, TranscriptExporter.owns(path, hash: recording.exportHash) {
            guard FileManager.default.fileExists(atPath: folder.path) else {
                throw TranscriptExporter.Failure.missingFolder(folder.name)
            }
            try FileNaming.move(URL(fileURLWithPath: path), named: fileName(for: recording, languageName: languageName),
                                to: folder.url, taken: files(besides: recording.id), record: point)
        } else {
            try point(nil)
        }
    }

    private func keepInTact(_ recording: Recording) throws {
        let isOurs = TranscriptExporter.owns(recording.exportPath, hash: recording.exportHash)
        try library.update(recording.id) {
            $0.keepTranscript(in: nil)
            $0.exportPath = nil
            $0.exportHash = nil
            $0.exportBookmark = nil
            if $0.fileNotSaved {
                $0.lastError = nil
            }
        }
        guard isOurs, let path = recording.exportPath, !files(besides: recording.id).contains(path) else {
            return
        }
        do {
            _ = try removeFile(URL(fileURLWithPath: path))
        } catch {
            logger.error("Could not move a transcript file to the Trash: \(error.localizedDescription, privacy: .private)")
        }
    }
}
