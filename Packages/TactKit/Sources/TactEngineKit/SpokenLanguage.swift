import NaturalLanguage

/// The language a meeting is held in, as the code the engine takes.
public enum SpokenLanguage {
    /// The engine hears the language by itself, part by part. It doesn't say which one it heard, so that is
    /// read from the transcript.
    public static let auto = "auto"
    /// What a meeting can be in. Cohere Transcribe 2 knows more; Tact offers these.
    public static let all = ["ko", "en"]

    /// Fewer letters than this can be a name or an "OK" in any meeting.
    private static let enoughLetters = 20

    /// The language of a text: a code of `all`, or `auto` when it is in neither. Nil when there is too little
    /// text to tell; Korean letters always tell.
    public static func told(by text: String) -> String? {
        let letters = text.unicodeScalars.lazy.filter(\.properties.isAlphabetic).prefix(enoughLetters).count
        guard letters == enoughLetters else {
            return text.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) } ? "ko" : nil
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = all.map { NLLanguage(rawValue: $0) }
        recognizer.processString(text)
        guard let found = recognizer.dominantLanguage?.rawValue, all.contains(found) else {
            return auto
        }
        return found
    }
}

/// What a track is transcribed in.
public struct LanguageChoice: Sendable, Equatable {
    /// The picked language, or `SpokenLanguage.auto`.
    public var code: String
    /// With `auto`: the language of short parts when the track itself doesn't tell. Nil leaves them as heard.
    public var ifUnclear: String?

    public init(_ code: String, ifUnclear: String? = nil) {
        self.code = code
        self.ifUnclear = ifUnclear
    }
}
