import Foundation
import TactEngineKit

/// Words the user wants spelled their way, such as a company name the model hears differently each
/// time. The engine favours them while transcribing, what they were heard as is replaced after, and a
/// summary's plugin is told them. Filled mostly from corrections in the transcript.
public struct Glossary: Codable, Sendable, Equatable {
    public struct Entry: Codable, Sendable, Equatable, Identifiable {
        /// As it should be written: "올거나이즈", "RAG".
        public var word: String
        /// How transcripts spelled it before someone corrected them: "올가나이즈".
        public var heard: [String]

        public var id: String { word }

        public init(word: String, heard: [String] = []) {
            self.word = word
            self.heard = heard
        }
    }

    /// In the order they were added.
    public private(set) var entries: [Entry]

    public init(_ entries: [Entry] = []) {
        self.entries = []
        for entry in entries {
            add(entry.word, heard: entry.heard)
        }
    }

    /// As kept in Settings. Nothing, or something that can't be read, is an empty glossary.
    public init(stored: String?) {
        guard let data = stored?.data(using: .utf8), let decoded = try? JSONDecoder().decode([Entry].self, from: data) else {
            self.init()
            return
        }
        self.init(decoded)
    }

    /// The old Replace words rules, one per line, "엘엘엠 → LLM": the right side is the word, the left
    /// side what it was heard as. Nothing written there is lost.
    public init(replacing rules: String) {
        self.init()
        for rule in TermReplacements(rules).rules.reversed() {
            add(rule.to, heard: [rule.from])
        }
    }

    public var stored: String {
        guard let data = try? JSONEncoder().encode(entries) else {
            return "[]"
        }
        return String(data: data, encoding: .utf8) ?? "[]"
    }

    public var isEmpty: Bool { entries.isEmpty }

    /// The words, for the engine and for a summary's plugin.
    public var words: [String] { entries.map(\.word) }

    /// What each word was heard as, replaced in every new transcript.
    public var replacements: TermReplacements {
        TermReplacements(rules: entries.flatMap { entry in entry.heard.map { TermReplacements.Rule(from: $0, to: entry.word) } })
    }

    public func contains(_ word: String) -> Bool {
        entries.contains { $0.word.lowercased() == word.lowercased() }
    }

    /// Adds the word, or adds to what it was heard as when it is there already.
    public mutating func add(_ word: String, heard: [String] = []) {
        let word = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else {
            return
        }
        let heard = heard.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != word }
        // A word heard as another entry's word would be replaced back and forth.
        for spelling in heard {
            entries.removeAll { $0.word == spelling }
        }
        if let index = entries.firstIndex(where: { $0.word.lowercased() == word.lowercased() }) {
            entries[index].word = word
            for spelling in heard where !entries[index].heard.contains(spelling) {
                entries[index].heard.append(spelling)
            }
        } else {
            var unique: [String] = []
            for spelling in heard where !unique.contains(spelling) {
                unique.append(spelling)
            }
            entries.append(Entry(word: word, heard: unique))
        }
    }

    public mutating func remove(_ word: String) {
        entries.removeAll { $0.word == word }
    }
}

/// A word the user corrected in a transcript that looks like a spelling to remember: "올가나이즈" became
/// "올거나이즈", "라그" became "RAG". Rewriting a sentence is not one.
public struct WordCorrection: Equatable, Sendable {
    public var heard: String
    public var word: String

    public init(heard: String, word: String) {
        self.heard = heard
        self.word = word
    }
}

/// Where a word stands in a transcript: its line and its place among the line's words.
public struct WordPlace: Hashable, Sendable {
    public var line: Int
    public var word: Int

    public init(line: Int, word: Int) {
        self.line = line
        self.word = word
    }
}

extension Transcript {
    /// The one word (or two or three) that changed from `old` to `new`, when it looks like a spelling
    /// fix: it sounds alike, or a Korean spelling became Latin letters. Nil when more changed, or the
    /// change is a different word altogether.
    public static func correction(from old: String, to new: String, language: String) -> WordCorrection? {
        guard !Transcript.separator(language: language).isEmpty else {
            // Japanese and Chinese have no words to find.
            return nil
        }
        let before = old.split(whereSeparator: \.isWhitespace).map(String.init)
        let after = new.split(whereSeparator: \.isWhitespace).map(String.init)
        var head = 0
        while head < before.count, head < after.count, before[head] == after[head] {
            head += 1
        }
        var tail = 0
        while tail < before.count - head, tail < after.count - head,
              before[before.count - 1 - tail] == after[after.count - 1 - tail] {
            tail += 1
        }
        let gone = before[head..<(before.count - tail)]
        let added = after[head..<(after.count - tail)]
        guard (1...3).contains(gone.count), (1...2).contains(added.count) else {
            return nil
        }
        var heard = Spelling.trimmed(gone.joined(separator: " "))
        var word = Spelling.trimmed(added.joined(separator: " "))
        // A particle after both ("올가나이즈가" → "올거나이즈가") belongs to neither. When only it changed,
        // nothing was misspelled.
        if let particle = Spelling.particle(ending: heard), let other = Spelling.particle(ending: word) {
            heard = String(heard.dropLast(particle.count))
            word = String(word.dropLast(other.count))
        }
        guard heard != word, word.count >= 2, word.contains(where: \.isLetter) else {
            return nil
        }
        let latin = word.unicodeScalars.contains { $0.isASCII && CharacterSet.letters.contains($0) }
        if Spelling.hasHangul(heard), latin, !Spelling.hasHangul(word) {
            return WordCorrection(heard: heard, word: word)
        }
        let a = Spelling.jamo(heard)
        let b = Spelling.jamo(word)
        guard !a.isEmpty, !b.isEmpty else {
            return nil
        }
        // "llm" → "LLM" is a spelling too: the letters are the same. A quarter of the jamo at most, so
        // "화요일" → "수요일" is another word, not a spelling.
        let tolerance = max(1, Int(0.25 * Double(max(a.count, b.count))))
        return Spelling.distance(a, b) <= tolerance ? WordCorrection(heard: heard, word: word) : nil
    }

    /// The other places in the transcript where `word` was heard as `heard`, or as something that sounds
    /// close to a long word: where Replace all would write `word`. Places already spelled right aren't.
    public static func places(of correction: WordCorrection, in result: MeetingResult, language: String) -> [WordPlace] {
        guard !Transcript.separator(language: language).isEmpty else {
            return []
        }
        var places: [WordPlace] = []
        for (line, segment) in result.segments.enumerated() {
            for (index, token) in segment.text.split(whereSeparator: \.isWhitespace).enumerated()
            where Spelling.match(String(token), correction) != nil {
                places.append(WordPlace(line: line, word: index))
            }
        }
        return places
    }

    /// Writes `word` at those places, keeping what follows it ("올가나이즈가" → "올거나이즈가").
    public static func replacing(_ places: [WordPlace], with correction: WordCorrection, in result: MeetingResult) -> MeetingResult {
        var copy = result
        for (line, places) in Dictionary(grouping: places, by: \.line) where copy.segments.indices.contains(line) {
            let indexes = Set(places.map(\.word))
            // Keeps the spaces as they were: only the words change.
            var out = ""
            var index = 0
            var token = ""
            func flush() {
                if !token.isEmpty {
                    if indexes.contains(index), let rest = Spelling.match(token, correction) {
                        out += correction.word + rest
                    } else {
                        out += token
                    }
                    index += 1
                    token = ""
                }
            }
            for character in copy.segments[line].text {
                if character.isWhitespace {
                    flush()
                    out.append(character)
                } else {
                    token.append(character)
                }
            }
            flush()
            copy.segments[line].text = out
        }
        if copy != result {
            copy.edited = true
        }
        return copy
    }

    /// Takes back `replacing`: the lines it wrote read as they did in `before`. Everything done since
    /// stays, such as a speaker's name, and so does a line whose text was changed again.
    public static func undoing(_ places: [WordPlace], with correction: WordCorrection, from before: MeetingResult,
                               in result: MeetingResult) -> MeetingResult {
        let replaced = replacing(places, with: correction, in: before)
        var copy = result
        for line in Set(places.map(\.line)) where copy.segments.indices.contains(line) && before.segments.indices.contains(line) {
            if copy.segments[line].text == replaced.segments[line].text {
                copy.segments[line].text = before.segments[line].text
            }
        }
        return copy
    }
}

/// Comparing how words are spelled, the way the engine's hotwords do: on Hangul jamo and lowercase letters.
enum Spelling {
    /// Particles and endings that follow a noun in Korean, longest first.
    static let particles = ["에서는", "에서도", "으로는", "이라는", "이랑", "에서", "에게", "한테", "께서", "으로", "처럼", "까지", "부터",
                            "하고", "라는", "이나", "이고", "이에요", "예요", "입니다", "은", "는", "이", "가", "을", "를", "의", "에",
                            "로", "와", "과", "도", "만", "랑", "나", "고", "께", "쪽", "측"]

    static func particle(ending word: String) -> String? {
        particles.first { word.hasSuffix($0) && word.count > $0.count }
    }

    /// Without the punctuation around it.
    static func trimmed(_ word: String) -> String {
        word.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces).union(.symbols))
    }

    static func hasHangul(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) }
    }

    /// Whether a word of a transcript is the correction's `heard`, or sounds close to its `word` (only for
    /// words long enough that a near miss is not another word). Returns what follows the matched part:
    /// a particle, punctuation, or nothing.
    static func match(_ token: String, _ correction: WordCorrection) -> String? {
        let core = token.prefix { !$0.isPunctuation || $0 == "-" }
        guard !core.isEmpty else {
            return nil
        }
        let punctuation = String(token.dropFirst(core.count))
        var candidates = [(String(core), "")]
        for particle in particles where core.hasSuffix(particle) && core.count > particle.count {
            candidates.append((String(core.dropLast(particle.count)), particle))
        }
        if candidates.contains(where: { $0.0.lowercased() == correction.word.lowercased() }) {
            return nil
        }
        if let found = candidates.first(where: { $0.0.lowercased() == correction.heard.lowercased() }) {
            return found.1 + punctuation
        }
        let word = jamo(correction.word)
        guard word.count >= 6 else {
            return nil
        }
        // The closest reading wins, so "올가나이즈가" is "올가나이즈" and "가", not one word.
        let tolerance = max(1, Int(0.34 * Double(word.count)))
        let readings: [(particle: String, distance: Int)] = candidates.map { candidate in
            (particle: candidate.1, distance: distance(jamo(candidate.0), word))
        }
        let best = readings.min { first, second in
            if first.distance != second.distance {
                return first.distance < second.distance
            }
            return first.particle.count > second.particle.count
        }
        guard let best, best.distance <= tolerance else {
            return nil
        }
        return best.particle + punctuation
    }

    /// Hangul syllables as jamo, Latin letters and digits lowercased, everything else dropped.
    static func jamo(_ text: String) -> [UInt32] {
        var out: [UInt32] = []
        for scalar in text.unicodeScalars {
            let value = scalar.value
            if (0xAC00...0xD7A3).contains(value) {
                let index = value - 0xAC00
                out.append(0x1100 + index / 588)
                out.append(0x1161 + (index % 588) / 28)
                if index % 28 != 0 {
                    out.append(0x11A7 + index % 28)
                }
            } else if scalar.isASCII {
                if CharacterSet.alphanumerics.contains(scalar) {
                    out.append(Character(scalar).lowercased().unicodeScalars.first?.value ?? value)
                }
            } else if CharacterSet.letters.contains(scalar) {
                out.append(value)
            }
        }
        return out
    }

    static func distance(_ a: [UInt32], _ b: [UInt32]) -> Int {
        guard !a.isEmpty else {
            return b.count
        }
        var previous = Array(0...b.count)
        var current = previous
        for row in 1...a.count {
            current[0] = row
            for column in stride(from: 1, through: b.count, by: 1) {
                let change = a[row - 1] == b[column - 1] ? 0 : 1
                current[column] = min(previous[column] + 1, current[column - 1] + 1, previous[column - 1] + change)
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }
}
