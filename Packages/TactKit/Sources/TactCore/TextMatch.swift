import Foundation

/// Where a search was found in one transcript: how many times, and the first line that says it, cut
/// around the words so the list can show them.
public struct TextMatch: Sendable, Hashable {
    public var count: Int
    /// The first line that says it: what comes before, the words as written there, what comes after.
    public var before: String
    public var found: String
    public var after: String

    /// How much of the line to keep on each side of the words.
    static let context = 24

    /// Nil when `body` doesn't say `text`. Case is ignored; lines are split at line breaks.
    public init?(finding text: String, in body: String) {
        let text = text.precomposedStringWithCanonicalMapping
        var body = body
        body.makeContiguousUTF8()
        guard let (count, first) = Self.places(of: text, in: body) else {
            return nil
        }
        self.count = count
        let line = body.lineRange(for: first)
        let before = body[line.lowerBound..<first.lowerBound]
        let after = body[first.upperBound..<line.upperBound].trimmingCharacters(in: .newlines)
        self.before = before.count > Self.context ? "… " + before.suffix(Self.context).trimmingCharacters(in: .whitespaces) : String(before)
        self.found = String(body[first])
        self.after = after.count > Self.context * 3 ? String(after.prefix(Self.context * 3)) + " …" : after
    }

    /// How often `body` says `text`, and where first. Hundreds of long transcripts are looked through on
    /// each search, and a letter can be in one thousands of times, so the bytes themselves are compared.
    /// That only knows the case of A to Z; for text with other letters that have a case, String looks.
    private static func places(of text: String, in body: String) -> (count: Int, first: Range<String.Index>)? {
        guard text.unicodeScalars.allSatisfy({ $0.isASCII || !$0.properties.isCased }) else {
            let found = ranges(of: text, in: body)
            return found.first.map { (found.count, $0) }
        }
        let wanted = text.utf8.map(lowercased)
        let found = body.utf8.withContiguousStorageIfAvailable { body in
            wanted.withUnsafeBufferPointer { places(of: $0, in: body) }
        }
        guard let found = found ?? nil else {
            return nil
        }
        let start = body.utf8.index(body.startIndex, offsetBy: found.first)
        return (found.count, start..<body.utf8.index(start, offsetBy: wanted.count))
    }

    private static func places(of wanted: UnsafeBufferPointer<UInt8>, in body: UnsafeBufferPointer<UInt8>)
        -> (count: Int, first: Int)? {
        var count = 0
        var first = 0
        var place = 0
        while !wanted.isEmpty, place + wanted.count <= body.count {
            var same = 0
            while same < wanted.count, lowercased(body[place + same]) == wanted[same] {
                same += 1
            }
            guard same == wanted.count else {
                place += 1
                continue
            }
            if count == 0 {
                first = place
            }
            count += 1
            place += wanted.count
        }
        return count > 0 ? (count, first) : nil
    }

    private static func lowercased(_ byte: UInt8) -> UInt8 {
        byte >= 0x41 && byte <= 0x5A ? byte | 0x20 : byte
    }

    /// Literal: transcripts are written precomposed, and Unicode-aware comparison is many times slower.
    static let options: String.CompareOptions = [.caseInsensitive, .literal]

    /// Ranges of `text` in `line`, case ignored, for marking every place it is said.
    public static func ranges(of text: String, in line: String) -> [Range<String.Index>] {
        let text = text.precomposedStringWithCanonicalMapping
        guard !text.isEmpty else {
            return []
        }
        var found: [Range<String.Index>] = []
        var start = line.startIndex
        while start < line.endIndex,
              let range = line.range(of: text, options: options, range: start..<line.endIndex) {
            found.append(range)
            start = range.upperBound
        }
        return found
    }
}
