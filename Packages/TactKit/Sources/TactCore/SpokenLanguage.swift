import TactEngineKit

extension SpokenLanguage {
    /// A recording's language once it has a transcript: the one it was made in, or for Automatic the one
    /// most of the text is in.
    static func settled(_ code: String, in result: MeetingResult, fallback: AppLanguage) -> String {
        code == auto ? detect(result.segments.map(\.text).joined(separator: "\n"), fallback: fallback) : code
    }

    /// Korean or English; `fallback` when the text doesn't tell.
    static func detect(_ text: String, fallback: AppLanguage) -> String {
        guard let language = told(by: text), language != auto else {
            return fallback.rawValue
        }
        return language
    }
}
