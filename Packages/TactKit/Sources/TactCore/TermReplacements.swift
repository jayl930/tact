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

    public init(_ text: String = "") {
        var rules: [Rule] = []
        for line in text.split(whereSeparator: \.isNewline) {
            guard let rule = Self.parse(String(line)) else {
                continue
            }
            rules.removeAll { $0.from.lowercased() == rule.from.lowercased() }
            rules.append(rule)
        }
        self.rules = rules.sorted { $0.from.count > $1.from.count }
    }

    /// Rules already split, such as a glossary's: a later one for the same word wins.
    public init(rules list: [Rule]) {
        var rules: [Rule] = []
        for rule in list where !rule.from.isEmpty && rule.from != rule.to {
            rules.removeAll { $0.from.lowercased() == rule.from.lowercased() }
            rules.append(rule)
        }
        self.rules = rules.sorted { $0.from.count > $1.from.count }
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
        let keys = rules.map { Array($0.from.lowercased()) }
        var out = ""
        var i = 0
        scan: while i < chars.count {
            for (rule, key) in zip(rules, keys) where matches(key, in: chars, at: i) {
                out += rule.to
                i += key.count
                continue scan
            }
            out.append(chars[i])
            i += 1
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

    private func matches(_ key: [Character], in chars: [Character], at i: Int) -> Bool {
        guard i + key.count <= chars.count, let first = key.first, let last = key.last else {
            return false
        }
        for (offset, wanted) in key.enumerated() where Character(chars[i + offset].lowercased()) != wanted {
            return false
        }
        if Self.isLatinWord(first), i > 0, Self.isLatinWord(chars[i - 1]) {
            return false
        }
        if Self.isLatinWord(last), i + key.count < chars.count, Self.isLatinWord(chars[i + key.count]) {
            return false
        }
        return true
    }

    private static func isLatinWord(_ char: Character) -> Bool {
        char.isASCII && (char.isLetter || char.isNumber)
    }
}
