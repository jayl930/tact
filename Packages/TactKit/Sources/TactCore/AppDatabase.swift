import Foundation
import GRDB
import os
import TactEngineKit

/// Opens the SQLite library and applies migrations. The app has it open all the time, and tact-qa may beside it.
public enum AppDatabase {
    /// A newer Tact changed the library: this one would lose what it doesn't know.
    public struct NewerLibrary: LocalizedError {
        public var errorDescription: String? { "This library was created by a newer version of Tact. Please update Tact." }
    }

    /// A pool reads while something is written, so drawing the window never waits for a save or for the index. It keeps
    /// the newest changes in a second file, `-wal`, which belongs to the library wherever that is copied.
    ///
    /// `summaryFolder`: the folder Settings named for summaries before v17, which meetings could follow.
    /// `presentation`: Presentation Mode's one switch before v19, which every meeting starts with.
    public static func open(at url: URL, summaryFolder: UUID? = nil, presentation: Bool = false) throws -> any DatabaseWriter {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var library = try connect(to: url)
        let migrator = migrator(summaryFolder: summaryFolder, presentation: presentation)
        let (known, isNew, isCurrent) = try library.read { db in
            try (!migrator.hasBeenSuperseded(db), migrator.appliedIdentifiers(db).isEmpty, migrator.hasCompletedMigrations(db))
        }
        guard known else {
            throw NewerLibrary()
        }
        let backup = backup(of: url)
        if isCurrent {
            forget(backup)
            return library
        }
        if !isNew {
            if letGo(library) {
                keep(as: backup) { try FileManager.default.copyItem(at: url, to: $0) }
                library = try connect(to: url)
            } else {
                keep(as: backup) { copy in
                    let whole = try DatabaseQueue(path: copy.path)
                    try library.backup(to: whole)
                    try whole.close()
                }
            }
        }
        try migrator.migrate(library)
        return library
    }

    /// A library that is only in memory, as tests use it by the hundred. The migrations run once, and each library
    /// is a copy of what they made: running them every time was most of what the tests did.
    public static func inMemory() throws -> DatabaseQueue {
        let queue = try DatabaseQueue()
        try migrated.get().backup(to: queue)
        return queue
    }

    private static let migrated = Result<DatabaseQueue, any Error> {
        let queue = try DatabaseQueue()
        try migrator.migrate(queue)
        return queue
    }

    static var migrator: DatabaseMigrator { migrator() }

    static func migrator(summaryFolder: UUID? = nil, presentation: Bool = false) -> DatabaseMigrator {
        var migrator = earlier
        // No folder used to mean the first one; now it means only in Tact. Everything keeps the folder it
        // was really saved in.
        migrator.registerMigration("v17-save-places") { try settlePlaces($0, summaryFolder: summaryFolder) }
        // The mode and the language can be "auto" from here on. What is saved stays as it is; an earlier
        // Tact can't read the new mode, and leaves a library with this in it alone.
        migrator.registerMigration("v18-automatic") { _ in }
        // Live text and Presentation Mode are switched for each meeting. Whoever had Presentation Mode on
        // keeps it in every meeting there is.
        migrator.registerMigration("v19-meeting-switches") { db in
            try db.alter(table: "meeting") { table in
                table.add(column: "showsLive", .boolean).notNull().defaults(to: false)
                table.add(column: "presentation", .boolean).notNull().defaults(to: false)
            }
            if presentation {
                try db.execute(sql: "UPDATE meeting SET presentation = 1")
            }
        }
        // A recording made with Automatic stays so after its first transcript. Which of the earlier ones
        // were isn't known any more: they keep the language they have.
        migrator.registerMigration("v20-detects-language") { db in
            try db.alter(table: "recording") { table in
                table.add(column: "detectsLanguage", .boolean).notNull().defaults(to: false)
            }
        }
        // Whether the user picked the mode. It isn't known of earlier recordings.
        migrator.registerMigration("v21-mode-picked") { db in
            try db.alter(table: "recording") { table in
                table.add(column: "modePicked", .boolean)
            }
        }
        // How many people besides the ones listed; nobody had said so before.
        migrator.registerMigration("v22-others") { db in
            for table in ["meeting", "recording"] {
                try db.alter(table: table) { $0.add(column: "others", .integer) }
            }
        }
        // Which model a plugin asks with the user's own key, and which one in Ollama on this Mac.
        migrator.registerMigration("v23-plugin-models") { db in
            try db.alter(table: "plugin") { table in
                table.add(column: "model", .jsonText).notNull().defaults(to: "{}")
                table.add(column: "ollama", .jsonText).notNull().defaults(to: "{}")
            }
        }
        return migrator
    }

    /// v1 to v16. A new migration goes in `migrator(summaryFolder:presentation:)`.
    private static var earlier: DatabaseMigrator {
        // v1 is the shipped schema: change it with a new migration, never by editing v1.
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.create(table: "folder") { table in
                table.primaryKey("id", .text)
                table.column("name", .text).notNull()
                table.column("path", .text).notNull()
                table.column("position", .integer).notNull()
            }
            try db.create(table: "person") { table in
                table.primaryKey("id", .text)
                table.column("name", .text).notNull()
                table.column("colorIndex", .integer).notNull()
                table.column("isMe", .boolean).notNull().defaults(to: false)
            }
            try db.create(table: "personGroup") { table in
                table.primaryKey("id", .text)
                table.column("name", .text).notNull()
                table.column("memberIDs", .jsonText).notNull()
            }
            try db.create(table: "meeting") { table in
                table.primaryKey("id", .text)
                table.column("name", .text).notNull()
                table.column("colorIndex", .integer).notNull()
                table.column("mode", .text).notNull()
                table.column("language", .text).notNull()
                table.column("folderID", .text).references("folder", onDelete: .setNull)
                table.column("attendeeIDs", .jsonText).notNull()
                table.column("position", .integer).notNull()
            }
            try db.create(table: "voiceClip") { table in
                table.primaryKey("id", .text)
                table.column("personID", .text).notNull().indexed().references("person", onDelete: .cascade)
                table.column("source", .text).notNull()
                table.column("audioPath", .text).notNull()
                table.column("duration", .double).notNull()
                table.column("embedding", .jsonText).notNull()
                table.column("embeddingModelID", .text).notNull()
                table.column("createdAt", .datetime).notNull()
            }
            try db.create(table: "recording") { table in
                table.primaryKey("id", .text)
                table.column("title", .text).notNull()
                table.column("meetingID", .text).indexed().references("meeting", onDelete: .setNull)
                table.column("startedAt", .datetime).notNull().indexed()
                table.column("duration", .double).notNull()
                table.column("mode", .text).notNull()
                table.column("language", .text).notNull()
                table.column("folderID", .text).references("folder", onDelete: .setNull)
                table.column("attendeeIDs", .jsonText).notNull()
                table.column("audioDirectory", .text).notNull()
                table.column("micFileName", .text).notNull()
                table.column("hasSystemTrack", .boolean).notNull()
                table.column("audioDeleted", .boolean).notNull()
                table.column("status", .text).notNull().indexed()
                table.column("waitReason", .text)
                table.column("attempts", .integer).notNull()
                table.column("lastError", .text)
                table.column("nextAttemptAt", .datetime)
                table.column("modelUsed", .text)
                table.column("result", .jsonText)
                table.column("exportPath", .text)
                table.column("exportHash", .text)
            }
        }
        migrator.registerMigration("v2-voice-parts") { db in
            try db.alter(table: "voiceClip") { table in
                table.add(column: "parts", .integer).notNull().defaults(to: 1)
                table.add(column: "recordingID", .text).references("recording", onDelete: .setNull)
            }
        }
        migrator.registerMigration("v3-favorites") { db in
            try db.create(table: "favorite") { table in
                table.primaryKey("id", .text)
                table.column("name", .text).notNull()
                table.column("colorIndex", .integer).notNull()
                table.column("personIDs", .jsonText).notNull()
                table.column("folderID", .text).references("folder", onDelete: .setNull)
                table.column("meetingID", .text).references("meeting", onDelete: .setNull)
                table.column("position", .integer).notNull()
            }
            // Meetings were listed in the sidebar before favorites. Keep them there.
            for row in try Row.fetchAll(db, sql: "SELECT id, name, colorIndex, position FROM meeting") {
                try db.execute(
                    sql: "INSERT INTO favorite (id, name, colorIndex, personIDs, meetingID, position) VALUES (?, ?, ?, '[]', ?, ?)",
                    arguments: [UUID(), row["name"] as DatabaseValue, row["colorIndex"] as DatabaseValue,
                                row["id"] as DatabaseValue, row["position"] as DatabaseValue]
                )
            }
        }
        // A voice clip keeps its voice print only. AppModel deletes the sample files.
        migrator.registerMigration("v4-no-clip-audio") { db in
            try db.alter(table: "voiceClip") { table in
                table.drop(column: "audioPath")
            }
        }
        // Start~end shows everywhere; the end of a paused recording is later than start + length.
        migrator.registerMigration("v5-recording-end") { db in
            try db.alter(table: "recording") { table in
                table.add(column: "endedAt", .datetime)
            }
        }
        // Each meeting can name its transcripts' files from pieces.
        migrator.registerMigration("v6-meeting-file-name") { db in
            try db.alter(table: "meeting") { table in
                table.add(column: "fileName", .text)
            }
        }
        // Connections to services that write summaries. Off until Settings turns plugins on.
        migrator.registerMigration("v7-plugins") { db in
            try db.create(table: "plugin") { table in
                table.primaryKey("id", .text)
                table.column("name", .text).notNull()
                table.column("kind", .text).notNull()
                table.column("position", .integer).notNull()
            }
        }
        // What a plugin connects to, its switch, and when it last passed its test.
        migrator.registerMigration("v8-plugin-connection") { db in
            try db.alter(table: "plugin") { table in
                table.add(column: "connection", .jsonText).notNull().defaults(to: "{}")
                table.add(column: "isOn", .boolean).notNull().defaults(to: false)
                table.add(column: "testedAt", .datetime)
            }
        }
        // A recording's summary from a plugin, and the file it was written to.
        migrator.registerMigration("v9-summary") { db in
            try db.alter(table: "recording") { table in
                table.add(column: "summary", .jsonText)
                table.add(column: "summaryPath", .text)
                table.add(column: "summaryHash", .text)
            }
        }
        // Each meeting's rule for summaries, and the recordings a rule will ask about by itself.
        migrator.registerMigration("v10-summary-rule") { db in
            try db.alter(table: "meeting") { table in
                table.add(column: "summaryRule", .jsonText)
            }
            try db.alter(table: "recording") { table in
                table.add(column: "summaryWaiting", .boolean)
            }
        }
        // How a Codex plugin runs: which Codex, model and effort, and the text it sends.
        migrator.registerMigration("v11-plugin-codex") { db in
            try db.alter(table: "plugin") { table in
                table.add(column: "codex", .jsonText).notNull().defaults(to: "{}")
            }
        }
        // Which Alli app an Alli plugin runs, and what it sends to it.
        migrator.registerMigration("v12-plugin-alli") { db in
            try db.alter(table: "plugin") { table in
                table.add(column: "alli", .jsonText).notNull().defaults(to: "{}")
            }
        }
        // How macOS finds a transcript's and a summary's file after it was renamed or moved.
        migrator.registerMigration("v13-file-bookmarks") { db in
            try db.alter(table: "recording") { table in
                table.add(column: "exportBookmark", .blob)
                table.add(column: "summaryBookmark", .blob)
            }
        }
        // The list reads recordings without their transcripts, so what it needs from them is kept beside
        // them; and the transcripts' text is kept in a table of its own, to search without reading them.
        migrator.registerMigration("v13-recording-list") { db in
            try db.alter(table: "recording") { table in
                table.add(column: "speakerPersonIDs", .jsonText).notNull().defaults(to: "[]")
                table.add(column: "speakerCount", .integer).notNull().defaults(to: 0)
                table.add(column: "hasTranscript", .boolean).notNull().defaults(to: false)
                table.add(column: "hasSummary", .boolean).notNull().defaults(to: false)
            }
            try db.create(table: "recordingText") { table in
                table.primaryKey("recordingID", .blob).references("recording", onDelete: .cascade)
                table.column("text", .text).notNull()
            }
            try db.execute(sql: "UPDATE recording SET hasSummary = 1 WHERE summary IS NOT NULL")
            let decoder = Recording.databaseJSONDecoder(for: "result")
            let encoder = Recording.databaseJSONEncoder(for: "speakerPersonIDs")
            // One at a time: all of them can be more than the Mac's memory.
            for id in try DatabaseValue.fetchAll(db, sql: "SELECT id FROM recording WHERE result IS NOT NULL") {
                guard let row = try Row.fetchOne(db, sql: "SELECT id, result FROM recording WHERE id = ?", arguments: [id]) else {
                    continue
                }
                let data: Data
                switch (row["result"] as DatabaseValue).storage {
                case .string(let json): data = Data(json.utf8)
                case .blob(let blob): data = blob
                default: continue
                }
                guard let result = try? decoder.decode(MeetingResult.self, from: data) else {
                    continue
                }
                let people = String(bytes: try encoder.encode(result.speakers.compactMap(\.personID)), encoding: .utf8) ?? "[]"
                try db.execute(
                    sql: "UPDATE recording SET speakerPersonIDs = ?, speakerCount = ?, hasTranscript = 1 WHERE id = ?",
                    arguments: [people, result.speakers.count, row["id"] as DatabaseValue]
                )
                try db.execute(
                    sql: "INSERT INTO recordingText (recordingID, text) VALUES (?, ?)",
                    arguments: [row["id"] as DatabaseValue, Recording.searchText(result)]
                )
            }
        }
        // Where a recording was paused, so a place in its audio gives the right time of day.
        migrator.registerMigration("v14-recording-pauses") { db in
            try db.alter(table: "recording") { table in
                table.add(column: "pauses", .jsonText)
            }
        }
        // The transcript and the summary are most of a library's size. In a table of their own, the list
        // is read without going past them, and a new title is saved without writing them again.
        migrator.registerMigration("v15-recording-body", migrate: moveBodies)
        // What each transcript's text is made of, so a search reads only the ones that can match.
        migrator.registerMigration("v16-search-index", migrate: numberTexts)
        // How a Claude Code plugin runs, the same parts as a Codex plugin's.
        migrator.registerMigration("v17-plugin-claude") { db in
            try db.alter(table: "plugin") { table in
                table.add(column: "claude", .jsonText).notNull().defaults(to: "{}")
            }
        }
        return migrator
    }

    /// One at a time: the pages one leaves are used by the next, so the file doesn't double in size.
    private static func moveBodies(_ db: Database) throws {
        try db.create(table: "recordingBody") { table in
            table.primaryKey("recordingID", .blob).references("recording", onDelete: .cascade)
            table.column("result", .jsonText)
            table.column("summary", .jsonText)
        }
        let ids = try DatabaseValue.fetchAll(db, sql: "SELECT id FROM recording WHERE result IS NOT NULL OR summary IS NOT NULL")
        for id in ids {
            try db.execute(
                sql: "INSERT INTO recordingBody (recordingID, result, summary) SELECT id, result, summary FROM recording WHERE id = ?",
                arguments: [id]
            )
            try db.execute(sql: "UPDATE recording SET result = NULL, summary = NULL WHERE id = ?", arguments: [id])
        }
        try db.alter(table: "recording") { table in
            table.drop(column: "result")
            table.drop(column: "summary")
        }
    }

    /// The index knows a text by a number, which stays the same only in a column of its own. It starts
    /// empty: `Library.indexTexts` fills it after launch, and a text it lacks is read by every search.
    private static func numberTexts(_ db: Database) throws {
        try db.rename(table: "recordingText", to: "oldRecordingText")
        try db.create(table: "recordingText") { table in
            table.primaryKey("id", .integer)
            table.column("recordingID", .blob).notNull().unique().references("recording", onDelete: .cascade)
            table.column("indexed", .boolean).notNull().defaults(to: false)
            table.column("text", .text).notNull()
        }
        try db.execute(sql: """
            INSERT INTO recordingText (recordingID, text) SELECT recordingID, text FROM oldRecordingText;
            DROP TABLE oldRecordingText;
            CREATE INDEX recordingTextNotIndexed ON recordingText(id) WHERE indexed = 0;
            """)
        try SearchIndex.create(in: db)
    }

    private static func settlePlaces(_ db: Database, summaryFolder: UUID?) throws {
        try db.alter(table: "recording") { table in
            table.add(column: "summaryFolderID", .text).references("folder", onDelete: .setNull)
        }
        let folders = try Row.fetchAll(db, sql: "SELECT id, path FROM folder ORDER BY position")
            .map { row in (id: row["id"] as UUID, path: row["path"] as String) }
        guard let first = folders.first?.id else {
            // They waited for a folder to be added. Without one is fine now.
            try db.execute(
                sql: "UPDATE recording SET lastError = NULL WHERE exportPath IS NULL AND status = 'done' AND lastError LIKE ?",
                arguments: [Recording.fileErrorPrefix + "%"]
            )
            return
        }
        let settings = folders.first { $0.id == summaryFolder }?.id
        let places = try settleMeetings(db, folders: folders.map(\.id), first: first, settings: settings)
        let holding = { (path: String?) in
            path.flatMap { path in folders.first { $0.path == (path as NSString).deletingLastPathComponent } }?.id
        }
        let rows = try Row.fetchAll(db, sql: "SELECT id, meetingID, folderID, exportPath, summaryPath, hasSummary FROM recording")
        for row in rows {
            let folder = row["folderID"] as UUID? ?? holding(row["exportPath"]) ?? first
            let usual = (row["meetingID"] as UUID?).flatMap { places[$0] } ?? (transcripts: first, summaries: settings)
            var summary: UUID?
            if row["hasSummary"] as Bool {
                summary = holding(row["summaryPath"]) ?? usual.summaries ?? folder
            } else if usual.summaries == nil, folder != usual.transcripts {
                // Its summary, if one is made, goes beside the transcript as it would have.
                summary = folder
            }
            try db.execute(sql: "UPDATE recording SET folderID = ?, summaryFolderID = ? WHERE id = ?",
                           arguments: [folder, summary, row["id"] as UUID])
        }
    }

    /// A meeting's summaries went where Settings said, beside the transcript, or to a folder of its own.
    /// Returns where each meeting's went: no folder for its summaries is beside the transcript.
    private static func settleMeetings(_ db: Database, folders: [UUID], first: UUID,
                                       settings: UUID?) throws -> [UUID: (transcripts: UUID, summaries: UUID?)] {
        var places: [UUID: (transcripts: UUID, summaries: UUID?)] = [:]
        for row in try Row.fetchAll(db, sql: "SELECT id, folderID, summaryRule FROM meeting") {
            let id: UUID = row["id"]
            let folder = row["folderID"] as UUID? ?? first
            let stored = (row["summaryRule"] as String?).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) }
            var rule = stored as? [String: Any] ?? [:]
            let place = rule.removeValue(forKey: "place") as? String
            let named = place == "beside" ? nil : place.flatMap(UUID.init(uuidString:)) ?? settings
            let summaries = named.flatMap { folders.contains($0) ? $0 : nil }
            places[id] = (folder, summaries)
            rule["folderID"] = (summaries ?? folder).uuidString
            let json = String(bytes: try JSONSerialization.data(withJSONObject: rule), encoding: .utf8)
            try db.execute(sql: "UPDATE meeting SET folderID = ?, summaryRule = ? WHERE id = ?", arguments: [folder, json, id])
        }
        return places
    }
}

/// Opening the file, and the copy kept before an update.
extension AppDatabase {
    /// A pool needs its second file and a third, through which it shares memory with whatever else has the library
    /// open. Where those can't be had (no room left to make them, a home folder on a server), the library opens with
    /// one connection that has it to itself: everything in turn, and still every note there. Alone with the library,
    /// SQLite keeps in its own memory what the third file is for, so a library that has been a pool opens too.
    private static func connect(to url: URL) throws -> any DatabaseWriter {
        do {
            return try DatabasePool(path: url.path)
        } catch {
            let pool = String(describing: error)
            logger.error("The library opens without a pool: \(pool, privacy: .public)")
            var alone = Configuration()
            // Said before the library is first read: after that it is too late to do without the third file.
            alone.prepareDatabase { try $0.execute(sql: "PRAGMA locking_mode = EXCLUSIVE") }
            return try DatabaseQueue(path: url.path, configuration: alone)
        }
    }

    private static let logger = Logger(subsystem: "Kryptic.Tact", category: "AppDatabase")

    /// The library as it was before the last update that changed it, kept a week beside it.
    static func backup(of url: URL) -> URL {
        url.deletingPathExtension().appendingPathExtension("before-update.sqlite")
    }

    /// Brings the library's main file up to date and closes it: then that file alone is all of the library, and can be
    /// copied. Copying can open and close the file, which would take away the locks a connection of this process has
    /// on it. False, with the library still open, when something else is using it.
    private static func letGo(_ library: any DatabaseWriter) -> Bool {
        do {
            _ = try library.writeWithoutTransaction { try $0.checkpoint(.truncate) }
            try library.close()
            return true
        } catch {
            return false
        }
    }

    /// `write` puts the library at the place it is given. A copy of its file is instant, and on the Mac's own disk
    /// shares its space with the library until that changes. Without room for it the update goes on: a migration
    /// that fails leaves the library as it was.
    private static func keep(as backup: URL, _ write: (URL) throws -> Void) {
        let files = FileManager.default
        let copy = backup.appendingPathExtension("new")
        try? files.removeItem(at: copy)
        do {
            try write(copy)
            try files.setAttributes([.modificationDate: Date()], ofItemAtPath: copy.path)
            try? files.removeItem(at: backup)
            try files.moveItem(at: copy, to: backup)
        } catch {
            try? files.removeItem(at: copy)
        }
    }

    private static func forget(_ backup: URL) {
        let kept = try? FileManager.default.attributesOfItem(atPath: backup.path)[.modificationDate] as? Date
        if let kept, Date().timeIntervalSince(kept) > 7 * 86_400 {
            try? FileManager.default.removeItem(at: backup)
        }
    }
}
