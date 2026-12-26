import NaturalLanguage
import TactEngineKit

/// The language a meeting is held in, as the code the engine takes.
public enum SpokenLanguage {
    /// The engine hears the language by itself, part by part. It doesn't say which one it heard, so that is
    /// read from the transcript.
    public static let auto = "auto"
    /// What a meeting can be in. Cohere Transcribe 2 knows more; Tact offers these.
    public static let all = ["ko", "en"]

    /// Fewer letters than this can be a name or an "OK" in any meeting.
    private static let enoughLetters = 20

    /// A recording's language once it has a transcript: the one it was made in, or for Automatic the one
    /// most of the text is in.
    static func settled(_ code: String, in result: MeetingResult, fallback: AppLanguage) -> String {
        code == auto ? detect(result.segments.map(\.text).joined(separator: "\n"), fallback: fallback) : code
    }

    /// Korean or English. `fallback` when there is too little text to tell; Korean letters always tell.
    static func detect(_ text: String, fallback: AppLanguage) -> String {
        let letters = text.unicodeScalars.lazy.filter(\.properties.isAlphabetic).prefix(enoughLetters).count
        guard letters == enoughLetters else {
            let isKorean = text.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) }
            return isKorean ? AppLanguage.korean.rawValue : fallback.rawValue
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = all.map { NLLanguage(rawValue: $0) }
        recognizer.processString(text)
        guard let found = recognizer.dominantLanguage?.rawValue, all.contains(found) else {
            return fallback.rawValue
        }
        return found
    }
}
