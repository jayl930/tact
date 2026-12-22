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

    /// Saves the transcript and summary it has now. The recording itself must be saved already.
    func saveBody(in db: Database) throws {
        try RecordingBody(recordingID: id, result: result, summary: summary).save(db)
        if let result {
            try SearchIndex.store(Self.searchText(result), of: id, in: db)
        }
    }
}
