import Foundation
import GRDB

/// Finds the transcripts that can have a search in them without reading their text. SQLite's own
/// tokenizers can't: they find whole words, or three letters and more, and most Korean words are two
/// syllables with a particle after them. So each text is indexed by its pairs of neighbouring letters:
/// "견적서" is 견적 and 적서. A text with all of a search's pairs may still have them apart, so what is
/// found here is read and searched as written.
enum SearchIndex {
    /// Replaces the text of a recording, and its place in the index. A trigger takes the old one out.
    static func store(_ text: String, of recordingID: some DatabaseValueConvertible, in db: Database) throws {
        try db.execute(sql: "DELETE FROM recordingText WHERE recordingID = ?", arguments: [recordingID])
        try db.execute(sql: "INSERT INTO recordingText (recordingID, text) VALUES (?, ?)", arguments: [recordingID, text])
        try db.execute(sql: "INSERT INTO recordingPairs (rowid, pairs) VALUES (?, ?)", arguments: [db.lastInsertedRowID, pairs(of: text)])
    }

    /// The texts, by their number, that have every pair of `search`.
    static func candidates(for search: String, in db: Database) throws -> [Int64] {
        guard let query = query(for: search) else {
            return []
        }
        return try Int64.fetchAll(db, sql: "SELECT rowid FROM recordingPairs WHERE recordingPairs MATCH ?", arguments: [query])
    }

    /// Every pair once, and the last letter alone, so a search for one letter finds it there too. Written
    /// as the letters' numbers: SQLite would split the text at spaces and signs, which are searched too.
    static func pairs(of text: String) -> String {
        let letters = letters(of: text)
        guard let last = letters.last else {
            return ""
        }
        var pairs: Set<UInt32> = []
        for (one, next) in zip(letters, letters.dropFirst()) {
            pairs.insert(UInt32(one) << 16 | UInt32(next))
        }
        return (pairs.map { hex($0, digits: 8) } + [hex(UInt32(last), digits: 4)]).joined(separator: " ")
    }

    /// All the pairs of `search`, or anything that starts with its one letter. Nil for an empty one.
    static func query(for search: String) -> String? {
        let letters = letters(of: search)
        guard letters.count > 1 else {
            return letters.first.map { "\"\(hex(UInt32($0), digits: 4))\"*" }
        }
        let pairs = Set(zip(letters, letters.dropFirst()).map { UInt32($0) << 16 | UInt32($1) })
        return pairs.map { "\"\(hex($0, digits: 8))\"" }.joined(separator: " AND ")
    }

    private static func letters(of text: String) -> [UInt16] {
        Array(text.lowercased().precomposedStringWithCanonicalMapping.utf16)
    }

    private static func hex(_ value: UInt32, digits: Int) -> String {
        let hex = String(value, radix: 16)
        return String(repeating: "0", count: digits - hex.count) + hex
    }
}
