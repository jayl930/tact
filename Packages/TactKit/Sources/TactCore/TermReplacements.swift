import Foundation
import TactEngineKit

/// Fixes words the model spells its own way, e.g. "엘엘엠" → "LLM", after transcription.
/// Written by the user one rule per line: `엘엘엠 → LLM` (`->`, `=>` and `=` work too).
public struct TermReplacements: Sendable, Equatable {
    public struct Rule: Sendable, Equatable {
        public var from: String
        public var to: String

        public init(from: String, to: String) {
            self.from = from
            self.to = to
        }
    }

    /// Longest `from` first, so "엘엘엠 모델" wins over "엘엘엠".
    public let rules: [Rule]
    /// The rules by the character they begin with, so a place in a text only looks at those that can begin there.
    /// Under each character they keep the order of `rules`.
    private let keys: [Character: [Key]]

    /// A rule as `apply` looks for it.
    private struct Key: Sendable, Equatable {
        /// `from` in lowercase.
        var letters: [Character]
        var to: String
        /// Whether `from` begins and ends with a Latin letter or digit, where only a whole word counts.
        var beginsLatin: Bool
        var endsLatin: Bool
    }

    public init(_ text: String = "") {
        self.init(rules: text.split(whereSeparator: \.isNewline).compactMap { Self.parse(String($0)) })
    }

    /// Rules already split, such as a glossary's: a later one for the same word wins.
    public init(rules list: [Rule]) {
        var seen: Set<String> = []
        var kept: [Rule] = []
        // From the last one back, so the first seen of a word is the one that wins.
        for rule in list.reversed() where !rule.from.isEmpty && rule.from != rule.to {
            if seen.insert(rule.from.lowercased()).inserted {
                kept.append(rule)
            }
        }
        let rules = kept.reversed().sorted { $0.from.count > $1.from.count }
        var keys: [Character: [Key]] = [:]
        for rule in rules {
            let letters = Array(rule.from.lowercased())
            if let first = letters.first, let last = letters.last {
                let key = Key(letters: letters, to: rule.to, beginsLatin: Self.isLatinWord(first), endsLatin: Self.isLatinWord(last))
                keys[first, default: []].append(key)
            }
        }
        self.rules = rules
        self.keys = keys
    }

    public var isEmpty: Bool { rules.isEmpty }

    private static func parse(_ line: String) -> Rule? {
        for arrow in ["→", "=>", "-->", "->", "="] {
            guard let range = line.range(of: arrow) else {
                continue
            }
            let from = line[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
            let to = line[range.upperBound...].trimmingCharacters(in: .whitespaces)
            guard !from.isEmpty, from != to else {
                return nil
            }
            return Rule(from: from, to: to)
        }
        return nil
    }

    /// One left-to-right pass, so a replacement is never replaced again. Latin letters and digits
    /// match whole words only ("AI" leaves "MAIN" alone) and ignore case; Hangul matches anywhere,
    /// so particles stay attached ("엘엘엠은" → "LLM은").
    public func apply(_ text: String) -> String {
        guard !rules.isEmpty else {
            return text
        }
        let chars = Array(text)
        // One for one with `chars`: a character in lowercase is one character, "İ" too. Should one ever be more, its
        // first stands for it.
        let folded = chars.map { $0.lowercased().first ?? $0 }
        var out = ""
        var i = 0
        while i < chars.count {
            if let key = keys[folded[i]]?.first(where: { matches($0, in: chars, folded: folded, at: i) }) {
                out += key.to
                i += key.letters.count
            } else {
                out.append(chars[i])
                i += 1
            }
        }
        return out
    }

    public func apply(to result: MeetingResult) -> MeetingResult {
        var result = result
        for index in result.segments.indices {
            result.segments[index].text = apply(result.segments[index].text)
        }
        return result
    }

    private func matches(_ key: Key, in chars: [Character], folded: [Character], at i: Int) -> Bool {
        let end = i + key.letters.count
        guard end <= chars.count, folded[i..<end].elementsEqual(key.letters) else {
            return false
        }
        if key.beginsLatin, i > 0, Self.isLatinWord(chars[i - 1]) {
            return false
        }
        return !(key.endsLatin && end < chars.count && Self.isLatinWord(chars[end]))
    }

    private static func isLatinWord(_ char: Character) -> Bool {
        char.isASCII && (char.isLetter || char.isNumber)
    }
}
