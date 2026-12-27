import Testing
@testable import TactEngineKit

@Suite struct LiveLanguageTests {
    private static let korean = "오늘 회의에서는 다음 분기 예산을 먼저 이야기하고 일정을 정하겠습니다."
    private static let english = "Let's go over the budget for the next quarter and then the schedule."

    @Test func aPickedLanguageIsUsedForAll() {
        var language = LiveLanguage("en")
        language.add(Self.korean, seconds: 6, on: .mic)
        #expect(language.language(forPieceOf: 0.8, on: .mic) == "en")
        #expect(language.language(forPieceOf: 6, on: .mic) == "en")
    }

    @Test func shortPiecesGetTheLanguageOfTheLongOnes() {
        var language = LiveLanguage(SpokenLanguage.auto)
        #expect(language.language(forPieceOf: 0.8, on: .mic) == "auto")
        language.add(Self.korean, seconds: 6, on: .mic)
        #expect(language.language(forPieceOf: 0.8, on: .mic) == "ko")
        #expect(language.language(forPieceOf: 2.5, on: .mic) == "ko")
        #expect(language.language(forPieceOf: 2.6, on: .mic) == "auto")
    }

    @Test func shortPiecesTellNothing() {
        var language = LiveLanguage(SpokenLanguage.auto)
        language.add("네, 맞아요.", seconds: 1, on: .mic)
        language.add("OK.", seconds: 3, on: .mic)
        #expect(language.language(forPieceOf: 1, on: .mic) == "auto")
    }

    @Test func oneSentenceInEnglishDoesNotTurnAKoreanMeeting() {
        var language = LiveLanguage(SpokenLanguage.auto)
        for _ in 0..<5 {
            language.add(Self.korean, seconds: 6, on: .mic)
        }
        language.add(Self.english, seconds: 6, on: .mic)
        #expect(language.language(forPieceOf: 1, on: .mic) == "ko")
        // The rest of it is in English.
        for _ in 0..<20 {
            language.add(Self.english, seconds: 6, on: .mic)
        }
        #expect(language.language(forPieceOf: 1, on: .mic) == "en")
    }

    @Test func eachSideHasItsOwnLanguage() {
        var language = LiveLanguage(SpokenLanguage.auto)
        for _ in 0..<5 {
            language.add(Self.english, seconds: 6, on: .system)
        }
        // Nothing long was said into the microphone yet.
        #expect(language.language(forPieceOf: 1, on: .mic) == "en")
        language.add(Self.korean, seconds: 6, on: .mic)
        #expect(language.language(forPieceOf: 1, on: .mic) == "ko")
        #expect(language.language(forPieceOf: 1, on: .system) == "en")
    }

    @Test func onlyALongPieceThatCameOutStrangeIsTriedAgain() {
        let language = LiveLanguage(SpokenLanguage.auto)
        #expect(language.secondTry(for: "ねえ、まんねよ、ねえ。", seconds: 4) == "ko")
        #expect(language.secondTry(for: "是的，是的。", seconds: 4) == "ko")
        #expect(language.secondTry(for: "ねえ。", seconds: 1) == nil)
        #expect(language.secondTry(for: Self.korean, seconds: 6) == nil)
        #expect(language.secondTry(for: Self.english, seconds: 6) == nil)
        #expect(LiveLanguage("en").secondTry(for: "ねえ、ねえ。", seconds: 4) == nil)
    }

    /// Someone who speaks Japanese keeps it, also where a few words come out in Korean letters.
    @Test func theSecondTryIsTakenWhereMostOfItIsKorean() {
        var language = LiveLanguage(SpokenLanguage.auto)
        let here = language.takes(secondTry: "네, 맞아요, 네.", seconds: 4, on: .mic)
        let sentence = language.takes(secondTry: "来週の会議は水曜日です。", seconds: 6, on: .system)
        let answer = language.takes(secondTry: "하이, 이리스네.", seconds: 4, on: .system)
        let hereAgain = language.takes(secondTry: "네, 그럴게요.", seconds: 3, on: .mic)
        #expect([here, sentence, answer, hereAgain] == [true, false, false, true])
    }
}
