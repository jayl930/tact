import Testing
@testable import TactCore

@Suite struct TypedTextTests {
    private func text(_ pieces: String..., language: String = "auto", terms: String = "") -> String {
        TypedText.text(of: pieces, language: language, terms: TermReplacements(terms))
    }

    // MARK: Joining

    @Test func piecesAreJoinedWithASpace() {
        #expect(text(" 내일 만나요. ", "", "세 시에요.") == "내일 만나요. 세 시에요.")
        #expect(text("See you tomorrow.", "At three.") == "See you tomorrow. At three.")
        #expect(text().isEmpty)
        #expect(text(" ", "\n").isEmpty)
    }

    @Test func japaneseAndChineseHaveNoSpaces() {
        #expect(text("明日会いましょう。", "三時に。", language: "ja") == "明日会いましょう。三時に。")
        #expect(text("明天见。", "三点。", language: "zh") == "明天见。三点。")
        // Found by itself, the characters tell.
        #expect(text("明日会いましょう。", "三時に。") == "明日会いましょう。三時に。")
        #expect(text("明日会いましょう。", "OK") == "明日会いましょう。 OK")
    }

    @Test func theGlossaryIsApplied() {
        #expect(text("엘엘엠은", "빨라요.", terms: "엘엘엠 → LLM") == "LLM은 빨라요.")
    }

    // MARK: Filler sounds

    @Test(arguments: [
        ("음, 내일 만나요.", "내일 만나요."),
        ("음 내일 만나요.", "내일 만나요."),
        ("으음... 그건 좋아요.", "그건 좋아요."),
        ("그건, 음, 좋아요.", "그건, 좋아요."),
        ("좋아요. 음 그럼 세 시.", "좋아요. 그럼 세 시."),
        ("어, 그래요.", "그래요."),
        ("어어… 그래요.", "그래요."),
        ("흠. 그래요.", "그래요."),
        ("에, 다음은요.", "다음은요."),
        ("좋아요. 음. 그럼 세 시.", "좋아요. 그럼 세 시."),
    ])
    func koreanFillersGo(said: String, typed: String) {
        #expect(text(said) == typed)
    }

    @Test(arguments: [
        "어 그래",
        "어",
        "흠 그래요",
        "그 사람이 저 사람이에요.",
        "그, 저, 뭐, 그런 거요.",
        "음악을 들어요.",
        "어디예요?",
        "에어컨을 켜 주세요.",
        "음? 뭐라고요?",
        "어? 정말요?",
        "이건 좋은 음",
        "이 음 높이가 좋아요.",
    ])
    func wordsThatCanBeMeantStay(said: String) {
        #expect(text(said) == said)
    }

    @Test(arguments: [
        ("Um, so I think it works.", "So I think it works."),
        ("Uh, um, we should go.", "We should go."),
        ("I think, um, we should go.", "I think, we should go."),
        ("I think uh we should go.", "I think we should go."),
        ("It works. Hmm, but slowly.", "It works. But slowly."),
        ("Erm... yes.", "Yes."),
        ("UHM, okay.", "Okay."),
        ("um, so it goes.", "so it goes."),
        ("Um, iPhone sales are up.", "iPhone sales are up."),
        ("Um, 음, 좋아요.", "좋아요."),
    ])
    func englishFillersGo(said: String, typed: String) {
        #expect(text(said) == typed)
    }

    @Test(arguments: ["An umbrella, a hummer.", "Uh-huh, right.", "Huh, right.", "The umm-ing stops."])
    func neverInsideAWord(said: String) {
        #expect(text(said) == said)
    }

    @Test func theFullStopStaysWithTheSentence() {
        #expect(text("I like it, um. Then he left.") == "I like it. Then he left.")
        #expect(text("그렇게 해요, 음.") == "그렇게 해요.")
        #expect(text("So I think, um") == "So I think")
        #expect(text("So I think, um...") == "So I think")
    }

    @Test(arguments: ["음", "음.", "음 음", "Um, uh...", "Hmm.", "어, 음", "음... 으음"])
    func nothingButFillersIsNothing(said: String) {
        #expect(text(said).isEmpty)
    }

    @Test func aFillerAtTheEndOfAPieceIsInTheMiddleOfTheText() {
        #expect(text("그러니까 음,", "내일이요.") == "그러니까 내일이요.")
    }

    // MARK: The space in front

    private func spaced(_ text: String = "좋아요.", after before: Character?, sinceLast: Double? = nil, language: String = "auto") -> String {
        TypedText.spaced(text, after: before, sinceLast: sinceLast, language: language)
    }

    @Test(arguments: Array("요a3.,!?…)]\"'"))
    func aSpaceAfterWhatStandsThere(before: Character) {
        #expect(spaced(after: before) == " 좋아요.")
    }

    @Test(arguments: Array(" \n\t([{/-@#"))
    func noneWhereItWouldBeTooMuch(before: Character) {
        #expect(spaced(after: before, sinceLast: 1) == "좋아요.")
    }

    @Test func withoutKnowingTheLastTextTells() {
        #expect(spaced(after: nil) == "좋아요.")
        #expect(spaced(after: nil, sinceLast: 5) == " 좋아요.")
        #expect(spaced(after: nil, sinceLast: 120) == "좋아요.")
    }

    @Test func japaneseAndChineseGetNone() {
        #expect(spaced("三時に。", after: "。") == "三時に。")
        #expect(spaced("三時に。", after: "は") == "三時に。")
        #expect(spaced("三時に。", after: nil, sinceLast: 5) == "三時に。")
        #expect(spaced("OK", after: "は", language: "ja") == "OK")
        #expect(spaced("三時に。", after: "a") == " 三時に。")
    }

    @Test func nothingStaysNothing() {
        #expect(spaced("", after: "a").isEmpty)
    }
}
