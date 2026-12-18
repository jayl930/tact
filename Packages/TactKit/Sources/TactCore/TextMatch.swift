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
        guard !text.isEmpty else {
            return nil
        }
        var count = 0
        var first: (line: String, range: Range<String.Index>)?
        for part in body.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = String(part)
            let hits = Self.ranges(of: text, in: line)
            count += hits.count
            if first == nil, let hit = hits.first {
                first = (line, hit)
            }
        }
        guard let first else {
            return nil
        }
        self.count = count
        let line = first.line
        let before = line[line.startIndex..<first.range.lowerBound]
        let after = line[first.range.upperBound...]
        self.before = before.count > Self.context ? "… " + before.suffix(Self.context).trimmingCharacters(in: .whitespaces) : String(before)
        self.found = String(line[first.range])
        self.after = after.count > Self.context * 3 ? String(after.prefix(Self.context * 3)) + " …" : String(after)
    }

    /// Ranges of `text` in `line`, case ignored, for marking every place it is said.
    public static func ranges(of text: String, in line: String) -> [Range<String.Index>] {
        guard !text.isEmpty else {
            return []
        }
        var found: [Range<String.Index>] = []
        var start = line.startIndex
        while start < line.endIndex,
              let range = line.range(of: text, options: .caseInsensitive, range: start..<line.endIndex) {
            found.append(range)
            start = range.upperBound
        }
        return found
    }
}
