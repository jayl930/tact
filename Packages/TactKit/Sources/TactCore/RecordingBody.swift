import Foundation
import GRDB
import TactEngineKit

/// A recording's transcript and summary, in a table of their own beside its row in `recording`. A
/// `Recording` has them as properties, but reads and saves without them: whoever needs them asks here.
struct RecordingBody: Codable, FetchableRecord, PersistableRecord {
    var recordingID: Recording.ID
    var result: MeetingResult?
    var summary: MeetingSummary?
}

extension Recording {
    /// A recording with its transcript and summary.
    public static func whole(_ id: Recording.ID, in db: Database) throws -> Recording? {
        guard var recording = try Recording.fetchOne(db, key: id) else {
            return nil
        }
        if let body = try RecordingBody.fetchOne(db, key: id) {
            recording.result = body.result
            recording.summary = body.summary
        }
        return recording
    }

    /// Saves the transcript, with its text to search, and the summary. One it doesn't have stays as it is stored:
    /// each is in a column of its own, written by itself. The recording itself must be saved already.
    func saveBody(in db: Database) throws {
        if let result {
            try save(result, as: "result", in: db)
            try SearchIndex.store(Self.searchText(result), of: id, in: db)
        }
        if let summary {
            try save(summary, as: "summary", in: db)
        }
    }

    /// Writes one column of `recordingBody`, as `RecordingBody` reads it.
    private func save(_ part: some Encodable, as column: String, in db: Database) throws {
        let data = try RecordingBody.databaseJSONEncoder(for: column).encode(part)
        guard let json = String(bytes: data, encoding: .utf8) else {
            throw CocoaError(.fileWriteInapplicableStringEncoding)
        }
        try db.execute(sql: """
            INSERT INTO recordingBody (recordingID, \(column)) VALUES (?, ?)
            ON CONFLICT (recordingID) DO UPDATE SET \(column) = excluded.\(column)
            """, arguments: [id, json])
    }
}
