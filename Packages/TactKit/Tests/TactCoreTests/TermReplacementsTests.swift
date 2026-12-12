import Testing
import TactCore
import TactEngineKit

struct TermReplacementsTests {
    @Test func parsesArrowsAndSkipsJunk() {
        let terms = TermReplacements("엘엘엠 → LLM\n에이피아이 -> API\n깃허브 = GitHub\n\nnot a rule\n → empty")
        #expect(terms.rules.count == 3)
        #expect(TermReplacements("엘엘엠 => LLM\n깃허브 --> GitHub").apply("엘엘엠 깃허브") == "LLM GitHub")
    }

    @Test func keepsKoreanParticles() {
        let terms = TermReplacements("엘엘엠 → LLM")
        #expect(terms.apply("엘엘엠은 엘엘엠이고 엘엘엠") == "LLM은 LLM이고 LLM")
    }

    @Test func latinMatchesWholeWordsIgnoringCase() {
        let terms = TermReplacements("ai → AI")
        #expect(terms.apply("ai와 Ai, MAIN, aim") == "AI와 AI, MAIN, aim")
    }

    @Test func longestFirstAndNoRereplacement() {
        let terms = TermReplacements("엘엘엠 → LLM\n엘엘엠 모델 → LLM model\nLLM → 엘엘엠")
        #expect(terms.apply("엘엘엠 모델과 엘엘엠") == "LLM model과 LLM")
    }

    @Test func laterRuleForSameWordWins() {
        let terms = TermReplacements("깃헙 → Github\n깃헙 → GitHub")
        #expect(terms.apply("깃헙") == "GitHub")
    }

    @Test func appliesToEverySegment() {
        let result = MeetingResult(
            segments: [
                Segment(start: 0, end: 1, text: "엘엘엠", speaker: 0, track: .mic),
                Segment(start: 1, end: 2, text: "그냥 문장", speaker: 0, track: .mic),
            ],
            speakers: [], modelID: "m", embeddingModelID: "e")
        let fixed = TermReplacements("엘엘엠 → LLM").apply(to: result)
        #expect(fixed.segments.map(\.text) == ["LLM", "그냥 문장"])
    }
}
