/// The language each piece of live text is transcribed in. A picked one is used for all of them. In Automatic
/// the engine hears it by itself in longer pieces; those tell the meeting's language so far, and a short
/// piece, where it often hears another, gets that. As `LanguagePasses` does for a transcript, each side has
/// its own: the other one may speak another language. Until a side has said enough it goes by the other.
public struct LiveLanguage: Sendable {
    /// Characters of what was said last that are looked at, so it follows a meeting that changes over.
    private static let recent = 1_000

    private let picked: String
    private var text: [TrackKind: String] = [:]
    /// Of each side so far, once it is known.
    private var known: [TrackKind: String] = [:]
    private var strange: [TrackKind: StrangeSpeech] = [:]

    /// `language`: the picked one, or `SpokenLanguage.auto`.
    public init(_ language: String) {
        picked = language
    }

    /// For a piece of this many seconds.
    public func language(forPieceOf seconds: Double, on track: TrackKind) -> String {
        guard picked == SpokenLanguage.auto, !LanguagePasses.isClear(seconds) else {
            return picked
        }
        return known[track] ?? known.first?.value ?? SpokenLanguage.auto
    }

    /// The language to try a piece again in when it came out in one no meeting is in: several short Korean
    /// answers in one piece do. Nil when it stays as it was heard.
    public func secondTry(for said: String, seconds: Double) -> String? {
        guard picked == SpokenLanguage.auto, LanguagePasses.isClear(seconds), StrangeSpeech.isStrange(said) else {
            return nil
        }
        return StrangeSpeech.korean
    }

    /// Whether what the second try made of the piece is the better text.
    public mutating func takes(secondTry again: String, seconds: Double, on track: TrackKind) -> Bool {
        let isKorean = strange[track, default: StrangeSpeech()].add(again: again, seconds: seconds)
        return isKorean && strange[track]?.isMostlyKorean == true
    }

    /// Takes in what a piece of this many seconds turned out to say.
    public mutating func add(_ said: String, seconds: Double, on track: TrackKind) {
        guard picked == SpokenLanguage.auto, LanguagePasses.isClear(seconds) else {
            return
        }
        let recent = String((text[track, default: ""] + "\n" + said).suffix(Self.recent))
        text[track] = recent
        if let told = SpokenLanguage.told(by: recent), told != SpokenLanguage.auto {
            known[track] = told
        }
    }
}
