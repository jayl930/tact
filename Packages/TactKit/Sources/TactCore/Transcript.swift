import Foundation
import TactEngineKit

/// What one speaker says until someone else talks: consecutive lines, read as one paragraph.
public struct TranscriptParagraph: Identifiable, Hashable, Sendable {
    /// Positions of its lines in `MeetingResult.segments`.
    public var lines: [Int]
    public var speaker: Int
    public var start: Double
    public var end: Double

    /// Its first line's position, which no other paragraph shares.
    public var id: Int { lines.first ?? -1 }
}

/// A word and when it starts. In Japanese and Chinese, which don't put spaces between words, a character.
public struct TranscriptWord: Hashable, Sendable {
    public var text: String
    public var start: Double
}

/// Reading, following and correcting a finished transcript.
public enum Transcript {
    /// Whether anyone says anything in it. A recording of silence has nothing to summarize.
    public static func hasSpeech(_ result: MeetingResult) -> Bool {
        result.segments.contains { !trimmed($0).isEmpty }
    }

    /// Two voices named as the same person (Tact split them) read as one speaker.
    public static func paragraphs(_ result: MeetingResult) -> [TranscriptParagraph] {
        let mains = Dictionary(result.groups.flatMap { group in group.voices.map { ($0.index, group.main.index) } }) { first, _ in first }
        func same(_ a: Int, _ b: Int) -> Bool {
            a == b || mains[a] != nil && mains[a] == mains[b]
        }
        var paragraphs: [TranscriptParagraph] = []
        for (index, segment) in result.segments.enumerated() where !trimmed(segment).isEmpty {
            if var last = paragraphs.last, same(last.speaker, segment.speaker) {
                last.lines.append(index)
                last.end = max(last.end, segment.end)
                paragraphs[paragraphs.count - 1] = last
            } else {
                paragraphs.append(TranscriptParagraph(lines: [index], speaker: segment.speaker, start: segment.start, end: segment.end))
            }
        }
        return paragraphs
    }

    /// Only what one speaker says, in any of their voices.
    public static func paragraphs(_ paragraphs: [TranscriptParagraph], of group: SpeakerGroup) -> [TranscriptParagraph] {
        paragraphs.filter { group.contains($0.speaker) }
    }

    /// What goes between two words or lines in this language.
    public static func separator(language: String) -> String {
        ["ja", "zh"].contains(language.prefix(2).lowercased()) ? "" : " "
    }

    public static func text(of paragraph: TranscriptParagraph, in segments: [Segment], language: String) -> String {
        paragraph.lines.map { trimmed(segments[$0]) }.joined(separator: separator(language: language))
    }

    /// The line's words. Without word times that still fit the text, they are spread over the line by length.
    public static func words(of segment: Segment, language: String) -> [TranscriptWord] {
        let words = split(segment.text, language: language)
        if let starts = segment.wordStarts, starts.count == words.count {
            return zip(words, starts).map { TranscriptWord(text: $0, start: $1) }
        }
        let total = Double(max(1, words.reduce(0) { $0 + $1.count }))
        var before = 0
        return words.map { word in
            defer { before += word.count }
            return TranscriptWord(text: word, start: segment.start + (segment.end - segment.start) * Double(before) / total)
        }
    }

    /// The line being said at `time`: the last one that has started.
    public static func line(at time: Double, in segments: [Segment]) -> Int? {
        segments.indices.last { segments[$0].start <= time && !trimmed(segments[$0]).isEmpty }
    }

    /// Which of the lines that start at the same moment as it a line is: 0 for the first of them, as nearly
    /// every line is. Two people can start at once, each on their own track, and when they start does not
    /// tell their lines apart. Their order does: it stays when lines before them are taken out. 0 too for
    /// a line the transcript doesn't have.
    public static func nth(of line: Int, in segments: [Segment]) -> Int {
        guard segments.indices.contains(line) else {
            return 0
        }
        // Lines are in the order of their starts, so those that start together are next to each other.
        // Only they are looked at: this is asked each time the text scrolls.
        var first = line
        while first > 0, segments[first - 1].start == segments[line].start {
            first -= 1
        }
        return line - first
    }

    /// The line that starts at `start`, and of several that start then the `nth`, counted from 0. With
    /// fewer of them than that, as after a correction took one out, the last. When none starts then, the
    /// next one with words. A correction may have taken the line out, and the paragraph it began then
    /// starts with the next line. The line before it is in the paragraph above, or earlier in its own.
    /// The same goes for a recording that was transcribed again, whose lines start elsewhere. With no
    /// line after that time, the one being said then.
    public static func line(startingAt start: Double, nth: Int, in segments: [Segment]) -> Int? {
        let same = segments.indices.filter { segments[$0].start == start }
        guard !same.isEmpty else {
            let next = segments.indices.first { segments[$0].start > start && !trimmed(segments[$0]).isEmpty }
            return next ?? line(at: start, in: segments)
        }
        return same[min(max(nth, 0), same.count - 1)]
    }

    /// The number that a line of the transcript as it was has in the transcript as it is now. Lines are
    /// numbered by where they are among the lines, and a correction that leaves one without words takes
    /// it out, so every later one gets another number. A line is known again by when it starts, and by
    /// which of the lines that start then it is. A line that a correction took out leads to the next one
    /// that is left. Nil for a line the transcript didn't have.
    /// - Parameter old: The lines of the transcript as it was.
    public static func line(_ line: Int, of old: [Segment], in segments: [Segment]) -> Int? {
        guard old.indices.contains(line) else {
            return nil
        }
        return Transcript.line(startingAt: old[line].start, nth: nth(of: line, in: old), in: segments)
    }

    /// A link to a line, for the sentence it is drawn as. It says when the line starts, and which of the
    /// lines that start then it is, not the line's number: the click on it can also save a correction that
    /// takes out a line before it, and the number it was drawn with is then another line's. Nil for a line
    /// the transcript doesn't have.
    public static func link(to line: Int, in segments: [Segment]) -> URL? {
        guard segments.indices.contains(line) else {
            return nil
        }
        return URL(string: "\(linkStart)\(segments[line].start.bitPattern)/\(nth(of: line, in: segments))")
    }

    /// The line that a link made by `link(to:in:)` leads to in the transcript as it is now. It is looked up
    /// with `line(startingAt:nth:in:)`, so a line that was taken out leads to the next one that is left.
    /// Nil for any other link.
    public static func line(of link: URL, in segments: [Segment]) -> Int? {
        let text = link.absoluteString
        guard text.hasPrefix(linkStart) else {
            return nil
        }
        let parts = text.dropFirst(linkStart.count).split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let bits = UInt64(parts[0]), let nth = Int(parts[1]) else {
            return nil
        }
        return line(startingAt: Double(bitPattern: bits), nth: nth, in: segments)
    }

    /// What a link to a line starts with. The moment the line starts follows as its bit pattern, which says
    /// it exactly, then which of the lines that start then it is.
    private static let linkStart = "tact://line/"

    /// Where among the paragraphs the one is that a line is in. Nil for a line that is in none, as
    /// one without words is.
    public static func paragraph(of line: Int, in paragraphs: [TranscriptParagraph]) -> Int? {
        // The paragraphs that start at or before the line: they are in the order of their lines.
        var low = 0
        var high = paragraphs.count
        while low < high {
            let middle = (low + high) / 2
            if paragraphs[middle].id <= line {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low > 0 && paragraphs[low - 1].lines.contains(line) ? low - 1 : nil
    }

    /// Where among the paragraphs to go for a line that may be in none of them, as when only one speaker's
    /// are shown: the one it is in, or the first one that starts after it, or else the last. Nil when
    /// there are none.
    public static func paragraph(atOrAfter line: Int, in paragraphs: [TranscriptParagraph]) -> Int? {
        paragraph(of: line, in: paragraphs) ?? paragraphs.firstIndex { $0.id > line } ?? paragraphs.indices.last
    }

    /// The line to go to for something one speaker says to be seen: of theirs, the nearest to the middle of what
    /// is in sight. That is the last line of a paragraph over it, and the first of one under it. Nil when
    /// something they say is in sight already, or they say nothing.
    /// - Parameters:
    ///   - least: How much of a paragraph has to be in sight to count.
    ///   - place: From where to where a paragraph is, by its number.
    public static func nearestLine(of group: SpeakerGroup, in paragraphs: [TranscriptParagraph], sight: ClosedRange<CGFloat>,
                                   least: CGFloat, place: (Int) -> ClosedRange<CGFloat>) -> Int? {
        let middle = (sight.lowerBound + sight.upperBound) / 2
        var nearest: (line: Int, away: CGFloat)?
        for (row, paragraph) in paragraphs.enumerated() where group.contains(paragraph.speaker) {
            let span = place(row)
            let shown = min(span.upperBound, sight.upperBound) - max(span.lowerBound, sight.lowerBound)
            guard shown < min(least, span.upperBound - span.lowerBound) else {
                return nil
            }
            let over = span.upperBound < middle
            let away = over ? middle - span.upperBound : span.lowerBound - middle
            if let line = over ? paragraph.lines.last : paragraph.lines.first, nearest.map({ away < $0.away }) ?? true {
                nearest = (line: line, away: away)
            }
        }
        return nearest?.line
    }

    /// How much of a paragraph's text comes before a line of it, from 0 for its first line up to 1:
    /// how far down the paragraph the line starts, give or take where its lines wrap.
    public static func share(before line: Int, in paragraph: TranscriptParagraph, of segments: [Segment]) -> Double {
        var before = 0
        var total = 0
        for index in paragraph.lines {
            let count = segments[index].text.count
            total += count
            if index < line {
                before += count
            }
        }
        return total > 0 ? Double(before) / Double(total) : 0
    }

    /// Replaces the text of some lines (a paragraph) with the user's correction. Words they left alone
    /// keep their line and time; new words take those of the words they replace. Empty text changes nothing.
    public static func edit(_ result: MeetingResult, lines: [Int], text: String, language: String) -> MeetingResult {
        let old = lines.flatMap { line in
            words(of: result.segments[line], language: language).map { PlacedWord(text: $0.text, start: $0.start, line: line) }
        }
        let new = split(text, language: language)
        guard !new.isEmpty, !old.isEmpty, new != old.map(\.text) else {
            return result
        }
        let placed = place(new, over: old)

        var copy = result
        let byLine = Dictionary(grouping: placed, by: \.line)
        for line in lines {
            let words = byLine[line] ?? []
            copy.segments[line].text = words.map(\.text).joined(separator: separator(language: language))
            copy.segments[line].wordStarts = result.segments[line].wordStarts == nil ? nil : words.map(\.start)
        }
        let emptied = Set(lines.filter { byLine[$0] == nil })
        copy.segments = copy.segments.enumerated().filter { !emptied.contains($0.offset) }.map(\.element)
        copy.edited = true
        return copy
    }

    private struct PlacedWord {
        var text: String
        var start: Double
        var line: Int
    }

    /// Lines the corrected words up with the old ones. A word left alone keeps its line and time; new words
    /// take those of the words they replace, or of the word before them.
    private static func place(_ new: [String], over old: [PlacedWord]) -> [PlacedWord] {
        var removed = Set<Int>()
        var inserted = Set<Int>()
        for change in new.difference(from: old.map(\.text)) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var placed: [PlacedWord] = []
        var (oldIndex, newIndex) = (0, 0)
        while newIndex < new.count {
            let (firstOld, firstNew) = (oldIndex, newIndex)
            while removed.contains(oldIndex) {
                oldIndex += 1
            }
            while inserted.contains(newIndex) {
                newIndex += 1
            }
            let (gone, added) = (oldIndex - firstOld, newIndex - firstNew)
            for offset in 0..<added {
                let source = gone > 0 ? old[firstOld + offset * gone / added] : old[max(0, firstOld - 1)]
                placed.append(PlacedWord(text: new[firstNew + offset], start: source.start, line: source.line))
            }
            if newIndex < new.count, oldIndex < old.count {
                placed.append(old[oldIndex])
                oldIndex += 1
                newIndex += 1
            }
        }
        return placed
    }

    private static func trimmed(_ segment: Segment) -> String {
        segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func split(_ text: String, language: String) -> [String] {
        separator(language: language).isEmpty
            ? text.filter { !$0.isWhitespace }.map(String.init)
            : text.split(whereSeparator: \.isWhitespace).map(String.init)
    }
}
