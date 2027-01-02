import Foundation
import GRDB

/// Recordings, one at a time: changing them, and reading one whole. A change writes the transcript or the summary
/// only when it brings a new one, and never reads the one it leaves alone.
extension Library {
    // MARK: Writes

    /// Changes a recording. `change` gets it without its transcript and summary, which take time to read;
    /// it may set new ones. Samples of voices learned from it can go and come with the change: all of it is saved, or
    /// none.
    public func update(_ id: Recording.ID, removing gone: [VoiceClip] = [], adding new: [VoiceClip] = [],
                       _ change: (inout Recording) -> Void) throws {
        let saved = try db.write { db -> (recording: Recording, clips: [VoiceClip])? in
            guard var recording = try Recording.fetchOne(db, key: id) else {
                return nil
            }
            change(&recording)
            recording.refreshListFields()
            try recording.update(db)
            try recording.saveBody(in: db)
            for clip in gone {
                _ = try clip.delete(db)
            }
            let clips = try new.compactMap { clip -> VoiceClip? in
                try clip.save(db)
                // As it is stored: its date loses what is below a millisecond.
                return try VoiceClip.fetchOne(db, key: clip.id)
            }
            return (recording, clips)
        }
        guard let saved else {
            return
        }
        show(saved.recording)
        followVoices(removing: gone, adding: saved.clips)
        if saved.recording.result != nil {
            textChanges += 1
        }
    }

    /// Saves a folder's new place together with what that changes in its recordings: all of it, or none. Nothing
    /// happens once the folder was deleted. `change` gets each without its transcript and summary, and leaves those be.
    public func update(_ folder: Folder, changing ids: [Recording.ID], _ change: (inout Recording) -> Void) throws {
        let changed = try db.write { db -> [Recording]? in
            do {
                try folder.update(db)
            } catch RecordError.recordNotFound {
                return nil
            }
            return try ids.compactMap { id -> Recording? in
                guard var recording = try Recording.fetchOne(db, key: id) else {
                    return nil
                }
                change(&recording)
                recording.refreshListFields()
                try recording.update(db)
                return recording
            }
        }
        guard let changed else {
            return
        }
        reload(Folder.databaseTableName)
        changed.forEach(show)
    }

    /// Gives transcripts that are only in Tact, or their summaries, a folder: all of them at once, or none. Their files
    /// can take a while, and whichever isn't written when Tact quits is by `saveMissingFiles` when it opens again.
    /// One that was put somewhere since stays there.
    public func keep(_ ids: [Recording.ID], in folder: Folder.ID, kind: FileKind) throws {
        let kept = try db.write { db in
            try ids.compactMap { id -> Recording? in
                guard var recording = try Recording.fetchOne(db, key: id), recording.keep(kind, in: folder) else {
                    return nil
                }
                try recording.update(db)
                return recording
            }
        }
        kept.forEach(show)
    }

    /// Saves a recording, or updates it if `inserting` is false (nothing happens once it was deleted).
    /// One without its transcript or summary keeps those that are stored; the fields the list reads and the
    /// text searching reads follow a transcript it has.
    func write(_ recording: Recording, inserting: Bool) throws {
        let written = try db.write { db -> Recording? in
            var prepared = recording
            prepared.refreshListFields()
            if inserting {
                try prepared.save(db)
            } else {
                do {
                    try prepared.update(db)
                } catch RecordError.recordNotFound {
                    return nil
                }
            }
            try prepared.saveBody(in: db)
            return prepared
        }
        if let written {
            show(written)
            if written.result != nil {
                textChanges += 1
            }
        }
    }

    /// Puts one saved recording in its place in the list, and keeps it whole for `recording(_:)`. A part that it
    /// lacks comes from the one kept before. Without that it isn't kept, and the next look reads both parts.
    private func show(_ recording: Recording) {
        let row = recording.listed
        if row.isListed {
            var recording = recording
            if recording.isListed, let kept = whole.find(recording.id) {
                recording.result = recording.result ?? kept.result
                recording.summary = recording.summary ?? kept.summary
            }
            if recording.isListed {
                whole.remove(recording.id)
            } else {
                whole.keep(recording)
            }
        }
        followRow(from: rows.put(row), to: row)
    }

    /// Lets go of the transcripts kept while they were looked at. The next look reads them again.
    public func dropWhole() {
        whole = WholeRecordings()
    }

    // MARK: Lookups

    /// The recording as the list has it: its name, when it was and how far it is. Reads nothing, so a view can ask
    /// while it draws.
    public func row(_ id: Recording.ID) -> Recording? {
        rows[id]
    }

    /// The recording whole, with its transcript and summary, which are read for it: `row(_:)` when neither is needed.
    public func recording(_ id: Recording.ID) -> Recording? {
        guard let row = rows[id] else {
            return nil
        }
        guard row.isListed else {
            return row
        }
        if let kept = whole.find(id) {
            return kept
        }
        do {
            guard let read = try db.read({ try Recording.whole(id, in: $0) }) else {
                return row
            }
            whole.keep(read)
            return read
        } catch {
            logger.error("Reading a recording failed: \(error.localizedDescription, privacy: .public)")
            return row
        }
    }
}

private extension Recording {
    /// False when it has a place already.
    mutating func keep(_ kind: FileKind, in folder: Folder.ID) -> Bool {
        switch kind {
        case .transcript:
            guard folderID == nil, exportPath == nil else {
                return false
            }
            folderID = folder
            // A summary that isn't made yet goes where its rule says then.
            if !hasSummary {
                summaryFolderID = nil
            }
        case .summary:
            guard summaryFolderID == nil, summaryPath == nil else {
                return false
            }
            summaryFolderID = folder
        }
        return true
    }
}
