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
    public internal(set) var voiceClips: [VoiceClip] = []
    public private(set) var favorites: [Favorite] = []
    public private(set) var plugins: [Plugin] = []
    /// Newest first, without transcripts and summaries.
    public var recordings: [Recording] { rows.all }
    var rows = RecordingRows()
    /// Whoever was in a meeting most recently first, then by name. The user is last.
    public internal(set) var peopleByRecentMeeting: [Person] = []
    /// How many recordings each favorite shows.
    public internal(set) var favoriteCounts: [Favorite.ID: Int] = [:]
    /// How many of Tact's files are in each folder, or were when it last saw them.
    public internal(set) var fileCounts: [Folder.ID: Int] = [:]
    /// False when they, or even one of them, couldn't be read: then what isn't in `recordings` may still exist.
    @ObservationIgnored public private(set) var hasReadRecordings = false
    /// Counts every transcript that was saved, new or changed: a search through their text is out of date.
    public internal(set) var textChanges = 0
    /// Files Tact wrote that it couldn't find when their transcript was last open, by the path they had:
    /// see `findFiles`.
    public internal(set) var missingFiles: Set<String> = []
    /// The files Tact wrote in these folders, by the hidden line they carry, for `findFiles`. Tests put their own here.
    @ObservationIgnored var filesByMark: @Sendable (_ folders: Set<String>) async -> [String: [URL]] = { [index = FileIndex()] in
        await index.files(in: $0)
    }

    @ObservationIgnored let db: any DatabaseWriter
    /// Recordings read whole by `recording(_:)`, kept while they are looked at.
    @ObservationIgnored var whole = WholeRecordings()
    @ObservationIgnored let logger = Logger(subsystem: "Kryptic.Tact", category: "Library")

    public init(db: any DatabaseWriter) {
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

    func reload(_ table: String) {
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
                    voiceClips = try VoiceClip.order(Column("createdAt").desc, Column.rowID).fetchAll(db)
                case Favorite.databaseTableName:
                    favorites = try Favorite.order(Column("position")).fetchAll(db)
                case Plugin.databaseTableName:
                    plugins = try Plugin.order(Column("position")).fetchAll(db)
                case Recording.databaseTableName:
                    whole = WholeRecordings()
                    hasReadRecordings = false
                    let listed = try readRecordings(in: db)
                    rows = RecordingRows(listed.rows)
                    hasReadRecordings = listed.isAll
                default:
                    break
                }
            }
        } catch {
            logger.error("Reload of \(table, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Every recording that can be read, and whether that is all there are: one damaged row doesn't take the rest
    /// off the list.
    private func readRecordings(in db: Database) throws -> (rows: [Recording], isAll: Bool) {
        var recordings: [Recording] = []
        var isAll = true
        let rows = try Row.fetchCursor(db, Recording.order(Column("startedAt").desc))
        while let row = try rows.next() {
            do {
                recordings.append(try Recording(row: row))
            } catch {
                isAll = false
                let id = UUID.fromDatabaseValue(row["id"] as DatabaseValue)?.uuidString ?? "without an id"
                logger.error("Recording \(id, privacy: .public) can't be read: \(String(describing: error), privacy: .private)")
            }
        }
        return (recordings, isAll)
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
            whole.remove(recording.id)
            unlinkVoices(from: recording.id)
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
        }
        reload()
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
}
