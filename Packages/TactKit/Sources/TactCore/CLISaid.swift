import Foundation

/// What a tool said about a failure, and where: that decides which part of it has the reason.
enum CLISaid: Equatable {
    /// Its own message about the failure. The start says what it is.
    case message(String)
    /// What is on its standard error. Warnings can come first: the reason is at the end.
    case errorText(String)

    /// The most that is shown of it.
    private static let shownLimit = 2_000

    var text: String {
        switch self {
        case .message(let text), .errorText(let text): text
        }
    }

    /// The part to show.
    var shown: String {
        switch self {
        case .message(let text): String(text.prefix(Self.shownLimit))
        case .errorText(let text): String(text.suffix(Self.shownLimit))
        }
    }

    /// The failure it is. `judge` names the one that words, in small letters, stand for, if it knows them; it is asked about all
    /// that was said, and of standard error about the last line first, so a warning doesn't pass for the reason.
    func failure(_ judge: (_ words: String) -> CLIFailure?) -> CLIFailure {
        if case .errorText(let text) = self {
            for line in text.split(whereSeparator: \.isNewline).reversed() {
                if let failure = judge(line.lowercased()) {
                    return failure
                }
            }
        }
        return judge(text.lowercased()) ?? .failed(shown)
    }
}
