import Foundation
import Synchronization
import Testing
@testable import TactCore

/// A model that answers from a closure and remembers what it was asked.
private final class FakeModel: Sendable {
    struct Asked: Sendable {
        var step: SummaryStep?
        var prompt: ModelPrompt
    }

    typealias Answer = @Sendable (SummaryStep?, ModelPrompt) -> Result<String, PluginFailure>

    private struct State: Sendable {
        var step: SummaryStep?
        var asked: [Asked] = []
    }

    private let state = Mutex(State())
    private let answer: Answer

    init(_ answer: @escaping Answer = { FakeModel.usual($0, $1) }) {
        self.answer = answer
    }

    var asked: [Asked] { state.withLock { $0.asked } }
    var steps: [SummaryStep?] { asked.map(\.step) }

    func make(_ values: [PluginValue: String], extra: String = "", context: Int = 16_384) async -> Result<String, PluginFailure> {
        await LongSummary.make(values, extra: extra, context: context, progress: { step in
            self.state.withLock { $0.step = step }
        }, ask: { prompt in
            let step = self.state.withLock { state in
                state.asked.append(Asked(step: state.step, prompt: prompt))
                return state.step
            }
            return self.answer(step, prompt)
        })
    }

    static func isSplit(_ prompt: ModelPrompt) -> Bool {
        prompt.system.contains("2~4개의 하위 주제") || prompt.system.contains("2 to 4 subtopics")
    }

    /// What a model that keeps to the format answers: two topics a piece, all of them one outline entry each.
    static func usual(_ step: SummaryStep?, _ prompt: ModelPrompt) -> Result<String, PluginFailure> {
        switch step {
        case .notes(let number, _):
            .success("## 주제 \(number)-가\n- 첫 메모다. [00:00:10]\n- 둘째 메모다. [00:01:10]\n\n## 주제 \(number)-나\n- 셋째 메모다. [00:02:10]")
        case .outline: .success("1. 앞 이야기: C1-1, C1-2\n2. 뒤 이야기: C2-1, C2-2")
        case .writing: .success("## 9. 다른 제목\n본문이다.")
        case .opening: .success("## 이 회의는\n두 사람이 만나 일정을 이야기했다.")
        case .waiting, nil: .failure(.notFound)
        }
    }
}

private func stamp(_ seconds: Int) -> String {
    TranscriptRenderer.timestamp(Double(seconds))
}

/// A line every `step` seconds.
private func transcript(minutes: Int, every step: Int = 30, text: String = "일정은 다음 주에 다시 이야기해요.") -> String {
    stride(from: 0, to: minutes * 60, by: step).map { second in
        "[\(stamp(second))] \(second / step % 2 == 0 ? "민지" : "준호"): \(text)"
    }
    .joined(separator: "\n")
}

private func values(_ transcript: String, language: String = "한국어") -> [PluginValue: String] {
    [
        .timedTranscript: transcript, .title: "봄 행사 준비", .date: "2026-03-02", .time: "10:00~10:40",
        .attendees: "민지, 준호, 참여자 3", .language: language, .meeting: "", .terms: "Tact, RAG",
    ]
}

@Suite struct LongSummaryPieceTests {
    @Test func isLongOnlyOver20Minutes() {
        #expect(!LongSummary.isLong([:]))
        #expect(!LongSummary.isLong(PluginSample.values(.korean)))
        #expect(!LongSummary.isLong(values(transcript(minutes: 19))))
        #expect(LongSummary.isLong(values(transcript(minutes: 21))))
    }

    @Test func oneSpeakerWithoutAPauseIsLongToo() {
        let talk = "[00:00:00] 민지: " + String(repeating: "This is a long lecture. ", count: 1500)
        #expect(LongSummary.isLong(values(talk)))
    }

    @Test func aTokenIsThreeBytesOrOneDigitOrMark() {
        #expect(LongSummary.tokens("") == 0)
        #expect(LongSummary.tokens("abcd") == 2)
        #expect(LongSummary.tokens("회의") == 2)
        #expect(LongSummary.tokens("[00:12:34]") == 10)
        #expect(LongSummary.tokens("…") == 1)
    }

    /// Three minutes of a meeting, and what it came to in the tokenizers of Qwen 3, Gemma 3 and Llama 3.1.
    struct Counted: Sendable {
        var minute: [String]
        var real: [Int]

        var text: String {
            (0..<3).flatMap { number in minute.map { "[00:0\(number):\($0)" } }.joined(separator: "\n")
        }
    }

    /// A few words at a time are mostly time stamps and marks, which cost far more than their bytes tell.
    @Test(arguments: [
        Counted(minute: ["03] Mina: Yeah, okay.", "07] Jun: Right.", "12] Mina: Mm-hm.", "18] Alex: I think so, yeah.",
                         "24] Jun: Okay, next one.", "41] Mina: Sure, go ahead."],
                real: [311, 252, 306]),
        Counted(minute: [
            "03] Mina: The release is planned for the second week of March, and we still need the security review before we can send "
                + "anything to customers.",
            "24] Jun: I talked with the infrastructure team yesterday and they said the migration takes about four hours if nothing "
                + "goes wrong.",
        ], real: [218, 198, 216]),
        Counted(minute: ["03] 민아: 네, 맞아요.", "07] 준: 네.", "12] 민아: 음, 그렇죠.", "18] 준: 그건 다음에 하죠."],
                real: [212, 171, 225]),
        Counted(minute: [
            "03] 민아: 이번 릴리스는 삼월 둘째 주로 예정되어 있고 고객에게 보내기 전에 보안 검토를 먼저 끝내야 합니다.",
            "24] 준: 어제 인프라 팀과 이야기했는데 문제가 없으면 이전 작업은 네 시간 정도 걸린다고 했습니다.",
        ], real: [233, 225, 279]),
    ])
    func theGuessIsNeverBelowWhatModelsCount(_ sample: Counted) throws {
        let most = try #require(sample.real.max())
        #expect(LongSummary.tokens(sample.text) >= most)
        // And no waste of the room either.
        #expect(LongSummary.tokens(sample.text) < most * 8 / 5)
    }

    @Test func aLineWithoutATimeBelongsToTheOneBefore() {
        let lines = LongSummary.lines(in: "[00:00:04] 민지: 안녕\n더 할 말\n\n[01:02:03] 준호: 네")
        #expect(lines == [
            .init(start: 4, text: "[00:00:04] 민지: 안녕\n더 할 말"),
            .init(start: 3723, text: "[01:02:03] 준호: 네"),
        ])
    }

    @Test func aPieceEndsBeforeTheLineThatStarts20MinutesIn() {
        let lines = [0, 1199, 1200, 2399, 2400, 3000].map { LongSummary.Line(start: $0, text: "[\(stamp($0))] 민지: 네") }
        let pieces = LongSummary.pieces(of: lines, room: 1000)
        #expect(pieces.map { $0.split(separator: "\n").count } == [2, 2, 2])
        #expect(pieces[1].hasPrefix("[00:20:00]"))
    }

    @Test func aShortLastPieceJoinsTheOneBeforeWhenItFits() {
        let lines = [0, 600, 1200, 1400].map { LongSummary.Line(start: $0, text: "[\(stamp($0))] 민지: 네") }
        #expect(LongSummary.pieces(of: lines, room: 1000).count == 1)
        // A line is 15 tokens, most of them its time: two fit in 30, all four don't.
        #expect(LongSummary.pieces(of: lines, room: 30).count == 2)
        let later = lines + [LongSummary.Line(start: 1500, text: "[00:25:00] 민지: 네")]
        #expect(LongSummary.pieces(of: later, room: 1000).count == 2)
    }

    @Test func aPieceNeverTakesMoreThanItsRoom() {
        let lines = LongSummary.lines(in: transcript(minutes: 60, every: 5))
        let pieces = LongSummary.pieces(of: lines, room: 700)
        #expect(pieces.count > 3)
        #expect(pieces.allSatisfy { LongSummary.tokens($0) <= 700 })
        #expect(pieces.joined(separator: "\n") == transcript(minutes: 60, every: 5))
    }

    @Test func aLineTooLongIsCutAfterASentenceAndKeepsItsName() {
        let sentence = "It costs 3.5 million in total. "
        let line = LongSummary.Line(start: 60, text: "[00:01:00] Mina: " + String(repeating: sentence, count: 40))
        let parts = LongSummary.cut(line, to: 300)
        #expect(parts.count > 3)
        #expect(parts.allSatisfy { $0.text.hasPrefix("[00:01:00] Mina: It costs") && $0.text.hasSuffix("total.") })
        #expect(parts.allSatisfy { $0.text.utf8.count <= 300 })
    }

    @Test func aPieceIsHalvedAtTheLineNearestItsMiddle() throws {
        let lines = (0..<41).map { "[\(stamp($0 * 30))] 민지: 일정은 다음 주에 다시 이야기해요." }
        let halves = try #require(LongSummary.halves(of: lines.joined(separator: "\n")))
        #expect(halves.map { $0.split(separator: "\n").count }.sorted() == [20, 21])
        #expect(halves.joined(separator: "\n") == lines.joined(separator: "\n"))
        #expect(LongSummary.halves(of: lines.prefix(10).joined(separator: "\n")) == nil)
    }

    @Test func aPieceOfOneSpeakerIsHalvedAfterASentence() throws {
        let piece = "[00:01:00] Mina: " + String(repeating: "It costs 3.5 million in total. ", count: 60)
        let halves = try #require(LongSummary.halves(of: piece))
        #expect(halves.count == 2)
        #expect(halves.allSatisfy { $0.hasPrefix("[00:01:00] Mina: It costs") && $0.hasSuffix("total.") })
        #expect(halves.allSatisfy { LongSummary.tokens($0) < LongSummary.tokens(piece) * 3 / 4 })
    }

    @Test func aTextWithoutSentencesIsCutAtASpaceOrAnywhere() {
        #expect(LongSummary.cut("one two three four", to: 9) == ["one two", "three", "four"])
        #expect(LongSummary.cut("가나다라마", to: 6) == ["가나", "다라", "마"])
        // A character larger than the room still moves on.
        #expect(LongSummary.cut("가나", to: 2) == ["가", "나"])
    }
}

@Suite struct LongSummaryReadingTests {
    @Test func readsHeadingsAndBullets() {
        let found = LongSummary.notes(in: """
            메모는 다음과 같다.

            ## 1. 행사 일정
            - 행사는 5월에 연다. [00:01:02]
            * **장소**는 아직 정하지 않았다. [00:02:02]

            ## 빈 주제
            ## 예산:
            • 3.5배로 늘었다. [00:03:02]
            """, piece: 2)
        #expect(found == [
            .init(id: "C2-1", title: "행사 일정", notes: ["행사는 5월에 연다. [00:01:02]", "장소는 아직 정하지 않았다. [00:02:02]"]),
            .init(id: "C2-2", title: "예산", notes: ["3.5배로 늘었다. [00:03:02]"]),
        ])
    }

    @Test func readsBoldAndNumberedHeadings() {
        let found = LongSummary.notes(in: """
            **1. Venue**
            - The hall is free in May. [00:01:02]
            2. **Budget**:
            - Nobody knows the total yet. [00:03:02]
            3. Guests
            - 80 people are invited. [00:04:02]
            """, piece: 1)
        #expect(found?.map(\.title) == ["Venue", "Budget", "Guests"])
        #expect(found?.map(\.notes.count) == [1, 1, 1])
    }

    @Test func readsNumberedNotes() {
        let found = LongSummary.notes(in: "## Venue\n1. The hall is free. [00:01:02]\n2. It has a stage. [00:01:09]", piece: 1)
        #expect(found?.first?.notes == ["The hall is free. [00:01:02]", "It has a stage. [00:01:09]"])
    }

    @Test func tellsNothingToNoteFromAnAnswerItCantRead() {
        #expect(LongSummary.notes(in: "없음", piece: 1) == [])
        #expect(LongSummary.notes(in: "**NONE.**", piece: 1) == [])
        #expect(LongSummary.notes(in: "## 잡담\n- 없음", piece: 1) == [])
        #expect(LongSummary.notes(in: "", piece: 1) == nil)
        #expect(LongSummary.notes(in: "회의에서 여러 이야기를 했다.", piece: 1) == nil)
        #expect(LongSummary.notes(in: "- 제목 없는 메모다.", piece: 1) == nil)
    }

    @Test func aNoteAndATitleHaveALimit() throws {
        let long = String(repeating: "가", count: 5000)
        let found = try #require(LongSummary.notes(in: "## \(long)\n- \(long)", piece: 1)?.first)
        #expect(LongSummary.tokens(found.title) <= LongSummaryPrompts.titleTokens)
        #expect(LongSummary.tokens(found.notes[0]) <= LongSummaryPrompts.noteTokens)
    }

    @Test func takesTheTimeOffANote() {
        #expect(LongSummary.untimed("행사는 5월이다. [00:01:02]") == "행사는 5월이다.")
        #expect(LongSummary.untimed("[A] 안이다.") == "[A] 안이다.")
    }

    @Test func stripsThinkingAndFences() {
        #expect(LongSummary.plain("<think>\n음\n</think>\n```markdown\n## 제목\n글\n```") == "## 제목\n글")
        #expect(LongSummary.plain("  글 \n") == "글")
    }

    @Test func stripsTheHeadingOfASection() {
        func body(_ answer: String) -> String {
            LongSummary.body(in: answer, number: 3, title: "행사 일정")
        }
        #expect(body("## 3. 행사 일정\n글이다.") == "글이다.")
        #expect(body("# 아무 제목\n\n글이다.") == "글이다.")
        #expect(body("**3. 행사 일정**\n글이다.") == "글이다.")
        #expect(body("섹션은 다음과 같다:\n\n## 3. 행사 일정\n글이다.") == "글이다.")
        #expect(body("글이다.\n## 배경\n더 있다.") == "글이다.\n### 배경\n더 있다.")
        #expect(body("### 배경\n글이다.") == "### 배경\n글이다.")
        #expect(body("**배경.** 글이다.") == "**배경.** 글이다.")
        #expect(body("## 3. 행사 일정") == "")
    }

    @Test func putsTheOpenerUnderItsHeading() {
        func opener(_ answer: String) -> String? {
            LongSummary.opener(in: answer, language: .korean)
        }
        #expect(opener("## 이 회의는\n글이다.") == "## 이 회의는\n글이다.")
        #expect(opener("글이다.") == "## 이 회의는\n글이다.")
        #expect(opener("## 회의 개요\n글이다.") == "## 이 회의는\n글이다.")
        #expect(opener("다음과 같다:\n## 이 회의는\n글이다.") == "## 이 회의는\n글이다.")
        #expect(opener("## 이 회의는 봄 행사를 준비하려고 모인 자리다.") == "## 이 회의는\n이 회의는 봄 행사를 준비하려고 모인 자리다.")
        #expect(opener("글이다.\n\n## 1. 행사 일정\n베낀 글이다.") == "## 이 회의는\n글이다.")
        #expect(opener("## 이 회의는") == nil)
        #expect(opener("") == nil)
    }

    @Test func anotherLanguageKeepsTheHeadingOfTheModel() {
        #expect(LongSummary.opener(in: "## この会議について\n春の行事です。", language: .other("日本語")) == "## この会議について\n春の行事です。")
        #expect(LongSummary.opener(in: "**この会議について**\n春の行事です。", language: .other("日本語")) == "## この会議について\n春の行事です。")
        #expect(LongSummary.opener(in: "春の行事です。", language: .other("日本語")) == "春の行事です。")
    }

    @Test func shortensEverySectionByTheSameShare() {
        let sections = [String(repeating: "a", count: 3000), String(repeating: "가", count: 2000)]
        let short = LongSummary.shortened(sections, to: 1000)
        #expect(LongSummary.tokens(short.joined(separator: "\n\n")) <= 1000)
        #expect(short.allSatisfy { $0.hasSuffix("…") })
        #expect((990...1000).contains(short[0].utf8.count))
        #expect((1980...2000).contains(short[1].utf8.count))
        #expect(LongSummary.shortened(sections, to: 5000) == sections)
        #expect(LongSummary.shortened(sections, to: -5) == ["", ""])
    }
}

@Suite struct LongSummaryPromptTests {
    private func prompts(_ values: [PluginValue: String], extra: String = "", context: Int = 16_384) -> LongSummaryPrompts {
        LongSummaryPrompts(values, extra: extra, context: context)
    }

    @Test func knowsTheLanguageByEitherName() {
        #expect(LongSummaryPrompts.Language(name: "한국어") == .korean)
        #expect(LongSummaryPrompts.Language(name: "Korean") == .korean)
        #expect(LongSummaryPrompts.Language(name: "영어") == .english)
        #expect(LongSummaryPrompts.Language(name: "日本語") == .other("日本語"))
    }

    @Test func theHeaderLeavesOutWhatIsEmptyAndUnnamedSpeakers() {
        let user = prompts(values("")).notes("글", number: 1, of: 2, earlier: [], again: false).user
        #expect(user.hasPrefix("제목: 봄 행사 준비\n날짜와 시간: 2026-03-02 10:00~10:40\n참여자"))
        #expect(user.contains(": 민지, 준호\n"))
        #expect(!user.contains("회의 이름"))
        #expect(user.contains("Tact, RAG"))
        #expect(LongSummaryPrompts.isNumbered("Speaker 12"))
        #expect(!LongSummaryPrompts.isNumbered("Speakerman"))
    }

    @Test func theUsersWishesGoIntoWritingAndOpeningOnly() {
        let made = prompts(values(""), extra: "  할 일을 표로 정리해 줘 \n")
        let groups = [LongSummary.NoteGroup(title: nil, notes: ["메모다."])]
        #expect(made.write(groups, topic: "1. 일정", part: 1, of: 1, contents: "").system.hasSuffix("\n할 일을 표로 정리해 줘"))
        #expect(made.opening(contents: "", sections: []).system.hasSuffix("\n할 일을 표로 정리해 줘"))
        #expect(!made.notes("", number: 1, of: 1, earlier: [], again: false).system.contains("할 일을 표로"))
        let without = prompts(values(""), extra: " \n")
        #expect(without.opening(contents: "", sections: []).system.hasSuffix("이다."))
    }

    @Test func anOutlineThatDoesntFitShowsFewerNotes() throws {
        let long = String(repeating: "메모", count: 40)
        func outline(_ count: Int) -> ModelPrompt? {
            let many = (1...count).map { LongSummary.Heading(id: "C1-\($0)", title: "주제 \($0)", notes: [long, long, long, long]) }
            return prompts(values(""), context: 8_192).outline(many)
        }
        func samples(_ count: Int) throws -> Int {
            try #require(outline(count)).user.components(separatedBy: "\n  - ").count - 1
        }
        #expect(try samples(10) == 30)
        #expect(try samples(40) == 40)
        #expect(try samples(100) == 0)
        #expect(outline(2000) == nil)
    }

    @Test func aSectionOfAPartSaysSo() {
        let groups = [LongSummary.NoteGroup(title: "비용", notes: ["메모다."])]
        let made = prompts(values(""))
        #expect(made.write(groups, topic: "1. 일정", part: 2, of: 3, contents: "1. 일정").user.contains("2번째 부분"))
        #expect(!made.write(groups, topic: "1. 일정", part: 1, of: 1, contents: "1. 일정").user.contains("번째 부분"))
        #expect(made.write(groups, topic: "1. 일정", part: 1, of: 1, contents: "1. 일정").user.contains("[하위 묶음: 비용]\n- 메모다."))
    }
}

@Suite struct LongSummaryTests {
    private let meeting = values(transcript(minutes: 40))

    @Test func writesTheMinutesStepByStep() async {
        let model = FakeModel()
        let answer = await model.make(meeting)
        #expect(answer == .success("""
            ## 이 회의는
            두 사람이 만나 일정을 이야기했다.

            ## 1. 앞 이야기
            본문이다.

            ## 2. 뒤 이야기
            본문이다.
            """))
        #expect(model.steps == [.notes(1, total: 2), .notes(2, total: 2), .outline, .writing(1, total: 2), .writing(2, total: 2), .opening])
        #expect(model.asked[1].prompt.user.contains("\"주제 1-가\", \"주제 1-나\""))
    }

    @Test func theSameMeetingGivesTheSamePrompts() async {
        let (first, second) = (FakeModel(), FakeModel())
        _ = await first.make(meeting, extra: "짧게")
        _ = await second.make(meeting, extra: "짧게")
        #expect(first.asked.map(\.prompt) == second.asked.map(\.prompt))
    }

    @Test func asksOnceMoreForNotesItCantRead() async {
        let model = FakeModel { step, prompt in
            if step == .notes(1, total: 2), !prompt.user.contains("앞선 답") {
                return .success("알겠습니다.")
            }
            return FakeModel.usual(step, prompt)
        }
        let answer = await model.make(meeting)
        #expect((try? answer.get()) != nil)
        #expect(model.steps.prefix(3) == [.notes(1, total: 2), .notes(1, total: 2), .notes(2, total: 2)])
        // The same prompt would only bring back the remembered answer.
        #expect(model.asked[0].prompt != model.asked[1].prompt)
    }

    @Test func notesItCantReadTwiceEndIt() async {
        let model = FakeModel { _, _ in .success("알겠습니다.") }
        #expect(await model.make(meeting) == .failure(.noSummary("알겠습니다.")))
        #expect(model.asked.count == 2)
    }

    @Test func anOutlineThatWasCutOffLeavesEveryHeadingItsSection() async throws {
        let model = FakeModel { step, prompt in
            step == .outline ? .failure(.model(.cutOff)) : FakeModel.usual(step, prompt)
        }
        let minutes = try await model.make(meeting).get()
        #expect(minutes.contains("## 1. 주제 1-가\n") && minutes.contains("## 4. 주제 2-나\n"))
    }

    @Test func aHeadingTheOutlineForgotIsKept() async throws {
        let model = FakeModel { step, prompt in
            step == .outline ? .success("1. 처음: C1-1, C7-7\n2. 다음: C1-2, C2-1") : FakeModel.usual(step, prompt)
        }
        let minutes = try await model.make(meeting).get()
        #expect(minutes.contains("## 1. 처음\n") && minutes.contains("## 2. 다음\n") && minutes.contains("## 3. 주제 2-나\n"))
    }

    @Test func everyOtherFailureEndsItUnchanged() async {
        for failed in [SummaryStep.notes(2, total: 2), .outline, .writing(2, total: 2), .opening] {
            let model = FakeModel { step, prompt in
                step == failed ? .failure(.model(.ollamaNotRunning)) : FakeModel.usual(step, prompt)
            }
            #expect(await model.make(meeting) == .failure(.model(.ollamaNotRunning)))
            #expect(model.steps.last == failed)
        }
    }

    @Test func aSectionThatWasCutOffGetsMoreRoomOnce() async throws {
        let model = FakeModel { step, prompt in
            step == .writing(1, total: 2) && prompt.maxTokens < 1000 ? .failure(.model(.cutOff)) : FakeModel.usual(step, prompt)
        }
        _ = try await model.make(meeting).get()
        let limits = model.asked.filter { $0.step == .writing(1, total: 2) }.map(\.prompt.maxTokens)
        #expect(limits == [710, 1420])

        let hopeless = FakeModel { step, prompt in
            step == .writing(1, total: 2) ? .failure(.model(.cutOff)) : FakeModel.usual(step, prompt)
        }
        let minutes = try await hopeless.make(meeting).get()
        #expect(hopeless.steps.filter { $0 == .writing(1, total: 2) }.count == 2)
        // Its notes stand in for it.
        #expect(minutes.contains("\n\n## 1. 앞 이야기\n- 첫 메모다.\n- 둘째 메모다.\n- 셋째 메모다.\n\n## 2. 뒤 이야기\n본문이다."))
    }

    @Test func aTopicWithManyNotesGetsGroupsInItsSection() async throws {
        let model = FakeModel { step, prompt in
            switch step {
            case .notes(let number, _):
                .success("## 장소 \(number)\n" + (1...20).map { "- 메모 \(number)-\($0)이다. [00:00:10]" }.joined(separator: "\n"))
            case .outline where FakeModel.isSplit(prompt): .success("1. 비용: 1-20\n2. 후보: 21-40")
            case .outline: .success("1. 장소: C1-1, C2-1")
            default: FakeModel.usual(step, prompt)
            }
        }
        let minutes = try await model.make(meeting).get()
        #expect(minutes.components(separatedBy: "\n## ").count == 2)
        #expect(model.steps.suffix(4) == [.outline, .outline, .writing(1, total: 1), .opening])
        let writing = try #require(model.asked.first { $0.step == .writing(1, total: 1) })
        #expect(writing.prompt.user.contains("[하위 묶음: 비용]\n- 메모 1-1이다."))
        #expect(writing.prompt.user.contains("[하위 묶음: 후보]\n- 메모 2-1이다."))
    }

    @Test func aSplitThatWasCutOffLeavesTheTopicOneGroup() async throws {
        let model = FakeModel { step, prompt in
            switch step {
            case .notes(let number, _):
                .success("## 장소 \(number)\n" + (1...20).map { "- 메모 \(number)-\($0)이다. [00:00:10]" }.joined(separator: "\n"))
            case .outline where FakeModel.isSplit(prompt): .failure(.model(.cutOff))
            case .outline: .success("1. 장소: C1-1, C2-1")
            default: FakeModel.usual(step, prompt)
            }
        }
        _ = try await model.make(meeting).get()
        #expect(model.steps.suffix(4) == [.outline, .outline, .writing(1, total: 1), .opening])
        #expect(!model.asked.contains { $0.prompt.user.contains("[하위 묶음") })
    }

    @Test func aTopicTooLongForOneAskIsWrittenInPartsUnderOneHeading() async throws {
        let model = FakeModel { step, prompt in
            switch step {
            case .notes(let number, _):
                .success("## 장소 \(number)\n" + (1...40).map { "- 메모 \(number)-\($0)이다. [00:00:10]" }.joined(separator: "\n"))
            case .outline where FakeModel.isSplit(prompt): .success("모르겠다")
            case .outline: .success("1. 장소: C1-1, C2-1")
            case .writing(let part, _): .success("## 1. 장소\n\(part)번 글이다.")
            default: FakeModel.usual(step, prompt)
            }
        }
        let minutes = try await model.make(meeting).get()
        #expect(minutes.hasSuffix("\n\n## 1. 장소\n1번 글이다.\n\n2번 글이다."))
    }

    @Test func stopsBetweenAsksWhenCancelled() async {
        let model = FakeModel { step, prompt in
            withUnsafeCurrentTask { $0?.cancel() }
            return FakeModel.usual(step, prompt)
        }
        let meeting = self.meeting
        let answer = await Task { await model.make(meeting) }.value
        #expect(answer == .failure(.network("")))
        #expect(model.asked.count == 1)
    }

    @Test func aMeetingWithNothingInItGetsOneLine() async {
        let quiet = FakeModel { step, prompt in
            if case .notes = step {
                return .success("NONE")
            }
            return FakeModel.usual(step, prompt)
        }
        #expect(await quiet.make(meeting) == .success("회의록으로 남길 내용이 없다."))
        #expect(quiet.asked.count == 2)

        let silent = FakeModel()
        let english = await silent.make(values("", language: "English"))
        #expect(english == .success("There was nothing in this meeting to write minutes about."))
        #expect(silent.asked.isEmpty)

        let japanese = FakeModel { _, _ in .success("記録する内容はありませんでした。") }
        #expect(await japanese.make(values("", language: "日本語")) == .success("記録する内容はありませんでした。"))
        #expect(japanese.asked.first?.prompt.user == "Write in 日本語.")
    }

    @Test func writesEnglishAndOtherLanguages() async throws {
        let model = FakeModel { step, prompt in
            step == .opening ? .success("## Overview\nMina and Joon met.") : FakeModel.usual(step, prompt)
        }
        let english = try await model.make(values(transcript(minutes: 40), language: "English")).get()
        #expect(english.hasPrefix("## About this meeting\nMina and Joon met.\n\n## 1. "))
        #expect(model.asked.allSatisfy { $0.prompt.user.hasSuffix("Write in English.") })

        let other = FakeModel { step, prompt in
            step == .opening ? .success("## この会議について\n春の行事の会議です。") : FakeModel.usual(step, prompt)
        }
        let japanese = try await other.make(values(transcript(minutes: 40), language: "日本語")).get()
        #expect(japanese.hasPrefix("## この会議について\n春の行事の会議です。\n\n## 1. "))
        #expect(other.asked.allSatisfy { $0.prompt.system.contains("in 日本語") })
    }

    @Test func aContextTooSmallForOnePieceIsTooLong() async {
        let model = FakeModel()
        #expect(await model.make(meeting, context: 2048) == .failure(.model(.tooLong)))
        // The user's own requests can't push the meeting out either.
        let extra = String(repeating: "짧게 써 줘. ", count: 3000)
        #expect(await model.make(meeting, extra: extra) == .failure(.model(.tooLong)))
        #expect(model.asked.isEmpty)
    }

    /// Three hours, one speaker who talks for 40 minutes, long notes, headings the outline forgets and a
    /// glossary without end.
    @Test(arguments: [8_192, 16_384], ["한국어", "English"])
    func everyPromptFitsTheContext(context: Int, language: String) async throws {
        let talk = String(repeating: "다음 행사는 작년보다 크게 열고 싶다는 말이 나왔어요. ", count: 600)
        let lines = transcript(minutes: 140, every: 10, text: "장소는 두 곳을 더 보고 다음 주까지 정하면 좋겠어요. 비용도 같이 봐요.")
        var long = values(lines + "\n[02:20:00] 민지: \(talk)", language: language)
        long[.terms] = (1...3000).map { "단어\($0)" }.joined(separator: ", ")
        long[.attendees] = (1...500).map { "손님\($0)" }.joined(separator: ", ")
        let model = FakeModel { step, prompt in
            switch step {
            case .notes(let number, _):
                let notes = (1...12).map { "- \($0)번 메모는 장소와 비용을 다음 주까지 다시 보자는 이야기다. [02:00:10]" }.joined(separator: "\n")
                return .success((1...5).map { "## 구간 \(number)의 \($0)번째 주제\n\(notes)" }.joined(separator: "\n\n"))
            case .outline where !FakeModel.isSplit(prompt):
                return .success("1. 모두 모은 것: C1-1, C2-1, C3-1, C4-1, C5-1, C6-1, C7-1, C8-1\n2. 다음 것: C1-2, C2-2")
            case .outline:
                return .success("1. 앞의 것: 1-30\n2. 뒤의 것: 31-60")
            case .writing:
                return .success(String(repeating: "장소와 비용을 다시 보기로 했다. ", count: 60))
            default:
                return FakeModel.usual(step, prompt)
            }
        }
        let minutes = try await model.make(long, extra: "할 일은 끝에 따로 모아 줘.", context: context).get()
        #expect(minutes.contains("## 1. 모두 모은 것\n"))
        #expect(model.asked.count > 20)
        for asked in model.asked {
            let size = LongSummary.tokens(asked.prompt.system) + LongSummary.tokens(asked.prompt.user) + asked.prompt.maxTokens
            #expect(size <= context, "\(String(describing: asked.step))")
        }
    }
}
