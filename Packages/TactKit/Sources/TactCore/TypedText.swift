/// What voice typing puts in at the cursor, made of the pieces that were heard.
public enum TypedText {
    /// Without knowing what is before the cursor, text that follows on this soon is set apart from the last.
    public static let followsWithin = 120.0

    /// The pieces as one text, with the glossary's words spelled the user's way and without the sounds people
    /// make while they think. Empty when nothing but those was said.
    public static func text(of pieces: [String], language: String, terms: TermReplacements) -> String {
        var text = ""
        for piece in pieces.map(trimmed) where !piece.isEmpty {
            if let last = text.last, let first = piece.first, !joinsClosely(last, first, language: language) {
                text += " "
            }
            text += piece
        }
        return withoutFillers(terms.apply(text))
    }

    /// The text with a space in front when it would stick to what is there. `before` is the character before
    /// the cursor, nil when that isn't known. Then `sinceLast` decides, the seconds since text last went into
    /// the same app; nil when none did.
    public static func spaced(_ text: String, after before: Character?, sinceLast: Double?, language: String) -> String {
        guard let first = text.first else {
            return text
        }
        let needsSpace = if let before {
            (before.isLetter || before.isNumber || closing.contains(before)) && !joinsClosely(before, first, language: language)
        } else {
            // Compared with itself: the text's own writing tells.
            (sinceLast ?? .infinity) < followsWithin && !joinsClosely(first, first, language: language)
        }
        return needsSpace ? " " + text : text
    }

    /// What a word, a sentence or something in brackets ends with.
    private static let closing: Set<Character> = [".", ",", "!", "?", "…", ")", "]", "\"", "'", "”", "’"]

    private static func trimmed(_ text: String) -> String {
        guard let first = text.firstIndex(where: { !$0.isWhitespace }), let last = text.lastIndex(where: { !$0.isWhitespace }) else {
            return ""
        }
        return String(text[first...last])
    }

    /// Whether these two stand together without a space between them, as in Japanese and Chinese. When the
    /// language is found by itself, the characters tell.
    private static func joinsClosely(_ left: Character, _ right: Character, language: String) -> Bool {
        ["ja", "zh"].contains(language.prefix(2)) || (isIdeographic(left) && isIdeographic(right))
    }

    /// Kana, Han characters and their punctuation. Hangul is written with spaces.
    private static func isIdeographic(_ character: Character) -> Bool {
        guard let value = character.unicodeScalars.first?.value else {
            return false
        }
        return (0x3000...0x30FF).contains(value) || (0x3400...0x4DBF).contains(value)
            || (0x4E00...0x9FFF).contains(value) || (0xFF00...0xFF65).contains(value)
    }
}

// MARK: Filler sounds

/// Only a sound that stands alone and can hardly be meant is taken out. "그", "저" and "뭐" are words as
/// often as not, and "어" alone may be a yes.
extension TypedText {
    private static let english: Set<String> = ["um", "uh", "uhm", "umm", "erm", "hmm"]
    /// Said while thinking when a pause follows, which the model writes as a comma or dots.
    private static let korean: Set<String> = ["음", "으음", "음음", "흠", "어", "어어", "에"]
    /// These are nothing else even without a pause where a sentence begins, as long as something follows.
    /// Later in it "음" may be the noun: "이 음 높이".
    private static let hums: Set<String> = ["음", "으음", "음음"]
    private static let pauses: Set<Character> = [",", ".", "…"]

    private static func withoutFillers(_ text: String) -> String {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        var kept: [String] = []
        var needsCapital = false
        var endsInFiller = false
        for (index, word) in words.enumerated() {
            let begins = kept.last.map(endsSentence) ?? true
            endsInFiller = isFiller(word, isAlone: begins && index < words.count - 1)
            guard endsInFiller else {
                kept.append(needsCapital ? capitalized(word) : word)
                needsCapital = false
                continue
            }
            let (sound, mark) = parts(of: word)
            guard let last = kept.last, !endsSentence(last) else {
                // "Um, so it goes": the next word begins the sentence now.
                needsCapital = needsCapital || sound.first?.isUppercase == true
                continue
            }
            // "It works, um.": the full stop is the sentence's.
            if mark == "." {
                kept[kept.count - 1] = withoutComma(last) + "."
            }
        }
        if endsInFiller, let last = kept.last {
            kept[kept.count - 1] = withoutComma(last)
        }
        // A hum at the end is only left alone behind words.
        return kept.allSatisfy(hums.contains) ? "" : kept.joined(separator: " ")
    }

    /// `isAlone`: it opens a sentence, and more words follow.
    private static func isFiller(_ word: String, isAlone: Bool) -> Bool {
        let (sound, mark) = parts(of: word)
        guard mark.allSatisfy(pauses.contains) else {
            return false
        }
        if english.contains(sound.lowercased()) {
            return true
        }
        return mark.isEmpty ? hums.contains(sound) && isAlone : korean.contains(sound)
    }

    /// A word and the punctuation behind it.
    private static func parts(of word: String) -> (sound: String, mark: String) {
        guard let end = word.lastIndex(where: { $0.isLetter || $0.isNumber }) else {
            return ("", word)
        }
        return (String(word[...end]), String(word[word.index(after: end)...]))
    }

    private static func endsSentence(_ word: String) -> Bool {
        guard let end = word.last(where: { !"\"')]”’".contains($0) }) else {
            return false
        }
        return ".?!…".contains(end)
    }

    private static func withoutComma(_ word: String) -> String {
        word.hasSuffix(",") ? String(word.dropLast()) : word
    }

    /// Not one that is spelled its own way, like iPhone.
    private static func capitalized(_ word: String) -> String {
        guard let first = word.first, first.isLowercase, !word.contains(where: \.isUppercase) else {
            return word
        }
        return first.uppercased() + word.dropFirst()
    }
}
