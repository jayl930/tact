import Foundation
import Testing
import TactEngineKit
@testable import TactCore

private func result(_ lines: [String]) -> MeetingResult {
    MeetingResult(
        segments: lines.enumerated().map { Segment(start: Double($0.offset), end: Double($0.offset + 1), text: $0.element, speaker: 0, track: .mic) },
        speakers: [], modelID: "m", embeddingModelID: "e")
}

@Suite struct GlossaryTests {
    @Test func keepsWordsAndWhatTheyWereHeardAs() {
        var glossary = Glossary()
        glossary.add("올거나이즈", heard: ["올가나이즈"])
        glossary.add("올거나이즈", heard: ["얼거나이즈", "올가나이즈"])
        glossary.add("RAG", heard: ["라그"])
        #expect(glossary.words == ["올거나이즈", "RAG"])
        #expect(glossary.entries[0].heard == ["올가나이즈", "얼거나이즈"])
        #expect(glossary.replacements.apply("올가나이즈와 얼거나이즈, 라그는") == "올거나이즈와 올거나이즈, RAG는")
        #expect(Glossary(stored: glossary.stored) == glossary)
        #expect(Glossary(stored: "not json").isEmpty)
        glossary.remove("RAG")
        #expect(glossary.words == ["올거나이즈"])
    }

    @Test func takesOverTheOldReplaceWordsRules() {
        let glossary = Glossary(replacing: "엘엘엠 → LLM\n라그 → RAG\n랙 → RAG\nnot a rule")
        #expect(Set(glossary.words) == ["LLM", "RAG"])
        #expect(Set(glossary.entries.first { $0.word == "RAG" }?.heard ?? []) == ["라그", "랙"])
    }

    /// A word heard as another word that is in the glossary would flip back and forth.
    @Test func aSpellingIsNeverAlsoAWord() {
        var glossary = Glossary([.init(word: "올가나이즈")])
        glossary.add("올거나이즈", heard: ["올가나이즈"])
        #expect(glossary.words == ["올거나이즈"])
    }

    @Test func aRemovedWordComesBackInItsPlace() {
        let before = Glossary([.init(word: "올거나이즈", heard: ["올가나이즈"]), .init(word: "RAG", heard: ["라그", "랙"]), .init(word: "LLM")])
        var glossary = before
        glossary.remove("RAG")
        glossary.restore(.init(word: "RAG", heard: ["라그", "랙"]), at: 1)
        #expect(glossary == before)
        // Others went meanwhile.
        glossary = Glossary()
        glossary.restore(.init(word: "RAG", heard: ["라그"]), at: 1)
        #expect(glossary.entries == [.init(word: "RAG", heard: ["라그"])])
    }

    @Test func aRemovedWordThatWasAddedAgainIsThereOnce() {
        var glossary = Glossary([.init(word: "RAG", heard: ["래그"])])
        glossary.restore(.init(word: "RAG", heard: ["라그"]), at: 0)
        #expect(glossary.words == ["RAG"])
        #expect(Set(glossary.entries.first?.heard ?? []) == ["라그", "래그"])
    }

    @Test func findsASpellingFix() {
        let fix = Transcript.correction(from: "그리고 올가나이즈 API 연동은", to: "그리고 올거나이즈 API 연동은", language: "ko")
        #expect(fix == WordCorrection(heard: "올가나이즈", word: "올거나이즈"))
        // The particle after both is neither's.
        #expect(Transcript.correction(from: "올가나이즈가 했다", to: "올거나이즈가 했다", language: "ko")
                == WordCorrection(heard: "올가나이즈", word: "올거나이즈"))
        #expect(Transcript.correction(from: "라그 파이프라인", to: "RAG 파이프라인", language: "ko") == WordCorrection(heard: "라그", word: "RAG"))
        #expect(Transcript.correction(from: "엘 엘 엠 모델", to: "LLM 모델", language: "ko") == WordCorrection(heard: "엘 엘 엠", word: "LLM"))
        #expect(Transcript.correction(from: "the llm works.", to: "the LLM works.", language: "en") == WordCorrection(heard: "llm", word: "LLM"))
    }

    @Test func aRewriteIsNotASpellingFix() {
        // Two places changed.
        #expect(Transcript.correction(from: "올가나이즈 일정은 다음 주", to: "올거나이즈 일정은 다음 달", language: "ko") == nil)
        // A different word.
        #expect(Transcript.correction(from: "다음 주 화요일에", to: "다음 주 금요일에", language: "ko") == nil)
        #expect(Transcript.correction(from: "화요일", to: "수요일", language: "ko") == nil)
        // The sentence was rewritten.
        #expect(Transcript.correction(from: "그리고 API 연동 범위는 이번 주 안에 정리해서 공유드릴게요",
                                      to: "API 연동 범위는 이번 주 안에 공유하기로 했다", language: "ko") == nil)
        // Only the particle changed, or a word was only added or taken out.
        #expect(Transcript.correction(from: "올가나이즈가 했다", to: "올가나이즈는 했다", language: "ko") == nil)
        #expect(Transcript.correction(from: "네 그럼 그렇게 해요", to: "그럼 그렇게 해요", language: "ko") == nil)
        #expect(Transcript.correction(from: "今日は", to: "今日も", language: "ja") == nil)
    }

    @Test func replaceAllFindsTheSameAndCloseSpellings() {
        let transcript = result(["올가나이즈 쪽 일정, 올가나이즈가 맞춰요.", "얼거나이즈 측 검토는 올거나이즈가 해요", "가나다 회의록"])
        let fix = WordCorrection(heard: "올가나이즈", word: "올거나이즈")
        let places = Transcript.places(of: fix, in: transcript, language: "ko")
        #expect(places == [WordPlace(line: 0, word: 0), WordPlace(line: 0, word: 3), WordPlace(line: 1, word: 0)])
        let replaced = Transcript.replacing(places, with: fix, in: transcript)
        #expect(replaced.segments.map(\.text) == ["올거나이즈 쪽 일정, 올거나이즈가 맞춰요.", "올거나이즈 측 검토는 올거나이즈가 해요", "가나다 회의록"])
        #expect(replaced.edited == true)
    }

    /// What follows the word stays, also an ending that is no particle. A word that is right already is left alone
    /// with such an ending, as it is with a particle.
    @Test func replaceAllKeepsAnEndingThatIsNoParticle() {
        let transcript = result(["올가나이즈씨 오셨어요", "올거나이즈님은 안 해요", "올거나이즈들, 얼거나이즈씨가"])
        let fix = WordCorrection(heard: "올가나이즈", word: "올거나이즈")
        let places = Transcript.places(of: fix, in: transcript, language: "ko")
        #expect(places == [WordPlace(line: 0, word: 0), WordPlace(line: 2, word: 1)])
        let replaced = Transcript.replacing(places, with: fix, in: transcript)
        #expect(replaced.segments.map(\.text) == ["올거나이즈씨 오셨어요", "올거나이즈님은 안 해요", "올거나이즈들, 올거나이즈씨가"])
    }

    /// Undo takes back the words alone: a speaker named after Replace all keeps the name.
    @Test func undoKeepsWhatWasDoneSince() {
        let before = result(["올가나이즈 쪽 일정", "올가나이즈가 해요", "가나다 회의록"])
        let fix = WordCorrection(heard: "올가나이즈", word: "올거나이즈")
        let places = Transcript.places(of: fix, in: before, language: "ko")
        var now = Transcript.replacing(places, with: fix, in: before)
        now.segments[0].speaker = 3
        now.segments[1].text = "올거나이즈가 다시 해요"
        let undone = Transcript.undoing(places, with: fix, from: before, in: now)
        #expect(undone.segments.map(\.text) == ["올가나이즈 쪽 일정", "올거나이즈가 다시 해요", "가나다 회의록"])
        #expect(undone.segments[0].speaker == 3)
    }

    /// A short word only replaces what it was heard as: a close spelling may be another word.
    @Test func shortWordsOnlyReplaceWhatTheyWereHeardAs() {
        let transcript = result(["라그 그리고 라그는 랙도"])
        let fix = WordCorrection(heard: "라그", word: "RAG")
        let places = Transcript.places(of: fix, in: transcript, language: "ko")
        #expect(places.count == 2)
        #expect(Transcript.replacing(places, with: fix, in: transcript).segments[0].text == "RAG 그리고 RAG는 랙도")
    }

    @Test func theStandardPromptNamesTheGlossary() {
        #expect(SummaryPrompt.meeting(.korean).contains("단어장: {{terms}}\n<transcript>"))
        #expect(SummaryPrompt.meeting(.english).contains("Glossary: {{terms}}"))
        #expect(SummaryPrompt.instructions.contains("glossary"))
    }
}
