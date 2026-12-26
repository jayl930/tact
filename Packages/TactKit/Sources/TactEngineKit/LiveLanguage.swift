/// The language each piece of live text is transcribed in. A picked one is used for all of them. In Automatic
/// the engine hears it by itself in longer pieces; those tell the meeting's language so far, and a short
/// piece, where it often hears another, gets that. As `LanguagePasses` does for a transcript.
public struct LiveLanguage: Sendable {
    /// Characters of what was said last that are looked at, so it follows a meeting that changes over.
    private static let recent = 1_000

    private let picked: String
    private var text = ""
    /// Of the meeting so far, once it is known.
    private var known: String?

    /// `language`: the picked one, or `SpokenLanguage.auto`.
    public init(_ language: String) {
        picked = language
    }

    /// For a piece of this many seconds.
    public func language(forPieceOf seconds: Double) -> String {
        guard picked == SpokenLanguage.auto, !LanguagePasses.isClear(seconds) else {
            return picked
        }
        return known ?? SpokenLanguage.auto
    }

    /// Takes in what a piece of this many seconds turned out to say.
    public mutating func add(_ said: String, seconds: Double) {
        guard picked == SpokenLanguage.auto, LanguagePasses.isClear(seconds) else {
            return
        }
        text = String((text + "\n" + said).suffix(Self.recent))
        if let told = SpokenLanguage.told(by: text), told != SpokenLanguage.auto {
            known = told
        }
    }
}
