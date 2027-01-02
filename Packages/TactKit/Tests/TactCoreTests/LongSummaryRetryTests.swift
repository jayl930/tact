import Foundation
import Synchronization
import Testing
@testable import TactCore

/// 40 minutes, a line every half minute: Tact reads them in two parts.
private let meeting: [PluginValue: String] = [
    .timedTranscript: stride(from: 0, to: 40 * 60, by: 30).map { second in
        "[\(TranscriptRenderer.timestamp(Double(second)))] 민지: 일정은 다음 주에 다시 이야기해요."
    }
    .joined(separator: "\n"),
    .title: "봄 행사 준비", .language: "한국어",
]

/// A model that keeps to the format, but for the answers a test gives in its place.
private final class MoodyModel: Sendable {
    /// What it answers to a step that it was asked for `times` times before; nil for the usual.
    typealias Mood = @Sendable (_ step: SummaryStep, _ times: Int) -> Result<String, PluginFailure>?

    private struct Asked: Sendable {
        var step: SummaryStep
        var prompt: ModelPrompt
    }

    private struct State: Sendable {
        var step = SummaryStep.opening
        var asked: [Asked] = []
    }

    private let state = Mutex(State())
    private let mood: Mood

    init(_ mood: @escaping Mood) {
        self.mood = mood
    }

    var prompts: [ModelPrompt] { state.withLock { $0.asked.map(\.prompt) } }

    func prompts(for step: SummaryStep) -> [ModelPrompt] {
        state.withLock { state in state.asked.filter { $0.step == step }.map(\.prompt) }
    }

    func make(context: Int = 16_384) async -> Result<String, PluginFailure> {
        await LongSummary.make(meeting, extra: "", context: context, progress: { step in
            self.state.withLock { $0.step = step ?? .opening }
        }, ask: { prompt in
            let (step, times) = self.state.withLock { state -> (SummaryStep, Int) in
                let step = state.step
                let times = state.asked.filter { $0.step == step }.count
                state.asked.append(Asked(step: step, prompt: prompt))
                return (step, times)
            }
            return self.mood(step, times) ?? Self.usual(step)
        })
    }

    private static func usual(_ step: SummaryStep) -> Result<String, PluginFailure> {
        switch step {
        case .notes(let number, _): .success("## 주제 \(number)\n- 첫 메모다. [00:00:10]\n- 둘째 메모다. [00:01:10]")
        case .outline: .success("1. 앞 이야기: C1-1\n2. 뒤 이야기: C2-1")
        case .writing: .success("본문이다.")
        case .opening: .success("## 이 회의는\n두 사람이 만났다.")
        case .waiting: .failure(.notFound)
        }
    }
}

/// One bad answer doesn't throw away a summary whose other parts are done.
@Suite struct LongSummaryRetryTests {
    @Test(arguments: [PluginFailure.model(.cutOff), .noSummary("")])
    func anOpeningThatIsNoUseIsAskedForAgainWithMoreRoom(_ failure: PluginFailure) async throws {
        let model = MoodyModel { step, times in step == .opening && times == 0 ? .failure(failure) : nil }
        let minutes = try await model.make().get()
        #expect(minutes == "## 이 회의는\n두 사람이 만났다.\n\n## 1. 앞 이야기\n본문이다.\n\n## 2. 뒤 이야기\n본문이다.")
        #expect(model.prompts(for: .opening).map(\.maxTokens) == [1200, 2400])
    }

    @Test(arguments: [.failure(.model(.cutOff)), .failure(.noSummary("")), .success("## 이 회의는")] as [Result<String, PluginFailure>])
    func theMinutesStandWithoutAnOpening(_ answer: Result<String, PluginFailure>) async throws {
        let model = MoodyModel { step, _ in step == .opening ? answer : nil }
        #expect(try await model.make().get() == "## 1. 앞 이야기\n본문이다.\n\n## 2. 뒤 이야기\n본문이다.")
        #expect(model.prompts(for: .opening).count == 2)
    }

    /// Long sections, which are shortened for the opening: the second time there is less room for them.
    @Test(arguments: [8_192, 16_384]) func theSecondAskForTheOpeningFitsToo(context: Int) async throws {
        let long = String(repeating: "장소와 비용을 다시 보기로 했다. ", count: 600)
        let model = MoodyModel { step, _ in
            switch step {
            case .writing: .success(long)
            case .opening: .failure(.model(.cutOff))
            default: nil
            }
        }
        _ = try await model.make(context: context).get()
        let limits = model.prompts(for: .opening).map(\.maxTokens)
        #expect(limits.count == 2)
        #expect((limits.last ?? 0) > 1200)
        for prompt in model.prompts {
            #expect(LongSummary.tokens(prompt.system) + LongSummary.tokens(prompt.user) + prompt.maxTokens <= context)
        }
    }

    @Test func notesThatAreNoUseAreAskedForAgain() async throws {
        let failure = PluginFailure.noSummary("")
        let model = MoodyModel { step, times in step == .notes(1, total: 2) && times == 0 ? .failure(failure) : nil }
        #expect(try await model.make().get().contains("## 1. 앞 이야기\n"))
        let asked = model.prompts(for: .notes(1, total: 2))
        #expect(asked.count == 2)
        // Another question: the same one would only bring back the answer Tact remembers.
        #expect(asked.first != asked.last)

        let hopeless = MoodyModel { step, _ in step == .notes(1, total: 2) ? .failure(failure) : nil }
        #expect(await hopeless.make() == .failure(failure))
        #expect(hopeless.prompts.count == 2)
    }

    /// The same question would end the same way: a part with more to note than an answer holds is read in halves.
    @Test(arguments: [PluginFailure.model(.cutOff), .model(.tooLong)])
    func notesThatDontFitAreTakenFromHalves(_ failure: PluginFailure) async throws {
        let model = MoodyModel { step, _ in step == .notes(1, total: 2) ? .failure(failure) : nil }
        let minutes = try await model.make().get()
        #expect(model.prompts(for: .notes(1, total: 2)).count == 1)
        let first = try #require(model.prompts(for: .notes(1, total: 3)).first).user
        #expect(first.contains("[00:00:00]") && first.contains("[00:09:30]") && !first.contains("[00:10:00]"))
        let second = try #require(model.prompts(for: .notes(2, total: 3)).first).user
        #expect(second.contains("[00:10:00]") && second.contains("[00:19:30]") && !second.contains("[00:20:00]"))
        #expect(second.contains("\"주제 1\""))
        let third = try #require(model.prompts(for: .notes(3, total: 3)).first).user
        #expect(third.contains("[00:20:00]") && third.contains("[00:39:30]"))
        // Each part counts its own headings, so the notes of all three are there.
        #expect(minutes.contains("## 1. 앞 이야기\n") && minutes.contains("## 2. 뒤 이야기\n") && minutes.contains("## 3. 주제 3\n"))
    }

    @Test func aSecondAnswerThatDoesntFitIsTakenFromHalvesToo() async throws {
        let model = MoodyModel { step, times in
            step == .notes(1, total: 2) ? (times == 0 ? .success("알겠습니다.") : .failure(.model(.cutOff))) : nil
        }
        _ = try await model.make().get()
        #expect(model.prompts(for: .notes(1, total: 2)).count == 2)
        #expect(model.prompts(for: .notes(1, total: 3)).count == 1)
    }

    /// A model that writes on without end does so for a few lines too.
    @Test func notesThatNeverFitEndIt() async {
        let model = MoodyModel { step, _ in
            guard case .notes = step else {
                return nil
            }
            return .failure(.model(.cutOff))
        }
        #expect(await model.make() == .failure(.model(.cutOff)))
        // 20 minutes, 10 and 5: a part of about 300 tokens isn't cut any more.
        #expect(model.prompts.count == 3)
    }

    @Test(arguments: [PluginFailure.model(.cutOff), .noSummary("")])
    func anOutlineThatIsNoUseLeavesEveryHeadingItsSection(_ failure: PluginFailure) async throws {
        let model = MoodyModel { step, _ in step == .outline ? .failure(failure) : nil }
        let minutes = try await model.make().get()
        #expect(minutes.contains("## 1. 주제 1\n") && minutes.contains("## 2. 주제 2\n"))
    }

    @Test func aSplitWithoutAnAnswerLeavesTheTopicOneGroup() async throws {
        let model = MoodyModel { step, times in
            switch step {
            case .notes(let number, _): .success("## 장소 \(number)\n" + Self.notes(number))
            case .outline where times == 0: .success("1. 장소: C1-1, C2-1")
            case .outline: .failure(.noSummary(""))
            default: nil
            }
        }
        #expect(try await model.make().get().hasSuffix("## 1. 장소\n본문이다."))
        #expect(model.prompts(for: .outline).count == 2)
        #expect(!model.prompts.contains { $0.user.contains("[하위 묶음") })
    }

    @Test(arguments: [.success("## 1. 앞 이야기"), .failure(.noSummary(""))] as [Result<String, PluginFailure>])
    func aSectionWithNothingInItIsAskedForAgain(_ answer: Result<String, PluginFailure>) async throws {
        let model = MoodyModel { step, times in step == .writing(1, total: 2) && times == 0 ? answer : nil }
        #expect(try await model.make().get().contains("## 1. 앞 이야기\n본문이다.\n\n## 2. 뒤 이야기\n본문이다."))

        let hopeless = MoodyModel { step, _ in step == .writing(1, total: 2) ? answer : nil }
        #expect(try await hopeless.make().get().contains("## 1. 앞 이야기\n- 첫 메모다.\n- 둘째 메모다.\n\n## 2. 뒤 이야기\n본문이다."))
        #expect(hopeless.prompts(for: .writing(1, total: 2)).count == 2)
    }

    @Test func notesThatStandInForASectionKeepTheirGroups() async throws {
        let model = MoodyModel { step, times in
            switch step {
            case .notes(let number, _): .success("## 장소 \(number)\n" + Self.notes(number))
            case .outline: .success(times == 0 ? "1. 장소: C1-1, C2-1" : "1. 비용: 1-20\n2. 후보: 21-40")
            case .writing: .failure(.noSummary(""))
            default: nil
            }
        }
        let minutes = try await model.make().get()
        #expect(minutes.contains("## 1. 장소\n**비용**\n- 메모 1-1이다.\n- 메모 1-2이다.\n"))
        #expect(minutes.contains("- 메모 1-20이다.\n\n**후보**\n- 메모 2-1이다.\n"))
    }

    /// Ollama quit, or the summary was cancelled: the second ask is no different from the first.
    @Test(arguments: [SummaryStep.notes(1, total: 2), .writing(1, total: 2), .opening])
    func aRealFailureOfTheSecondAskEndsIt(_ failed: SummaryStep) async {
        let model = MoodyModel { step, times in
            step == failed ? .failure(times == 0 ? .noSummary("") : .model(.ollamaNotRunning)) : nil
        }
        #expect(await model.make() == .failure(.model(.ollamaNotRunning)))
    }

    /// 20 notes of one part.
    private static func notes(_ part: Int) -> String {
        (1...20).map { "- 메모 \(part)-\($0)이다. [00:00:10]" }.joined(separator: "\n")
    }
}
