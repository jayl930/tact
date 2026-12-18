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

    /// Nil when `body` doesn't say `text`. Case is ignored; lines are split at line breaks. Searched as
    /// one NSString: hundreds of long transcripts are looked through on each search.
    public init?(finding text: String, in body: String) {
        let text = text.precomposedStringWithCanonicalMapping
        guard !text.isEmpty else {
            return nil
        }
        let all = body as NSString
        var count = 0
        var first: NSRange?
        var rest = NSRange(location: 0, length: all.length)
        while rest.length > 0 {
            let found = all.range(of: text, options: Self.options, range: rest)
            if found.location == NSNotFound {
                break
            }
            count += 1
            first = first ?? found
            let next = found.location + max(found.length, 1)
            rest = NSRange(location: next, length: all.length - next)
        }
        guard let first else {
            return nil
        }
        self.count = count
        let lineRange = all.lineRange(for: first)
        let start = first.location - lineRange.location
        let line = all.substring(with: lineRange).trimmingCharacters(in: .newlines) as NSString
        let before = line.substring(to: start)
        let after = line.substring(from: min(line.length, start + first.length))
        self.before = before.count > Self.context ? "… " + before.suffix(Self.context).trimmingCharacters(in: .whitespaces) : before
        self.found = all.substring(with: first)
        self.after = after.count > Self.context * 3 ? String(after.prefix(Self.context * 3)) + " …" : after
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
