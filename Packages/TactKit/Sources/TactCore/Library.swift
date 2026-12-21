import Foundation
import GRDB
import Observation
import os
import TactEngineKit

/// The app's single store. Every write goes through here on the main actor, then the table it touched
/// reloads, which keeps it simple for small tables. Recordings change one at a time, and `recordings`
/// holds them without their transcripts and summaries (`Recording.isListed`), which are most of a
/// library's size: `recording(_:)` reads those for the one that needs them.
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
    public private(set) var recordings: [Recording] = []
    /// Files Tact wrote that it can't find any more, by the path they had: see `findFiles`.
    public internal(set) var missingFiles: Set<String> = []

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
            reload(table)
        }
    }

    private func reload(_ table: String) {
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
                    recordings = try Recording.select(Recording.listedSelection).order(Column("startedAt").desc).fetchAll(db)
                default:
                    break
                }
            }
        } catch {
            logger.error("Reload of \(table, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// First launch: "Me". There is no default folder; the user picks where transcripts go.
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
            recordings.removeAll { $0.id == recording.id }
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

    /// Undoes a delete: the record, what went with it and the links to it. A person or meeting whose
    /// name was taken since is refused.
    public func restore(_ deleted: Deleted) throws {
        guard !isNameTaken(deleted) else {
            throw NameTaken()
        }
        try db.write { db in
            try deleted.restore(in: db)
            if let recording = deleted.record as? Recording {
                try Self.storeText(of: recording, in: db)
            }
        }
        reload()
    }

    public func update(_ id: Recording.ID, _ change: (inout Recording) -> Void) throws {
        let changed = try db.write { db -> Recording? in
            guard var recording = try Recording.fetchOne(db, key: id) else {
                return nil
            }
            let before = recording.result
            change(&recording)
            recording.refreshListFields()
            try recording.update(db)
            if recording.result != before {
                try Self.storeText(of: recording, in: db)
            }
            return recording
        }
        if let changed {
            show(changed)
        }
    }

    /// Saves a recording, or updates it if `inserting` is false (nothing happens once it was deleted).
    /// A listed one keeps the transcript and summary that are stored; the fields the list reads and the
    /// text searching reads follow the transcript.
    private func write(_ recording: Recording, inserting: Bool) throws {
        let written = try db.write { db -> Recording? in
            var prepared = recording
            if recording.isListed, let stored = try Recording.fetchOne(db, key: recording.id) {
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
            if recording.result != nil {
                try Self.storeText(of: prepared, in: db)
            }
            return prepared
        }
        if let written {
            show(written)
        }
    }

    private static func storeText(of recording: Recording, in db: Database) throws {
        guard let result = recording.result else {
            return
        }
        try db.execute(
            sql: "INSERT OR REPLACE INTO recordingText (recordingID, text) VALUES (?, ?)",
            arguments: [recording.id, Recording.searchText(result)]
        )
    }

    /// Puts one saved recording in its place in the list, and keeps it whole for `recording(_:)`.
    private func show(_ recording: Recording) {
        let row = recording.listed
        whole[recording.id] = row.isListed ? recording : nil
        if let index = recordings.firstIndex(where: { $0.id == recording.id }) {
            recordings[index] = row
        } else {
            let index = recordings.firstIndex { $0.startedAt < recording.startedAt } ?? recordings.endIndex
            recordings.insert(row, at: index)
        }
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

    /// The recording whole, with its transcript and summary.
    public func recording(_ id: Recording.ID) -> Recording? {
        guard let row = recordings.first(where: { $0.id == id }) else {
            return nil
        }
        guard row.isListed else {
            return row
        }
        if let kept = whole[id] {
            return kept
        }
        do {
            guard let read = try db.read({ try Recording.fetchOne($0, key: id) }) else {
                return row
            }
            if whole.count >= 32 {
                whole = [:]
            }
            whole[id] = read
            return read
        } catch {
            logger.error("Reading a recording failed: \(error.localizedDescription, privacy: .public)")
            return row
        }
    }

    // MARK: Search

    /// The transcripts that say `text`, with how often and the first line that does. Reads only their
    /// text, off the main actor.
    public nonisolated func transcripts(saying text: String) async throws -> [Recording.ID: TextMatch] {
        let escaped = text.precomposedStringWithCanonicalMapping.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        let rows = try await db.read { db in
            try Row.fetchAll(db, sql: "SELECT recordingID, text FROM recordingText WHERE text LIKE ? ESCAPE '\\'",
                             arguments: ["%" + escaped + "%"])
                .map { (id: $0["recordingID"] as UUID, text: $0["text"] as String) }
        }
        var found: [Recording.ID: TextMatch] = [:]
        for row in rows {
            try Task.checkCancellation()
            if let match = TextMatch(finding: text, in: row.text) {
                found[row.id] = match
            }
        }
        return found
    }

    public func person(_ id: Person.ID) -> Person? {
        people.first { $0.id == id }
    }

    public func folder(_ id: Folder.ID?) -> Folder? {
        folders.first { $0.id == id } ?? folders.first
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
