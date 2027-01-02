import Foundation
import GRDB

/// Looking for words in the transcripts.
extension Library {
    /// Indexes the transcripts that aren't yet: all of them after the update that brought the index, none after
    /// that. Each is a change of its own, so what the user saves meanwhile waits for one of them at most.
    public nonisolated func indexTexts() async {
        do {
            while try await db.write({ try SearchIndex.indexNext(in: $0) }) {}
        } catch {
            logger.error("Indexing stopped: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The transcripts that say `text`, with how often and the first line that does. Reads only the
    /// text of those that can, off the main actor and all in one read, which ends when its task is cancelled.
    public nonisolated func transcripts(saying text: String) async throws -> [Recording.ID: TextMatch] {
        do {
            return try await db.read { db in
                var found: [Recording.ID: TextMatch] = [:]
                // One by one: a common word is in most of them, and all their text together is large.
                let statement = try db.makeStatement(sql: "SELECT recordingID, text FROM recordingText WHERE id = ?")
                for id in try SearchIndex.candidates(for: text, in: db) {
                    guard let row = try Row.fetchOne(statement, arguments: [id]) else {
                        continue
                    }
                    if let match = TextMatch(finding: text, in: row["text"] as String) {
                        found[row["recordingID"] as UUID] = match
                    }
                }
                return found
            }
        } catch {
            // Stopped for the next search is no failure.
            if !(error is CancellationError) {
                logger.error("Search failed: \(error.localizedDescription, privacy: .public)")
            }
            throw error
        }
    }
}
