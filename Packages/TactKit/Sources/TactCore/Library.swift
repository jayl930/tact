import Foundation
import GRDB
import Observation
import os
import TactEngineKit

/// The app's single store. Every write goes through here on the main actor, then the table it touched
/// reloads, which keeps it simple for small tables. Recordings change one at a time, and `recordings`
/// holds them without their transcripts and summaries (`Recording.isListed`), which are most of a
/// library's size: `recording(_:)` reads those for the one that needs them, and `row(_:)` is for the rest.
@MainActor
@Observable
public final class Library {
    public private(set) var folders: [Folder] = []
    public private(set) var people: [Person] = []
    public private(set) var groups: [PersonGroup] = []
    public private(set) var meetings: [Meeting] = []
    public private(set) var voiceClips: [VoiceClip] = []
    public private(set) var favorites: [Favorite] = []
    public private(set) var plugins: [Plugin] = []
    /// Newest first, without transcripts and summaries.
    public var recordings: [Recording] { rows.all }
    private var rows = RecordingRows()
    /// Whoever was in a meeting most recently first, then by name. The user is last.
    public internal(set) var peopleByRecentMeeting: [Person] = []
    /// How many recordings each favorite shows.
    public internal(set) var favoriteCounts: [Favorite.ID: Int] = [:]
    /// How many of Tact's files are in each folder, or were when it last saw them.
    public internal(set) var fileCounts: [Folder.ID: Int] = [:]
    /// False when they couldn't be read: then what isn't in `recordings` may still exist.
    @ObservationIgnored public private(set) var hasReadRecordings = false
    /// Counts every transcript that was saved, new or changed: a search through their text is out of date.
    public private(set) var textChanges = 0
    /// Files Tact wrote that it couldn't find when their transcript was last open, by the path they had:
    /// see `findFiles`.
    public internal(set) var missingFiles: Set<String> = []
    /// The last time the folders were read for hidden lines, for `findFiles`.
    @ObservationIgnored var fileScan: FileScan?

    @ObservationIgnored private let db: DatabaseQueue
    /// Recordings read whole by `recording(_:)`, kept while they are looked at.
    @ObservationIgnored private var whole: [Recording.ID: Recording] = [:]
    @ObservationIgnored private let logger = Logger(subsystem: "Kryptic.Tact", category: "Library")

    public init(db: DatabaseQueue) {
        self.db = db
        reload()
    }

    public func reload() {
        for table in [Folder.databaseTableName, Person.databaseTableName, PersonGroup.databaseTableName,
                      Meeting.databaseTableName, VoiceClip.databaseTableName, Favorite.databaseTableName,
                      Plugin.databaseTableName, Recording.databaseTableName] {
            read(table)
        }
        workOutTotals()
    }

    private func reload(_ table: String) {
        read(table)
        switch table {
        case Person.databaseTableName: orderPeople()
        case Favorite.databaseTableName: countFavorites()
        case Folder.databaseTableName: countFiles()
        case Recording.databaseTableName: workOutTotals()
        default: break
        }
    }

    private func read(_ table: String) {
        do {
            try db.read { db in
                switch table {
                case Folder.databaseTableName:
                    folders = try Folder.order(Column("position")).fetchAll(db)
                case Person.databaseTableName:
                    people = try Person.order(Column("isMe"), Column("name")).fetchAll(db)
                case PersonGroup.databaseTableName:
                    // In the order they were made.
                    groups = try PersonGroup.order(Column.rowID).fetchAll(db)
                case Meeting.databaseTableName:
                    meetings = try Meeting.order(Column("position")).fetchAll(db)
                case VoiceClip.databaseTableName:
                    voiceClips = try VoiceClip.order(Column("createdAt").desc).fetchAll(db)
                case Favorite.databaseTableName:
                    favorites = try Favorite.order(Column("position")).fetchAll(db)
                case Plugin.databaseTableName:
                    plugins = try Plugin.order(Column("position")).fetchAll(db)
                case Recording.databaseTableName:
                    whole = [:]
                    hasReadRecordings = false
                    rows = RecordingRows(try Recording.order(Column("startedAt").desc).fetchAll(db))
                    hasReadRecordings = true
                default:
                    break
                }
            }
        } catch {
            logger.error("Reload of \(table, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// First launch: "Me". There is no folder: transcripts are kept in Tact until the user picks one.
    public func seedIfEmpty(language: AppLanguage = .english) throws {
        try db.write { db in
            if try Person.fetchCount(db) == 0 {
                try Person(name: Person.defaultMeName(language), colorIndex: 7, isMe: true).insert(db)
            }
        }
        reload(Person.databaseTableName)
    }

    /// Keeps the name given at first launch in the app's language, until the user changes it.
    public func nameMe(_ language: AppLanguage) throws {
        if var me = people.first(where: \.isUnnamedMe), me.name != Person.defaultMeName(language) {
            me.name = Person.defaultMeName(language)
            try update(me)
        }
    }

    // MARK: Writes

    public func save<Record: PersistableRecord>(_ record: Record) throws {
        if let recording = record as? Recording {
            try write(recording, inserting: true)
            return
        }
        try db.write { try record.save($0) }
        reload(Record.databaseTableName)
    }

    /// Saves changes to a record that still exists; does nothing once it was deleted. Editors use
    /// this, so closing one after Delete doesn't bring the record back.
    public func update<Record: PersistableRecord>(_ record: Record) throws {
        if let recording = record as? Recording {
            try write(recording, inserting: false)
            return
        }
        let found = try db.write { db -> Bool in
            do {
                try record.update(db)
                return true
            } catch RecordError.recordNotFound {
                return false
            }
        }
        if found {
            reload(Record.databaseTableName)
        }
    }

    /// Deleting a folder or meeting clears it from recordings and meetings (ON DELETE SET NULL), and
    /// deleting a person removes their voice clips, so those tables reload too. Favorites stop filtering
    /// by what was deleted, and go once they filter by nothing. Returns what `restore` needs to undo it.
    @discardableResult
    public func delete<Record: LibraryRecord>(_ record: Record) throws -> Deleted {
        let deleted = try db.write { db in
            var deleted = try Deleted.reading(record, in: db)
            if let recording = record as? Recording {
                try SearchIndex.remove(recording.id, in: db)
            }
            _ = try record.delete(db)
            let people = Set(try Person.fetchAll(db).map(\.id))
            for var favorite in try Favorite.fetchAll(db) where !(record is Favorite) {
                let kept = favorite.personIDs.filter(people.contains)
                if kept.count != favorite.personIDs.count {
                    favorite.personIDs = kept
                    try favorite.update(db)
                }
                if favorite.filter.isEmpty {
                    _ = try favorite.delete(db)
                }
            }
            try deleted.keepChangedFavorites(in: db)
            return deleted
        }
        reload(Favorite.databaseTableName)
        if let recording = record as? Recording {
            followRow(from: rows.remove(recording.id), to: nil)
            whole[recording.id] = nil
            // Voices learned from it stay, without the link to it.
            reload(VoiceClip.databaseTableName)
            return deleted
        }
        reload(Record.databaseTableName)
        switch Record.databaseTableName {
        case Folder.databaseTableName:
            reload(Meeting.databaseTableName)
            reload(Recording.databaseTableName)
        case Meeting.databaseTableName:
            reload(Recording.databaseTableName)
        case Person.databaseTableName:
            reload(VoiceClip.databaseTableName)
        default:
            break
        }
        return deleted
    }

    /// Takes back what was learned of a person's voice from one transcript: it was someone else.
    public func forgetVoice(of person: Person.ID, from recording: Recording.ID) throws {
        _ = try db.write { db in
            try VoiceClip.filter(Column("personID") == person && Column("recordingID") == recording).deleteAll(db)
        }
        reload(VoiceClip.databaseTableName)
    }

    /// Undoes a delete: the record, what went with it and the links to it. A person or meeting whose
    /// name was taken since is refused.
    public func restore(_ deleted: Deleted) throws {
        guard !isNameTaken(deleted) else {
            throw NameTaken()
        }
        try db.write { db in
            try deleted.restore(in: db)
        }
        reload()
    }

    /// Changes a recording. `change` gets it without its transcript and summary, which take time to read;
    /// it may set new ones. Samples of voices learned from it can go and come with the change: all of it is saved, or
    /// none.
    public func update(_ id: Recording.ID, removing gone: [VoiceClip] = [], adding new: [VoiceClip] = [],
                       _ change: (inout Recording) -> Void) throws {
        var hasNewText = false
        let changed = try db.write { db -> Recording? in
            guard var recording = try Recording.fetchOne(db, key: id) else {
                return nil
            }
            change(&recording)
            hasNewText = recording.result != nil
            recording.refreshListFields()
            try recording.update(db)
            if recording.result != nil || recording.summary != nil {
                let stored = try RecordingBody.fetchOne(db, key: id)
                recording.result = recording.result ?? stored?.result
                recording.summary = recording.summary ?? stored?.summary
                try recording.saveBody(in: db)
            }
            for clip in gone {
                _ = try clip.delete(db)
            }
            for clip in new {
                try clip.save(db)
            }
            return recording
        }
        if let changed {
            show(changed)
        }
        if !gone.isEmpty || !new.isEmpty {
            reload(VoiceClip.databaseTableName)
        }
        if hasNewText {
            textChanges += 1
        }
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
    /// A listed one keeps the transcript and summary that are stored; the fields the list reads and the
    /// text searching reads follow the transcript.
    private func write(_ recording: Recording, inserting: Bool) throws {
        let written = try db.write { db -> Recording? in
            var prepared = recording
            if recording.isListed, let stored = try Recording.whole(recording.id, in: db) {
                prepared.result = prepared.result ?? stored.result
                prepared.summary = prepared.summary ?? stored.summary
            }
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
            if recording.result != nil || recording.summary != nil {
                try prepared.saveBody(in: db)
            }
            return prepared
        }
        if let written {
            show(written)
            if recording.result != nil {
                textChanges += 1
            }
        }
    }

    /// Puts one saved recording in its place in the list, and keeps it whole for `recording(_:)`.
    private func show(_ recording: Recording) {
        let row = recording.listed
        if row.isListed {
            var recording = recording
            if recording.isListed, let kept = whole[recording.id] {
                recording.result = kept.result
                recording.summary = kept.summary
            }
            if !recording.isListed {
                keep(recording)
            }
        }
        followRow(from: rows.put(row), to: row)
    }

    /// A few only: a long meeting's transcript is large.
    private func keep(_ recording: Recording) {
        if whole[recording.id] == nil, whole.count >= 8 {
            whole = [:]
        }
        whole[recording.id] = recording
    }

    /// Lets go of the transcripts kept while they were looked at. The next look reads them again.
    public func dropWhole() {
        whole = [:]
    }

    /// Order matters: it is the order in the popover.
    public func reorderMeetings(_ ids: [Meeting.ID]) throws {
        try db.write { db in
            for (position, id) in ids.enumerated() {
                guard var meeting = try Meeting.fetchOne(db, key: id) else {
                    continue
                }
                meeting.position = position
                try meeting.update(db)
            }
        }
        reload(Meeting.databaseTableName)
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
        if let kept = whole[id] {
            return kept
        }
        do {
            guard let read = try db.read({ try Recording.whole(id, in: $0) }) else {
                return row
            }
            keep(read)
            return read
        } catch {
            logger.error("Reading a recording failed: \(error.localizedDescription, privacy: .public)")
            return row
        }
    }

    // MARK: Search

    /// Indexes the transcripts that aren't yet, a few at a time so the app stays smooth: all of them
    /// after the update that brought the index, none after that.
    public nonisolated func indexTexts() async {
        do {
            while try await db.write({ try SearchIndex.indexSome(4, in: $0) }) {
                try await Task.sleep(for: .milliseconds(5))
            }
        } catch {
            logger.error("Indexing stopped: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The transcripts that say `text`, with how often and the first line that does. Reads only the
    /// text of those that can, off the main actor.
    public nonisolated func transcripts(saying text: String) async throws -> [Recording.ID: TextMatch] {
        let candidates = try await db.read { try SearchIndex.candidates(for: text, in: $0) }
        var found: [Recording.ID: TextMatch] = [:]
        // Some at a time: a common word is in most of them, and the page reads the library meanwhile.
        for start in stride(from: 0, to: candidates.count, by: 50) {
            try Task.checkCancellation()
            let ids = candidates[start..<min(start + 50, candidates.count)]
            let rows = try await db.read { db in
                try Row.fetchAll(db, sql: "SELECT recordingID, text FROM recordingText WHERE id IN (\(databaseQuestionMarks(count: ids.count)))",
                                 arguments: StatementArguments(ids))
                    .map { (id: $0["recordingID"] as UUID, text: $0["text"] as String) }
            }
            for row in rows {
                if let match = TextMatch(finding: text, in: row.text) {
                    found[row.id] = match
                }
            }
        }
        return found
    }

    public func person(_ id: Person.ID) -> Person? {
        people.first { $0.id == id }
    }

    /// Nil for one that was taken off the list, and for what is only in Tact.
    public func folder(_ id: Folder.ID?) -> Folder? {
        folders.first { $0.id == id }
    }

    public var names: [UUID: String] {
        Dictionary(uniqueKeysWithValues: people.map { ($0.id, $0.name) })
    }

    public func clips(of person: Person.ID) -> [VoiceClip] {
        voiceClips.filter { $0.personID == person }
    }

    /// How well Tact knows this person's voice, from the seconds of speech it learned.
    public func voiceStrength(of person: Person.ID) -> VoiceStrength {
        VoiceStrength(seconds: clips(of: person).reduce(0) { $0 + $1.duration })
    }

    /// True once this person's voice was learned from this transcript.
    public func learnedVoice(of person: Person.ID, from recording: Recording.ID) -> Bool {
        voiceClips.contains { $0.personID == person && $0.recordingID == recording }
    }

    /// One voiceprint per person and embedding model: the mean of their clips, longer ones counting more.
    public var voiceprints: [Voiceprint] {
        let grouped = Dictionary(grouping: voiceClips) { "\($0.personID)|\($0.embeddingModelID)" }
        return grouped.values.compactMap { clips in
            guard let first = clips.first,
                  let mean = VoiceMatching.weightedMean(clips.map(\.embedding), weights: clips.map(\.duration)) else {
                return nil
            }
            return Voiceprint(personID: first.personID, embedding: mean, embeddingModelID: first.embeddingModelID)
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
