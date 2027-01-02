import Foundation
import Testing
@testable import TactEngineKit

/// The other side heard through the speakers, with what someone in the room says right after it, over it or about it.
@Suite struct EchoAlignmentTests {
    /// A line said at an even pace: `pace` is how long a letter takes, in seconds.
    private func said(_ text: String, at start: Double, pace: Double = 0.16) -> Utterance {
        var starts: [Double] = []
        var time = start
        for word in text.split(separator: " ") {
            starts.append(time)
            let letters = Double(EchoFilter.letters(String(word)).count)
            time += pace * letters + 0.04
        }
        return Utterance(start: start, end: time, text: text, wordStarts: starts)
    }

    /// What the mic makes of a line, a moment later. `wrong`: words by their place that come out as another, or
    /// with "" not at all.
    private func heard(_ line: Utterance, later delay: Double = 0.08, wrong: [Int: String] = [:]) -> Utterance {
        let starts: [Double] = line.wordStarts ?? []
        var texts: [String] = []
        var times: [Double] = []
        for (index, word) in line.text.split(separator: " ").enumerated() {
            let text: String = wrong[index] ?? String(word)
            if !text.isEmpty {
                texts.append(text)
                times.append(starts[index] + delay)
            }
        }
        let text: String = texts.joined(separator: " ")
        return Utterance(start: line.start + delay, end: line.end + delay, text: text, wordStarts: times)
    }

    /// Without a pause in between they are one line.
    private func joined(_ lines: [Utterance]) -> Utterance {
        let start: Double = lines.first?.start ?? 0
        let end: Double = lines.last?.end ?? 0
        let texts: [String] = lines.map(\.text)
        var starts: [Double] = []
        for line in lines {
            let own: [Double] = line.wordStarts ?? []
            starts += own
        }
        return Utterance(start: start, end: end, text: texts.joined(separator: " "), wordStarts: starts)
    }

    private func left(of line: Utterance, over system: [Utterance]) -> [String] {
        EchoFilter.dropEchoes(mic: [line], system: system).map(\.text)
    }

    private var remote: Utterance { said("다음 주 화요일까지 파출소에 보고서를 보내 드리겠습니다", at: 10) }

    // MARK: Right after it

    @Test(arguments: [0.1, 0.2, 0.3, 0.5])
    func anAnswerRightAfterTheEchoStays(gap: Double) {
        let remotes: [String] = [
            "이번 주 배포는 목요일 오전에 하고 문제가 있으면 금요일에 다시 확인하겠습니다", "시안 링크 다시 공유해 주세요",
            "혹시 자료 화면 보이시나요", "그 일정은 저희가 내부에서 한번 더 검토해 볼게요",
        ]
        let answers: [String] = ["네", "네 알겠습니다", "저는 반대합니다", "아니요 그건 좀 어려울 것 같아요", "그럼 제가 회의실을 잡아 둘게요"]
        for text in remotes {
            let remote = said(text, at: 10)
            for answer in answers {
                let line = joined([heard(remote), said(answer, at: remote.end + gap)])
                #expect(left(of: line, over: [remote]) == [answer])
            }
        }
    }

    @Test(arguments: [0.1, 0.2, 0.3, 0.5])
    func anEnglishAnswerRightAfterTheEchoStays(gap: Double) {
        let remotes: [String] = ["please share the design link with everyone again", "the budget has not changed much since last week"]
        let answers: [String] = ["yes", "sounds good to me", "wait that is not decided yet"]
        for text in remotes {
            let remote = said(text, at: 10, pace: 0.06)
            for answer in answers {
                let line = joined([heard(remote), said(answer, at: remote.end + gap, pace: 0.06)])
                #expect(left(of: line, over: [remote]) == [answer])
            }
        }
    }

    @Test func theAnswerKeepsItsTimes() {
        let answer = said("네 알겠습니다", at: remote.end + 0.15)
        #expect(EchoFilter.dropEchoes(mic: [joined([heard(remote), answer])], system: [remote]) == [answer])
    }

    @Test func anEchoOfTwoLinesGoesWhole() {
        let next = said("그 일정은 저희가 내부에서 한번 더 검토해 볼게요", at: remote.end + 0.3)
        let answer = said("네 좋습니다", at: next.end + 0.15)
        #expect(left(of: joined([heard(remote), heard(next), answer]), over: [remote, next]) == ["네 좋습니다"])
    }

    // MARK: Over it

    @Test func wordsSaidOverTheEchoStayAndItsOwnGo() {
        let echo = heard(remote)
        let mine = said("잠깐만요 그건 아직 안 정했어요", at: 11.5)
        let words: [Substring] = Array(echo.text.split(separator: " ").prefix(4))
        let echoStarts: [Double] = echo.wordStarts ?? []
        let mineStarts: [Double] = mine.wordStarts ?? []
        let starts: [Double] = Array(echoStarts.prefix(4)) + mineStarts
        let text: String = words.joined(separator: " ") + " " + mine.text
        // The mic has four of their words, then the nearer voice. They stop first.
        let line = Utterance(start: echo.start, end: mine.end, text: text, wordStarts: starts)
        #expect(EchoFilter.dropEchoes(mic: [line], system: [remote]) == [mine])
    }

    @Test func anotherSentenceAtTheSameTimeStaysWhole() {
        let mine = said("그 일정은 저희가 내부에서 한번 더 검토해 볼게요", at: 10.5)
        #expect(EchoFilter.dropEchoes(mic: [mine], system: [remote]) == [mine])
    }

    // MARK: Heard wrong

    private static let wrongWords: [[Int: String]] = [
        // A part of a word, a word, the last one and the first.
        [3: "탈출소에"], [3: "탈춤보다"], [6: "그리웠습니다"], [0: "담"],
        // Left out, also with another one wrong.
        [1: ""], [0: "담", 5: ""],
    ]

    @Test(arguments: wrongWords)
    func anEchoWithWrongWordsGoesWhole(wrong: [Int: String]) {
        #expect(left(of: heard(remote, wrong: wrong), over: [remote]).isEmpty)
    }

    @Test func theSpacesCanBeInOtherPlaces() {
        let echo = Utterance(start: 10.08, end: remote.end + 0.08, text: "다음주 화요일까지 파출소에 보고서를 보내드리겠습니다",
                             wordStarts: [10.08, 10.64, 11.48, 12.16, 12.84])
        #expect(left(of: echo, over: [remote]).isEmpty)
    }

    /// Wireless speakers take a while, and a screen across the room even longer.
    @Test(arguments: [0.02, 0.3, 0.55, 1.2, 1.8])
    func anEchoGoesHoweverLateTheSpeakersAre(delay: Double) {
        #expect(left(of: heard(remote, later: delay), over: [remote]).isEmpty)
    }

    // MARK: Said back

    /// "화요일까지요?" has the letters of an echo, but not its time: nobody says it back before they heard it.
    @Test(arguments: ["다음 주 화요일까지요", "화요일까지 보내 드릴게요", "화요일까지 파출소에 보고서를"])
    func theirWordsSaidBackToThemStay(answer: String) {
        let gaps: [Double] = [0.3, 0.6, 1]
        for gap in gaps {
            let line = said(answer, at: remote.end + gap)
            #expect(left(of: line, over: [remote]) == [answer])
            #expect(left(of: joined([heard(remote), line]), over: [remote]) == [answer])
        }
    }

    // MARK: Without word times

    @Test func aLineWithoutWordTimesIsJudgedAsAWhole() {
        var untimed = remote
        untimed.wordStarts = nil
        var echo = heard(remote)
        #expect(left(of: echo, over: [untimed]).isEmpty)
        echo.wordStarts = nil
        #expect(left(of: echo, over: [remote]).isEmpty)
        let mine = Utterance(start: 10.5, end: 12, text: "저는 반대합니다")
        #expect(EchoFilter.dropEchoes(mic: [mine], system: [remote]) == [mine])
    }
}
