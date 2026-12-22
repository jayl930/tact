import Foundation
import GRDB

/// Finds the transcripts that can have a search in them without reading their text. SQLite's own
/// tokenizers can't: they find whole words, or three letters and more, and most Korean words are two
/// syllables with a particle after them. So each text is indexed by its pairs of neighbouring letters:
/// "견적서" is 견적 and 적서. A text with all of a search's pairs may still have them apart, so what is
/// found here is read and searched as written.
///
/// The index is made from `recordingText` and can be made again, so nothing depends on it: a text not
/// in it yet is read by every search, and a damaged index is thrown away rather than keep a transcript
/// from being saved.
enum SearchIndex {
    /// Pairs asked for at most. More make a long pasted text slower to look for, not better found.
    static let queryPairs = 64

    /// Saves the text of a recording and indexes it, unless it is the text it has already.
    static func store(_ text: String, of recordingID: Recording.ID, in db: Database) throws {
        let same = try Bool.fetchOne(db, sql: "SELECT text = ? FROM recordingText WHERE recordingID = ?", arguments: [text, recordingID])
        if same == true {
            return
        }
        // The same number for the new text: a search that is running still finds it.
        try db.execute(sql: """
            INSERT INTO recordingText (recordingID, text) VALUES (?, ?)
            ON CONFLICT (recordingID) DO UPDATE SET text = excluded.text, indexed = 0
            """, arguments: [recordingID, text])
        if let id = try Int64.fetchOne(db, sql: "SELECT id FROM recordingText WHERE recordingID = ?", arguments: [recordingID]) {
            try index(text, as: id, in: db)
        }
    }

    /// Takes a recording's text out, before the recording is deleted and its text with it.
    static func remove(_ recordingID: Recording.ID, in db: Database) throws {
        if let id = try Int64.fetchOne(db, sql: "SELECT id FROM recordingText WHERE recordingID = ?", arguments: [recordingID]) {
            try surviving(db) {
                try db.execute(sql: "DELETE FROM recordingPairs WHERE rowid = ?", arguments: [id])
            }
        }
    }

    /// Indexes some of the texts that aren't yet. False once there are none, or when it can't.
    static func indexSome(_ count: Int, in db: Database) throws -> Bool {
        let rows = try Row.fetchAll(db, sql: "SELECT id, text FROM recordingText WHERE indexed = 0 LIMIT ?", arguments: [count])
        for row in rows where try !index(row["text"], as: row["id"], in: db) {
            return false
        }
        return !rows.isEmpty
    }

    @discardableResult
    private static func index(_ text: String, as id: Int64, in db: Database) throws -> Bool {
        try surviving(db) {
            try db.execute(sql: "DELETE FROM recordingPairs WHERE rowid = ?", arguments: [id])
            try db.execute(sql: "INSERT INTO recordingPairs (rowid, pairs) VALUES (?, ?)", arguments: [id, pairs(of: text)])
            try db.execute(sql: "UPDATE recordingText SET indexed = 1 WHERE id = ?", arguments: [id])
        }
    }

    /// Runs a change of the index. If the index turns out damaged it is emptied and the change tried once
    /// more; if even that fails, every text counts as not indexed. Either way what is being saved or
    /// deleted goes on. Returns whether the change was made.
    @discardableResult
    private static func surviving(_ db: Database, _ change: () throws -> Void) throws -> Bool {
        if try succeeds(db, change) {
            return true
        }
        let isMended = try succeeds(db) {
            try db.execute(sql: "INSERT INTO recordingPairs (recordingPairs) VALUES ('delete-all')")
        }
        try db.execute(sql: "UPDATE recordingText SET indexed = 0 WHERE indexed = 1")
        return try isMended && succeeds(db, change)
    }

    /// False, with nothing changed, when the index is damaged.
    private static func succeeds(_ db: Database, _ change: () throws -> Void) throws -> Bool {
        do {
            try db.inSavepoint {
                try change()
                return .commit
            }
            return true
        } catch let error as DatabaseError where error.resultCode == .SQLITE_CORRUPT {
            return false
        }
    }

    /// Only the pairs are kept, not what they were made from: about a tenth of the texts' size.
    static func create(in db: Database) throws {
        try db.execute(sql: """
            CREATE VIRTUAL TABLE recordingPairs USING fts5(pairs, content='', contentless_delete=1, detail=none, tokenize='ascii')
            """)
    }

    /// The texts, by their number, that have every pair of `search`, and the ones not indexed yet.
    static func candidates(for search: String, in db: Database) throws -> [Int64] {
        guard let query = query(for: search) else {
            return []
        }
        do {
            return try Int64.fetchAll(db, sql: """
                SELECT rowid FROM recordingPairs WHERE recordingPairs MATCH ?
                UNION SELECT id FROM recordingText WHERE indexed = 0
                """, arguments: [query])
        } catch let error as DatabaseError where error.resultCode == .SQLITE_CORRUPT {
            // Damaged: read them all. The next text saved starts it over.
            return try Int64.fetchAll(db, sql: "SELECT id FROM recordingText")
        }
    }

    /// Every pair once, and the last letter alone, so a search for one letter finds it there too. Written
    /// as the letters' numbers: SQLite would split the text at spaces and signs, which are searched too.
    static func pairs(of text: String) -> String {
        let letters = letters(of: text)
        guard let last = letters.last else {
            return ""
        }
        var pairs: Set<UInt32> = []
        for index in letters.indices.dropLast() {
            pairs.insert(UInt32(letters[index]) << 16 | UInt32(letters[index + 1]))
        }
        var written: [UInt8] = []
        written.reserveCapacity(pairs.count * 9 + 4)
        for pair in pairs {
            write(UInt16(pair >> 16), to: &written)
            write(UInt16(truncatingIfNeeded: pair), to: &written)
            written.append(UInt8(ascii: " "))
        }
        write(last, to: &written)
        return String(bytes: written, encoding: .utf8) ?? ""
    }

    /// The pairs of `search`, or anything that starts with its one letter. Nil for an empty one.
    static func query(for search: String) -> String? {
        let letters = letters(of: search)
        guard letters.count > 1 else {
            return letters.first.map { "\"\(hex([$0]))\"*" }
        }
        var pairs: Set<String> = []
        for index in letters.indices.dropLast() where pairs.count < queryPairs {
            pairs.insert("\"\(hex([letters[index], letters[index + 1]]))\"")
        }
        return pairs.joined(separator: " AND ")
    }

    /// Composed first, as the text is stored: some letters with marks have a composed form only in
    /// lower case, and composing after would join what the text keeps apart.
    private static func letters(of text: String) -> [UInt16] {
        Array(text.precomposedStringWithCanonicalMapping.lowercased().utf16)
    }

    private static func hex(_ letters: [UInt16]) -> String {
        var written: [UInt8] = []
        for letter in letters {
            write(letter, to: &written)
        }
        return String(bytes: written, encoding: .utf8) ?? ""
    }

    private static func write(_ letter: UInt16, to written: inout [UInt8]) {
        for shift in [12, 8, 4, 0] as [UInt16] {
            let digit = UInt8(letter >> shift & 0xF)
            written.append(digit < 10 ? UInt8(ascii: "0") + digit : UInt8(ascii: "a") + digit - 10)
        }
    }
}
