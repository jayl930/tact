import Testing
@testable import TactEngineKit

@Suite struct LiveLanguageTests {
    private static let korean = "오늘 회의에서는 다음 분기 예산을 먼저 이야기하고 일정을 정하겠습니다."
    private static let english = "Let's go over the budget for the next quarter and then the schedule."

    @Test func aPickedLanguageIsUsedForAll() {
        var language = LiveLanguage("en")
        language.add(Self.korean, seconds: 6)
        #expect(language.language(forPieceOf: 0.8) == "en")
        #expect(language.language(forPieceOf: 6) == "en")
    }

    @Test func shortPiecesGetTheLanguageOfTheLongOnes() {
        var language = LiveLanguage(SpokenLanguage.auto)
        #expect(language.language(forPieceOf: 0.8) == "auto")
        language.add(Self.korean, seconds: 6)
        #expect(language.language(forPieceOf: 0.8) == "ko")
        #expect(language.language(forPieceOf: 2.5) == "ko")
        #expect(language.language(forPieceOf: 2.6) == "auto")
    }

    @Test func shortPiecesTellNothing() {
        var language = LiveLanguage(SpokenLanguage.auto)
        language.add("네, 맞아요.", seconds: 1)
        language.add("OK.", seconds: 3)
        #expect(language.language(forPieceOf: 1) == "auto")
    }

    @Test func oneSentenceInEnglishDoesNotTurnAKoreanMeeting() {
        var language = LiveLanguage(SpokenLanguage.auto)
        for _ in 0..<5 {
            language.add(Self.korean, seconds: 6)
        }
        language.add(Self.english, seconds: 6)
        #expect(language.language(forPieceOf: 1) == "ko")
        // The rest of it is in English.
        for _ in 0..<20 {
            language.add(Self.english, seconds: 6)
        }
        #expect(language.language(forPieceOf: 1) == "en")
    }
}
