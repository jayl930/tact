import Foundation
import GRDB

/// Opens the SQLite library and applies migrations. Only the app process opens it.
public enum AppDatabase {
    public static func open(at url: URL) throws -> DatabaseQueue {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let queue = try DatabaseQueue(path: url.path)
        try migrator.migrate(queue)
        return queue
    }

    public static func inMemory() throws -> DatabaseQueue {
        let queue = try DatabaseQueue()
        try migrator.migrate(queue)
        return queue
    }

    static var migrator: DatabaseMigrator {
        // v1 is the shipped schema: change it with a new migration, never by editing v1.
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.create(table: "folder") { t in
                t.primaryKey("id", .text)
                t.column("name", .text).notNull()
                t.column("path", .text).notNull()
                t.column("position", .integer).notNull()
            }
            try db.create(table: "person") { t in
                t.primaryKey("id", .text)
                t.column("name", .text).notNull()
                t.column("colorIndex", .integer).notNull()
                t.column("isMe", .boolean).notNull().defaults(to: false)
            }
            try db.create(table: "personGroup") { t in
                t.primaryKey("id", .text)
                t.column("name", .text).notNull()
                t.column("memberIDs", .jsonText).notNull()
            }
            try db.create(table: "meeting") { t in
                t.primaryKey("id", .text)
                t.column("name", .text).notNull()
                t.column("colorIndex", .integer).notNull()
                t.column("mode", .text).notNull()
                t.column("language", .text).notNull()
                t.column("folderID", .text).references("folder", onDelete: .setNull)
                t.column("attendeeIDs", .jsonText).notNull()
                t.column("position", .integer).notNull()
            }
            try db.create(table: "voiceClip") { t in
                t.primaryKey("id", .text)
                t.column("personID", .text).notNull().indexed().references("person", onDelete: .cascade)
                t.column("source", .text).notNull()
                t.column("audioPath", .text).notNull()
                t.column("duration", .double).notNull()
                t.column("embedding", .jsonText).notNull()
                t.column("embeddingModelID", .text).notNull()
                t.column("createdAt", .datetime).notNull()
            }
            try db.create(table: "recording") { t in
                t.primaryKey("id", .text)
                t.column("title", .text).notNull()
                t.column("meetingID", .text).indexed().references("meeting", onDelete: .setNull)
                t.column("startedAt", .datetime).notNull().indexed()
                t.column("duration", .double).notNull()
                t.column("mode", .text).notNull()
                t.column("language", .text).notNull()
                t.column("folderID", .text).references("folder", onDelete: .setNull)
                t.column("attendeeIDs", .jsonText).notNull()
                t.column("audioDirectory", .text).notNull()
                t.column("micFileName", .text).notNull()
                t.column("hasSystemTrack", .boolean).notNull()
                t.column("audioDeleted", .boolean).notNull()
                t.column("status", .text).notNull().indexed()
                t.column("waitReason", .text)
                t.column("attempts", .integer).notNull()
                t.column("lastError", .text)
                t.column("nextAttemptAt", .datetime)
                t.column("modelUsed", .text)
                t.column("result", .jsonText)
                t.column("exportPath", .text)
                t.column("exportHash", .text)
            }
        }
        migrator.registerMigration("v2-voice-parts") { db in
            try db.alter(table: "voiceClip") { t in
                t.add(column: "parts", .integer).notNull().defaults(to: 1)
                t.add(column: "recordingID", .text).references("recording", onDelete: .setNull)
            }
        }
        migrator.registerMigration("v3-favorites") { db in
            try db.create(table: "favorite") { t in
                t.primaryKey("id", .text)
                t.column("name", .text).notNull()
                t.column("colorIndex", .integer).notNull()
                t.column("personIDs", .jsonText).notNull()
                t.column("folderID", .text).references("folder", onDelete: .setNull)
                t.column("meetingID", .text).references("meeting", onDelete: .setNull)
                t.column("position", .integer).notNull()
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
            try db.alter(table: "voiceClip") { t in
                t.drop(column: "audioPath")
            }
        }
        return migrator
    }
}
