import Foundation
import GRDB

/// A row of the library, found by its id.
public typealias LibraryRecord = FetchableRecord & Identifiable<UUID> & PersistableRecord & Sendable

/// What one delete took from the library: the record itself, what went with it, and the links to it
/// that were cleared. `Library.restore` puts it all back.
public struct Deleted: Sendable {
    let record: any PersistableRecord & Sendable
    /// Its place among the rows, which is the order groups are listed in.
    var row: Int64?
    /// As they were, for the ones that went or changed.
    var favorites: [Favorite] = []
    /// A person's voice.
    var clips: [VoiceClip] = []
    /// Records that pointed to it.
    var meetings: [UUID] = []
    var recordings: [UUID] = []
    /// Recordings whose summary was saved in the folder.
    var summaries: [UUID] = []
    /// Those of both that had no file. One that had a file and lost it since was put in Tact by the user.
    var recordingsWithoutFile: [UUID] = []
    var summariesWithoutFile: [UUID] = []
    var clipsLearnedFrom: [UUID] = []
}

extension Deleted {
    /// Read before the delete, the record too: the list's recordings lack their transcripts.
    static func reading<Record: LibraryRecord>(_ record: Record, in db: Database) throws -> Deleted {
        var deleted = Deleted(record: try Record.fetchOne(db, key: record.id) ?? record)
        if let whole = try (record as? Recording).flatMap({ try Recording.whole($0.id, in: db) }) {
            deleted = Deleted(record: whole)
        }
        switch record {
        case let folder as Folder:
            deleted.meetings = try ids(in: Meeting.databaseTableName, where: "folderID", are: folder.id, db)
            deleted.recordings = try ids(in: Recording.databaseTableName, where: "folderID", are: folder.id, db)
            deleted.summaries = try ids(in: Recording.databaseTableName, where: "summaryFolderID", are: folder.id, db)
            deleted.recordingsWithoutFile = try deleted.recordings.filter { try !hasFile($0, "exportPath", db) }
            deleted.summariesWithoutFile = try deleted.summaries.filter { try !hasFile($0, "summaryPath", db) }
        case let meeting as Meeting:
            deleted.recordings = try ids(in: Recording.databaseTableName, where: "meetingID", are: meeting.id, db)
        case let person as Person:
            deleted.clips = try VoiceClip.filter(Column("personID") == person.id).fetchAll(db)
        case let group as PersonGroup:
            deleted.row = try Int64.fetchOne(db, sql: "SELECT rowid FROM personGroup WHERE id = ?", arguments: [group.id])
        case let recording as Recording:
            deleted.clipsLearnedFrom = try ids(in: VoiceClip.databaseTableName, where: "recordingID", are: recording.id, db)
        default:
            break
        }
        deleted.favorites = try Favorite.fetchAll(db)
        return deleted
    }

    /// Keeps only the favorites the delete changed or took.
    mutating func keepChangedFavorites(in db: Database) throws {
        let now = Dictionary(uniqueKeysWithValues: try Favorite.fetchAll(db).map { ($0.id, $0) })
        favorites.removeAll { now[$0.id] == $0 }
    }

    private static func ids(in table: String, where column: String, are id: UUID, _ db: Database) throws -> [UUID] {
        try UUID.fetchAll(db, sql: "SELECT id FROM \(table) WHERE \(column) = ?", arguments: [id])
    }

    private static func hasFile(_ id: UUID, _ column: String, _ db: Database) throws -> Bool {
        try String.fetchOne(db, sql: "SELECT \(column) FROM recording WHERE id = ?", arguments: [id]) != nil
    }

    /// Links changed since the delete stay as they are now, and links to what is gone by now are left out.
    func restore(in db: Database) throws {
        switch record {
        case let folder as Folder:
            try folder.save(db)
            try link(meetings, in: Meeting.databaseTableName, "folderID", to: folder.id, db)
            let kept = try recordings.filter { try recordingsWithoutFile.contains($0) || Self.hasFile($0, "exportPath", db) }
            try link(kept, in: Recording.databaseTableName, "folderID", to: folder.id, db)
            let keptSummaries = try summaries.filter { try summariesWithoutFile.contains($0) || Self.hasFile($0, "summaryPath", db) }
            try link(keptSummaries, in: Recording.databaseTableName, "summaryFolderID", to: folder.id, db)
        case var meeting as Meeting:
            meeting.folderID = try existing(Folder.self, meeting.folderID, db)
            try meeting.save(db)
            try link(recordings, in: Recording.databaseTableName, "meetingID", to: meeting.id, db)
        case let group as PersonGroup:
            try group.save(db)
            if let row {
                try db.execute(sql: "UPDATE OR IGNORE personGroup SET rowid = ? WHERE id = ?", arguments: [row, group.id])
            }
        case var clip as VoiceClip:
            clip.recordingID = try existing(Recording.self, clip.recordingID, db)
            try clip.save(db)
        case var recording as Recording:
            recording.folderID = try existing(Folder.self, recording.folderID, db)
            recording.summaryFolderID = try existing(Folder.self, recording.summaryFolderID, db)
            recording.meetingID = try existing(Meeting.self, recording.meetingID, db)
            try recording.save(db)
            try recording.saveBody(in: db)
            try link(clipsLearnedFrom, in: VoiceClip.databaseTableName, "recordingID", to: recording.id, db)
        default:
            try record.save(db)
        }
        for var clip in clips {
            clip.recordingID = try existing(Recording.self, clip.recordingID, db)
            try clip.save(db)
        }
        for favorite in favorites {
            try restore(favorite, in: db)
        }
    }

    /// One that went comes back; one that only lost this filter gets it back, and keeps a new name.
    private func restore(_ favorite: Favorite, in db: Database) throws {
        let people = Set(try Person.fetchAll(db).map(\.id))
        var restored = try Favorite.fetchOne(db, key: favorite.id) ?? favorite
        restored.folderID = try existing(Folder.self, restored.folderID ?? favorite.folderID, db)
        restored.meetingID = try existing(Meeting.self, restored.meetingID ?? favorite.meetingID, db)
        restored.personIDs = favorite.personIDs.filter { people.contains($0) }
            + restored.personIDs.filter { !favorite.personIDs.contains($0) }
        try restored.save(db)
    }

    private func link(_ ids: [UUID], in table: String, _ column: String, to id: UUID, _ db: Database) throws {
        for linked in ids {
            try db.execute(sql: "UPDATE \(table) SET \(column) = ? WHERE id = ? AND \(column) IS NULL", arguments: [id, linked])
        }
    }

    private func existing<Record: FetchableRecord & PersistableRecord>(_: Record.Type, _ id: UUID?, _ db: Database) throws -> UUID? {
        guard let id, try Record.exists(db, key: id) else {
            return nil
        }
        return id
    }
}

extension Library {
    /// Whether another person or meeting took the name since: two never share one.
    func isNameTaken(_ deleted: Deleted) -> Bool {
        switch deleted.record {
        case let person as Person: self.person(named: person.name).map { $0.id != person.id } ?? false
        case let meeting as Meeting: self.meeting(named: meeting.name).map { $0.id != meeting.id } ?? false
        default: false
        }
    }
}
