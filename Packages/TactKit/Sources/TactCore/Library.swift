import Foundation
import GRDB
import Observation
import os
import TactEngineKit

/// The app's single store. Every write goes through here on the main actor, then the table it touched
/// reloads, which keeps it simple for small tables. Recordings carry their transcripts: reading all of
/// them takes a second or more in a full library, so those change one at a time.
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
    /// Newest first.
    public private(set) var recordings: [Recording] = []
    /// Files Tact wrote that it can't find any more, by the path they had: see `findFiles`.
    public internal(set) var missingFiles: Set<String> = []

    @ObservationIgnored private let db: DatabaseQueue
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
                    recordings = try Recording.order(Column("startedAt").desc).fetchAll(db)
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
        try db.write { try record.save($0) }
        if let recording = record as? Recording {
            show(recording)
        } else {
            reload(Record.databaseTableName)
        }
    }

    /// Saves changes to a record that still exists; does nothing once it was deleted. Editors use
    /// this, so closing one after Delete doesn't bring the record back.
    public func update<Record: PersistableRecord>(_ record: Record) throws {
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
    /// by what was deleted, and go once they filter by nothing.
    public func delete<Record: PersistableRecord>(_ record: Record) throws {
        try db.write { db in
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
        }
        reload(Favorite.databaseTableName)
        if let recording = record as? Recording {
            recordings.removeAll { $0.id == recording.id }
            // Voices learned from it stay, without the link to it.
            reload(VoiceClip.databaseTableName)
            return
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
    }

    public func update(_ id: Recording.ID, _ change: (inout Recording) -> Void) throws {
        let changed = try db.write { db -> Recording? in
            guard var recording = try Recording.fetchOne(db, key: id) else {
                return nil
            }
            change(&recording)
            try recording.update(db)
            return recording
        }
        if let changed {
            show(changed)
        }
    }

    /// Puts one saved recording in its place in the list.
    private func show(_ recording: Recording) {
        if let index = recordings.firstIndex(where: { $0.id == recording.id }) {
            recordings[index] = recording
        } else {
            let index = recordings.firstIndex { $0.startedAt < recording.startedAt } ?? recordings.endIndex
            recordings.insert(recording, at: index)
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

    public func recording(_ id: Recording.ID) -> Recording? {
        recordings.first { $0.id == id }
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
