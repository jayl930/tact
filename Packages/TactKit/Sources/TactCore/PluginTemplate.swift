import Foundation

/// A value of a meeting that Tact can put into what a plugin is sent. Never audio, never a voice print.
public enum PluginValue: String, CaseIterable, Sendable {
    case transcript
    case timedTranscript = "transcript_timed"
    case title
    case date
    case time
    case attendees
    case language
    case meeting
    /// The glossary's words: how the user wants names and terms written.
    case terms

    /// What it is called in the text box and its menu.
    public func name(_ language: AppLanguage) -> String {
        switch self {
        case .transcript: language.pick("Transcript", "대화 내용")
        case .timedTranscript: language.pick("Transcript with timestamps", "대화 내용 (시간 포함)")
        case .title: language.pick("Title", "제목")
        case .date: language.pick("Date", "날짜")
        case .time: language.pick("Start~end", "시작~종료")
        case .attendees: language.pick("Attendees", "참여자")
        case .language: language.pick("Language", "언어")
        case .meeting: language.pick("Meeting name", "회의 이름")
        case .terms: language.pick("Glossary", "단어장")
        }
    }
}

/// Text with values in it. It is kept with `{{title}}`, the same in every language and in a plugin's
/// file, and shown and typed as `[Title]` or `[제목]`.
public enum PluginTemplate {
    /// In the body only: where the text to send goes.
    public static let text = "text"

    public static func textName(_ language: AppLanguage) -> String {
        language.pick("Content to send", "전송 내용")
    }

    /// What a new connection sends: the meeting's title, attendees, date and transcript, in the app's language.
    public static func standardText(_ language: AppLanguage) -> String {
        [
            language.pick("Title", "제목") + ": {{title}}",
            language.pick("Attendees", "참여자") + ": {{attendees}}",
            language.pick("Date", "날짜") + ": {{date}}",
            language.pick("Transcript", "대화") + ":",
            "{{transcript}}",
        ].joined(separator: "\n")
    }

    public static let standardBody = "{ \"text\": {{text}} }"

    /// The names a token is shown by: every value, and in a body also the text to send.
    private static func names(_ language: AppLanguage, body: Bool) -> [(token: String, name: String)] {
        var names = PluginValue.allCases.map { (token: $0.rawValue, name: $0.name(language)) }
        if body {
            names.append((token: text, name: textName(language)))
        }
        return names
    }

    /// `{{title}}` as `[Title]`.
    public static func shown(_ stored: String, in language: AppLanguage, body: Bool = false) -> String {
        let shownAs = Dictionary(uniqueKeysWithValues: names(language, body: body).map { ($0.token, $0.name) })
        return replacing(stored) { token in shownAs[token].map { "[\($0)]" } }
    }

    /// `[Title]` or `[제목]` as `{{title}}`, whichever language it was typed in. Other brackets stay text.
    public static func stored(_ shown: String, body: Bool = false) -> String {
        var stored = shown
        for language in AppLanguage.allCases {
            for (token, name) in names(language, body: body) {
                stored = stored.replacingOccurrences(of: "[\(name)]", with: "{{\(token)}}")
            }
        }
        return stored
    }

    /// Where the `[Title]`s are in shown text, to draw them as values.
    public static func valueRanges(in shown: String, language: AppLanguage, body: Bool = false) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        for (_, name) in names(language, body: body) {
            var from = shown.startIndex
            while let found = shown.range(of: "[\(name)]", range: from..<shown.endIndex) {
                ranges.append(found)
                from = found.upperBound
            }
        }
        return ranges.sorted { $0.lowerBound < $1.lowerBound }
    }

    /// The tokens in a template, in the order they first come up: "title", "text".
    public static func tokens(in stored: String) -> [String] {
        var tokens: [String] = []
        _ = replacing(stored) { token in
            if !tokens.contains(token) {
                tokens.append(token)
            }
            return nil
        }
        return tokens
    }

    /// The text to send for one meeting. A value the meeting doesn't have leaves nothing. With `text`,
    /// `{{text}}` is the text to send too, as where an app's variable takes it.
    public static func fill(_ stored: String, with values: [PluginValue: String], text: String? = nil) -> String {
        replacing(stored) { token in
            if token == Self.text, let text {
                return text
            }
            return PluginValue(rawValue: token).map { values[$0] ?? "" }
        }
    }

    /// The body to send: every token becomes a JSON string, whether or not quotes were typed around it.
    /// Nil when what is left is not JSON.
    public static func body(_ stored: String, text: String, values: [PluginValue: String]) -> Data? {
        let filled = replacing(stored, quoted: true) { token in
            if token == Self.text {
                return json(text)
            }
            return PluginValue(rawValue: token).map { json(values[$0] ?? "") }
        }
        let data = Data(filled.utf8)
        guard (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) != nil else {
            return nil
        }
        return data
    }

    /// The string as JSON, with its quotes.
    static func json(_ string: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: string, options: [.fragmentsAllowed, .withoutEscapingSlashes])
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
    }

    /// One pass over the template, so a `{{title}}` inside a transcript is left as it was said.
    /// `quoted` also takes the quotes typed around a token.
    private static func replacing(_ template: String, quoted: Bool = false, with value: (String) -> String?) -> String {
        var out = ""
        var rest = template[...]
        while let open = rest.range(of: "{{") {
            guard let close = rest[open.upperBound...].range(of: "}}"),
                  let replacement = value(String(rest[open.upperBound..<close.lowerBound])) else {
                out.append(contentsOf: rest[..<open.upperBound])
                rest = rest[open.upperBound...]
                continue
            }
            var before = rest[..<open.lowerBound]
            var after = rest[close.upperBound...]
            if quoted, before.hasSuffix("\""), after.hasPrefix("\"") {
                before = before.dropLast()
                after = after.dropFirst()
            }
            out.append(contentsOf: before)
            out.append(replacement)
            rest = after
        }
        out.append(contentsOf: rest)
        return out
    }
}

/// Where the summary is in a JSON answer: `result.choices[0].message`. Empty when the answer itself
/// is the summary.
public struct ResultPath: Equatable, Sendable {
    enum Step: Equatable, Sendable {
        case key(String)
        case index(Int)
    }

    let steps: [Step]

    /// Nil for a path that can't be read, such as `a[b]` or `a..b`.
    public init?(_ text: String) {
        var steps: [Step] = []
        var rest = text.trimmingCharacters(in: .whitespacesAndNewlines)[...]
        // "$.result" as in JSONPath is the same as "result".
        if rest.hasPrefix("$") {
            rest = rest.dropFirst()
        }
        var first = true
        while let character = rest.first {
            if character == "[" {
                guard let close = rest.firstIndex(of: "]"), let index = Int(rest[rest.index(after: rest.startIndex)..<close]), index >= 0 else {
                    return nil
                }
                steps.append(.index(index))
                rest = rest[rest.index(after: close)...]
            } else {
                if character == "." {
                    rest = rest.dropFirst()
                } else if !first {
                    return nil
                }
                let key = rest.prefix { $0 != "." && $0 != "[" && $0 != "]" }
                guard !key.isEmpty else {
                    return nil
                }
                steps.append(.key(String(key)))
                rest = rest[key.endIndex...]
            }
            first = false
        }
        self.steps = steps
    }

    /// The text there: a string, or strings in a list, one a line. Nil when there is none.
    public func summary(in answer: Data) -> String? {
        let json = try? JSONSerialization.jsonObject(with: answer, options: [.fragmentsAllowed])
        guard let json else {
            // Not JSON: the answer is the summary, when no place in it was named.
            return steps.isEmpty ? String(data: answer, encoding: .utf8).flatMap(Self.text) : nil
        }
        var value = json
        for step in steps {
            switch step {
            case .key(let key):
                guard let next = (value as? [String: Any])?[key] else {
                    return nil
                }
                value = next
            case .index(let index):
                guard let list = value as? [Any], list.indices.contains(index) else {
                    return nil
                }
                value = list[index]
            }
        }
        if let string = value as? String {
            return Self.text(string)
        }
        if let strings = value as? [String] {
            return Self.text(strings.joined(separator: "\n"))
        }
        return nil
    }

    private static func text(_ string: String) -> String? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
