import Testing
@testable import TactCore

/// Nothing a model wrote down as a fact gets lost, however it marks it.
@Suite struct LongSummaryNotesTests {
    /// Each heading with its notes.
    private func read(_ answer: String) -> [String: [String]] {
        Dictionary((LongSummary.notes(in: answer, piece: 1) ?? []).map { ($0.title, $0.notes) }) { $0 + $1 }
    }

    @Test func aBoldBulletIsANote() {
        #expect(read("## 예산\n- **예산은 3.5배로 늘었다.**\n- 다시 본다. [00:03:02]")
            == ["예산": ["예산은 3.5배로 늘었다.", "다시 본다. [00:03:02]"]])
        // The last one under its heading.
        #expect(read("## 예산\n- 다시 본다.\n- **총액 미정**\n\n## 일정\n- 5월에 연다.")
            == ["예산": ["다시 본다.", "총액 미정"], "일정": ["5월에 연다."]])
        #expect(read("## 예산\n- **늘었다**\n- **총액 미정**\n- **다시 본다**") == ["예산": ["늘었다", "총액 미정", "다시 본다"]])
        #expect(read("## 예산\n- **총액은 미정이다** [00:03:02]\n- 다시 본다.") == ["예산": ["총액은 미정이다 [00:03:02]", "다시 본다."]])
        let long = String(repeating: "장소와 비용 ", count: 10) + "검토"
        #expect(read("## 예산\n- **\(long)**\n- 다시 본다.") == ["예산": [long, "다시 본다."]])
    }

    @Test func aShortBoldBulletWithBulletsUnderItIsAHeading() {
        #expect(read("- **예산**\n  - 늘었다.\n  - 다시 본다.\n- **일정**:\n  - 5월에 연다.")
            == ["예산": ["늘었다.", "다시 본다."], "일정": ["5월에 연다."]])
    }

    @Test func aPlainLineUnderAHeadingIsANote() {
        #expect(read("## 예산\n예산이 **3.5배**로 늘었다.\n\n- 다시 본다.\n총액은 미정이다. [00:03:02]\n---\n## 일정\n5월에 연다.")
            == ["예산": ["예산이 3.5배로 늘었다.", "다시 본다.", "총액은 미정이다. [00:03:02]"], "일정": ["5월에 연다."]])
    }

    @Test func notesAboveTheFirstHeadingGoUnderItAndAPreambleDoesNot() {
        #expect(read("메모는 다음과 같다:\n- 5월에 연다. [00:01:02]\n장소는 미정이다. [00:02:02]\n## 예산\n- 늘었다.")
            == ["예산": ["5월에 연다. [00:01:02]", "장소는 미정이다. [00:02:02]", "늘었다."]])
        #expect(read("회의에서 나온 이야기를 정리했다.\n## 예산\n- 늘었다.") == ["예산": ["늘었다."]])
    }

    @Test func aNoteMarkedAsAHeadingStaysANote() {
        #expect(read("## 예산\n- 늘었다.\n### 총액은 미정이다. [00:03:02]\n## 일정\n- 5월에 연다.")
            == ["예산": ["늘었다.", "총액은 미정이다. [00:03:02]"], "일정": ["5월에 연다."]])
    }

    // MARK: What was written

    @Test func aSectionEndsWhereTheModelGoesOnWithTheNextOne() {
        func body(_ answer: String) -> String {
            LongSummary.body(in: answer, number: 3, title: "행사 일정")
        }
        #expect(body("## 3. 행사 일정\n글이다.\n\n## 4. 예산\n지어낸 글이다.\n\n## 5. 손님\n더 지어낸 글이다.") == "글이다.")
        #expect(body("글이다.\n# 4. 예산\n지어낸 글이다.") == "글이다.")
        // Numbers of its own start at 1, also when there are many.
        #expect(body("## 3. 행사 일정\n## 1. 배경\n글이다.\n## 2. 결론\n더 있다.") == "### 1. 배경\n글이다.\n### 2. 결론\n더 있다.")
        #expect(body("## 1. 가\n글이다.\n## 2. 나\n글이다.\n## 3. 다\n글이다.\n## 4. 라\n글이다.").hasSuffix("### 4. 라\n글이다."))
        #expect(body("글이다.\n### 4. 넷째\n더 있다.") == "글이다.\n### 4. 넷째\n더 있다.")
    }
}
