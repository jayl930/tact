import Foundation
import Testing
import TactEngineKit
@testable import TactCore

/// The quick ways `TermReplacements` and `Spelling` look words up, against the plain ones: every rule tried at every
/// character, every distance worked out in full. The texts are made up, the same ones in every run.
@Suite struct WordRulesReferenceTests {
    @Test(arguments: Writing.allCases)
    func rulesWriteWhatThePlainWayWrites(_ writing: Writing) {
        var generator = Seeded(seed: writing.seed)
        var changed = 0
        for _ in 0..<1000 {
            let text = writing.text(upTo: 40, using: &generator)
            let rules = writing.rules(for: text, using: &generator)
            let terms = TermReplacements(rules: rules)
            let plain = PlainRules(rules)
            #expect(terms.rules == plain.rules)
            let written = terms.apply(text)
            // By their bytes: `==` takes "é" in one piece and in two for the same.
            #expect(Array(written.utf8) == Array(plain.apply(text).utf8), "\(text.debugDescription) with \(rules)")
            changed += written == text ? 0 : 1
        }
        // Enough of them had something to replace.
        #expect(changed > 300)
    }

    @Test(arguments: Writing.allCases)
    func wordsMatchAsInThePlainWay(_ writing: Writing) {
        var generator = Seeded(seed: writing.seed)
        var found = 0, kept = 0, left = 0
        for _ in 0..<1000 {
            let word = writing.text(from: 2, upTo: 10, using: &generator)
            let correction = WordCorrection(heard: writing.misspelled(word, using: &generator), word: word)
            let target = Spelling.Target(correction)
            for _ in 0..<3 {
                let token = writing.token(like: correction, using: &generator)
                let rest = target.match(token)
                let plain = PlainSpelling.match(token, correction)
                found += rest == nil ? 0 : 1
                // The plain way wrote the word over an ending that no list of particles has. That ending stays
                // now, and a word that is right but for such an ending is left alone. All else is as it was.
                switch (rest, plain) {
                case (nil, nil):
                    break
                case (let rest?, let plain?):
                    #expect(rest.hasSuffix(plain), "\(token.debugDescription) for \(correction)")
                    kept += rest == plain ? 0 : 1
                case (nil, _?):
                    #expect(token.lowercased().hasPrefix(word.lowercased()), "\(token.debugDescription) for \(correction)")
                    left += 1
                case (_?, nil):
                    Issue.record("\(token.debugDescription) wasn't found for \(correction) before")
                }
            }
        }
        #expect(found > 300)
        #expect(kept > 5 && left > 5)
    }

    /// `apply` counts on it: the places in the text and in its lowercase are the same.
    @Test func aCharacterInLowercaseIsOneCharacter() {
        for scalar in (0...0x1FFFF).compactMap(Unicode.Scalar.init) where scalar.properties.changesWhenLowercased {
            #expect(Character(scalar).lowercased().count == 1)
        }
    }

    @Test func theEdgesOfATextAndOfARule() {
        let terms = TermReplacements("ai → AI\n엘엘엠 모델 → LLM\nistanbul → Istanbul\nstraße → Straße")
        #expect(terms.apply("").isEmpty)
        #expect(terms.apply("엘엘엠 모") == "엘엘엠 모")
        #expect(terms.apply("엘엘엠 모델") == "LLM")
        #expect(terms.apply("ai") == "AI")
        #expect(terms.apply("ai2 2ai ai") == "ai2 2ai AI")
        #expect(terms.apply("STRAßE STRASSE") == "Straße STRASSE")
        // "İ" in lowercase is "i" with a dot above it, which is not "i".
        #expect(terms.apply("İSTANBUL ISTANBUL") == "İSTANBUL Istanbul")
        #expect(TermReplacements("İzmir → Izmir").apply("İZMİR, İzmir, izmir") == "İZMİR, Izmir, izmir")
    }

    @Test func aLaterRuleTakesTheOthersPlace() {
        let rules = [("ab", "1"), ("cd", "2"), ("AB", "3"), ("", "4"), ("cd", "cd")].map { TermReplacements.Rule(from: $0.0, to: $0.1) }
        #expect(TermReplacements(rules: rules).rules == [.init(from: "cd", to: "2"), .init(from: "AB", to: "3")])
    }
}

/// SplitMix64: the same numbers in every run.
private struct Seeded: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

/// What the texts are written in. Few characters each, so that words come up again and overlap.
enum Writing: CaseIterable {
    case english, korean, mixed

    var seed: UInt64 {
        switch self {
        case .english: 1
        case .korean: 2
        case .mixed: 3
        }
    }

    private var characters: [Character] {
        switch self {
        case .english: ["a", "b", "A", "B", "i", "s", "1", "-", ".", " ", " "]
        case .korean: ["엘", "엠", "올", "나", "이", "은", "에", "서", "는", ",", " "]
        // The Kelvin sign becomes a plain "k", "İ" an "i" and a dot; syllables and accents in pieces; joined emoji.
        case .mixed: ["a", "K", "k", "\u{212A}", "İ", "i", "i\u{307}", "ß", "ẞ", "Σ", "ς", "é", "E\u{301}", "가", "\u{1100}\u{1161}",
                      "는", "ガ", "1", "१", "👩‍💻", "\r\n", "\u{200D}", "'", " "]
        }
    }

    func text(from least: Int = 0, upTo most: Int, using generator: inout some RandomNumberGenerator) -> String {
        var text = ""
        for _ in 0..<Int.random(in: least...most, using: &generator) {
            text.append(characters.randomElement(using: &generator) ?? " ")
        }
        return text
    }

    /// Half of them from the text itself, in another case at times, and the rest made up: some are longer than the text.
    func rules(for text: String, using generator: inout some RandomNumberGenerator) -> [TermReplacements.Rule] {
        var rules: [TermReplacements.Rule] = []
        for _ in 0..<Int.random(in: 0...12, using: &generator) {
            var from = self.text(upTo: 5, using: &generator)
            if Bool.random(using: &generator) {
                let start = Int.random(in: 0...text.count, using: &generator)
                from = String(text.dropFirst(start).prefix(Int.random(in: 1...5, using: &generator)))
            }
            if Int.random(in: 0..<4, using: &generator) == 0 {
                from = from.uppercased()
            }
            rules.append(.init(from: from, to: self.text(upTo: 4, using: &generator)))
        }
        return rules
    }

    /// The word with a character or two changed, left out or put in.
    func misspelled(_ word: String, using generator: inout some RandomNumberGenerator) -> String {
        var letters = Array(word)
        for _ in 0..<Int.random(in: 1...2, using: &generator) {
            let place = Int.random(in: 0...letters.count, using: &generator)
            let end = min(letters.count, place + Int.random(in: 0...1, using: &generator))
            letters.replaceSubrange(place..<end, with: Array(text(upTo: 1, using: &generator)))
        }
        return String(letters)
    }

    /// A word as it may stand in a transcript: the right one, the one that was heard, one close to it or another one,
    /// with a particle and punctuation behind it at times.
    func token(like correction: WordCorrection, using generator: inout some RandomNumberGenerator) -> String {
        var token = switch Int.random(in: 0..<6, using: &generator) {
        case 0: correction.word
        case 1: correction.heard.uppercased()
        case 2: text(upTo: 8, using: &generator)
        default: misspelled(correction.word, using: &generator)
        }
        if Bool.random(using: &generator) {
            token += Spelling.particles.randomElement(using: &generator) ?? ""
        }
        return token + (["", "", ",", ".\"", "-"].randomElement(using: &generator) ?? "")
    }
}

/// The reference for `TermReplacements`: each rule in turn at each character.
private struct PlainRules {
    let rules: [TermReplacements.Rule]

    init(_ list: [TermReplacements.Rule]) {
        var rules: [TermReplacements.Rule] = []
        for rule in list where !rule.from.isEmpty && rule.from != rule.to {
            rules.removeAll { $0.from.lowercased() == rule.from.lowercased() }
            rules.append(rule)
        }
        self.rules = rules.sorted { $0.from.count > $1.from.count }
    }

    func apply(_ text: String) -> String {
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

    private func matches(_ key: [Character], in chars: [Character], at i: Int) -> Bool {
        guard i + key.count <= chars.count, let first = key.first, let last = key.last else {
            return false
        }
        for (offset, wanted) in key.enumerated() where Character(chars[i + offset].lowercased()) != wanted {
            return false
        }
        if isLatinWord(first), i > 0, isLatinWord(chars[i - 1]) {
            return false
        }
        if isLatinWord(last), i + key.count < chars.count, isLatinWord(chars[i + key.count]) {
            return false
        }
        return true
    }

    private func isLatinWord(_ char: Character) -> Bool {
        char.isASCII && (char.isLetter || char.isNumber)
    }
}

/// The reference for `Spelling.Target`: every particle tried, and the distance of every reading in full.
private enum PlainSpelling {
    static func match(_ token: String, _ correction: WordCorrection) -> String? {
        let core = token.prefix { !$0.isPunctuation || $0 == "-" }
        guard !core.isEmpty else {
            return nil
        }
        let punctuation = String(token.dropFirst(core.count))
        var candidates = [(String(core), "")]
        for particle in Spelling.particles where core.hasSuffix(particle) && core.count > particle.count {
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
        let tolerance = max(1, Int(0.34 * Double(word.count)))
        let readings: [(particle: String, distance: Int)] = candidates.map { candidate in
            (particle: candidate.1, distance: Spelling.distance(jamo(candidate.0), word))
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

    private static func jamo(_ text: String) -> [UInt32] {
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
}
