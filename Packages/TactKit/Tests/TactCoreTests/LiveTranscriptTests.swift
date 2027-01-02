import Foundation
import Observation
import os
import Synchronization
import Testing
import TactEngineKit
@testable import TactCore

private final class FakeLiveEngine: LiveEngine {
    struct Session {
        var job: LiveJob
        var onEvent: @Sendable (LiveEvent) -> Void
        var ended = false
    }

    private let state = Mutex<[Session]>([])
    var sessions: [Session] { state.withLock { $0 } }

    func start(_ job: LiveJob, onEvent: @escaping @Sendable (LiveEvent) -> Void) {
        state.withLock { $0.append(Session(job: job, onEvent: onEvent)) }
    }
    func send(_ audio: LiveAudio, done: @escaping @Sendable () -> Void) { done() }
    func flush(_ track: TrackKind) {}
    func end() {
        state.withLock { sessions in
            if let last = sessions.indices.last {
                sessions[last].ended = true
            }
        }
    }
}

@MainActor
@Suite struct LiveTranscriptTests {
    private let engine = FakeLiveEngine()
    private let job = LiveJob(language: "ko", modelDirectory: "/m")

    private func line(_ track: TrackKind, _ start: Double, _ end: Double, _ text: String) -> LiveLine {
        LiveLine(track: track, start: start, end: end, text: text)
    }

    /// Events reach the transcript through a task of its own.
    private func until(_ condition: () -> Bool) async {
        for _ in 0..<500 where !condition() {
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(condition())
    }

    @Test func linesComeInAndAreGoneWithTheRecording() async {
        let live = LiveTranscript(engine: engine)
        #expect(live.state == .off)
        live.begin(job, mode: .hybrid)
        #expect(live.state == .starting)
        #expect(engine.sessions.first?.job.language == "ko")
        let tell = engine.sessions[0].onEvent
        tell(.ready)
        tell(.speaking(.system, true))
        await until { live.speaking == [.system] }
        #expect(live.state == .listening)
        tell(.speaking(.system, false))
        tell(.line(line(.system, 1, 3, "안녕하세요")))
        await until { live.lines.count == 1 }
        #expect(live.speaking.isEmpty)
        live.end()
        #expect(live.state == .off)
        #expect(live.lines.isEmpty)
        #expect(engine.sessions[0].ended)
        // A late line of the last recording doesn't show in the next.
        live.begin(job, mode: .hybrid)
        tell(.line(line(.system, 4, 5, "늦은 말")))
        try? await Task.sleep(for: .milliseconds(30))
        #expect(live.lines.isEmpty)
    }

    @Test func aPauseKeepsTheTextAndTheSession() async {
        let live = LiveTranscript(engine: engine)
        // Without live text a pause means nothing, now and for the next recording.
        live.pause()
        #expect(live.state == .off)
        live.begin(job, mode: .hybrid)
        #expect(live.state == .starting)
        engine.sessions[0].onEvent(.ready)
        engine.sessions[0].onEvent(.line(line(.mic, 0, 1, "네")))
        await until { live.lines.count == 1 }
        live.pause()
        #expect(live.state == .paused)
        live.resume()
        #expect(live.state == .listening)
        #expect(live.lines.count == 1)
        #expect(engine.sessions.count == 1)
    }

    @Test func twoCrashesWithoutALineEndIt() async {
        let live = LiveTranscript(engine: engine)
        live.begin(job, mode: .hybrid)
        engine.sessions[0].onEvent(.line(line(.mic, 0, 1, "첫 줄")))
        engine.sessions[0].onEvent(.crashed)
        await until { engine.sessions.count == 2 }
        #expect(live.lines.count == 1)
        #expect(live.state == .starting)
        #expect(engine.sessions[1].job.id != engine.sessions[0].job.id)
        // The model loads, and that is all.
        engine.sessions[1].onEvent(.ready)
        engine.sessions[1].onEvent(.crashed)
        await until { live.state == .unavailable }
        #expect(engine.sessions.count == 2)
        // Cooling down doesn't bring it back; the next recording does.
        live.setTooWarm(true)
        live.setTooWarm(false)
        #expect(engine.sessions.count == 2)
        #expect(live.state == .unavailable)
        live.begin(job, mode: .hybrid)
        #expect(engine.sessions.count == 3)
        #expect(live.state == .starting)
    }

    @Test(arguments: [LiveEvent.crashed, .failed("x")])
    func itGoesOnAfterAnyFailureWithLinesInBetween(failure: LiveEvent) async {
        let live = LiveTranscript(engine: engine)
        live.begin(job, mode: .hybrid)
        for count in 1...4 {
            engine.sessions[count - 1].onEvent(.line(line(.mic, Double(count) * 10, Double(count) * 10 + 1, "말")))
            engine.sessions[count - 1].onEvent(failure)
            await until { engine.sessions.count == count + 1 }
            #expect(live.lines.count == count)
            #expect(live.state == .starting)
        }
        engine.sessions[4].onEvent(failure)
        await until { live.state == .unavailable }
        #expect(live.lines.count == 4)
    }

    @Test func aCrashIsExplainedWhileLiveTextCanBeWhy() async {
        let time = Mutex(Date(timeIntervalSince1970: 0))
        let live = LiveTranscript(engine: engine) { time.withLock { $0 } }
        func crash() async {
            let count = engine.sessions.count
            engine.sessions[count - 1].onEvent(.crashed)
            await until { engine.sessions.count == count + 1 || live.state == .unavailable }
        }
        #expect(!live.explainsCrash)
        live.begin(job, mode: .hybrid)
        // Asked before it heard of the crash, and after.
        #expect(live.explainsCrash)
        await crash()
        #expect(live.explainsCrash)
        // It works again, so the next one is the transcription's too.
        engine.sessions[1].onEvent(.line(line(.mic, 0, 1, "네")))
        await until { live.lines.count == 1 }
        time.withLock { $0 += 10 }
        #expect(!live.explainsCrash)
        await crash()
        #expect(!live.explainsCrash)
        // This time it doesn't.
        time.withLock { $0 += 10 }
        #expect(live.explainsCrash)
        await crash()
        #expect(live.state == .unavailable)
        #expect(live.explainsCrash)
        time.withLock { $0 += 10 }
        #expect(!live.explainsCrash)
        live.end()
        #expect(!live.explainsCrash)
    }

    @Test func onlyWhatLooksDifferentIsAnnounced() async {
        let live = LiveTranscript(engine: engine, patience: 60)
        live.begin(job, mode: .hybrid)
        let tell = engine.sessions[0].onEvent
        let told = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking {
            _ = live.lines
            _ = live.names
            _ = live.knowsSides
        } onChange: {
            told.withLock { $0 = true }
        }
        // The other side talks, and what the mic heard meanwhile waits for it.
        tell(.coming(start: 9.8, end: nil))
        tell(.line(echo))
        tell(.ready)
        await until { live.state == .listening }
        #expect(!told.withLock { $0 })
        tell(.line(remote))
        await until { told.withLock { $0 } }
        #expect(live.lines.count == 1)
    }

    @Test func itRestsWhileTheMacIsTooWarm() {
        let live = LiveTranscript(engine: engine)
        live.setTooWarm(true)
        live.begin(job, mode: .hybrid)
        #expect(live.state == .tooWarm)
        #expect(engine.sessions.isEmpty)
        live.setTooWarm(false)
        #expect(live.state == .starting)
        #expect(engine.sessions.count == 1)
        live.setTooWarm(true)
        #expect(engine.sessions[0].ended)
        #expect(live.state == .tooWarm)
        live.end()
        live.setTooWarm(false)
        #expect(engine.sessions.count == 1)
        #expect(live.state == .off)
    }

    @Test func aRestKeepsTheLinesAndEndsTheSession() async {
        let live = LiveTranscript(engine: engine)
        #expect(!live.hasBegun)
        live.begin(job, mode: .auto)
        #expect(live.hasBegun)
        #expect(!live.knowsSides)
        engine.sessions[0].onEvent(.line(line(.system, 0, 1, "첫 줄")))
        await until { live.lines.count == 1 }
        #expect(live.knowsSides)
        live.setResting(true)
        #expect(live.state == .off)
        #expect(engine.sessions[0].ended)
        #expect(live.lines.count == 1)
        // Cooling down doesn't wake it.
        live.setTooWarm(true)
        live.setTooWarm(false)
        #expect(engine.sessions.count == 1)
        live.setResting(false)
        #expect(live.state == .starting)
        #expect(engine.sessions.count == 2)
        #expect(live.lines.count == 1)
        // The next recording begins awake and empty.
        live.setResting(true)
        live.begin(job, mode: .auto)
        #expect(live.state == .starting)
        #expect(live.lines.isEmpty)
        #expect(!live.knowsSides)
    }

    /// The model was changed meanwhile, and the one of then may be deleted.
    @Test func afterARestItGoesOnWithTheModelOfNow() async {
        let live = LiveTranscript(engine: engine)
        let other = LiveJob(language: "ko", modelDirectory: "/other")
        // Nothing to go on with.
        live.goOn(with: other)
        #expect(engine.sessions.isEmpty)
        live.begin(job, mode: .auto)
        engine.sessions[0].onEvent(.line(line(.system, 0, 1, "첫 줄")))
        await until { live.lines.count == 1 }
        live.setResting(true)
        live.goOn(with: other)
        #expect(live.state == .starting)
        #expect(engine.sessions.map(\.job.modelDirectory) == ["/m", "/other"])
        #expect(live.lines.count == 1)
        // Also when it begins again after a failure.
        engine.sessions[1].onEvent(.crashed)
        await until { engine.sessions.count == 3 }
        #expect(engine.sessions[2].job.modelDirectory == "/other")
    }

    @Test func linesStandInTheOrderTheyWereSaid() {
        var lines = LiveLines()
        lines.add(line(.mic, 5, 6, "둘째"))
        lines.add(line(.system, 1, 9, "길게 이어진 첫째 이야기"))
        lines.add(line(.mic, 20, 21, "셋째"))
        #expect(lines.lines.map(\.start) == [1, 5, 20])
    }

    @Test func whatTheMicHeardFromTheSpeakersIsLeftOutWhicheverComesFirst() {
        let remote = line(.system, 10, 14, "다음 주 화요일까지 보고서를 보내 드리겠습니다")
        let echo = line(.mic, 10.2, 14.2, "다음 주 화요일까지 보고서를 보내드리겠습니다")
        let answer = line(.mic, 15, 17, "네 그렇게 해 주시면 감사하겠습니다")
        for order in [[remote, echo, answer], [echo, answer, remote], [answer, echo, remote]] {
            var lines = LiveLines()
            order.forEach { lines.add($0) }
            #expect(lines.lines.map(\.id) == [remote.id, answer.id])
        }
    }

    @Test func aMicLineKeepsWhatTheRoomSaidAfterTheEcho() {
        var lines = LiveLines()
        var mixed = line(.mic, 10, 16, "보고서를 보내 드리겠습니다 저희는 내일 확인할게요")
        mixed.wordStarts = [10, 11, 11.5, 13, 14, 15]
        lines.add(mixed)
        #expect(lines.lines.first?.text == mixed.text)
        lines.add(promise)
        let mic = lines.lines.first { $0.track == .mic }
        #expect(mic?.id == mixed.id)
        #expect(mic?.text == "저희는 내일 확인할게요")
        #expect(mic?.start == 13)
    }

    /// Hardly a pause after the other side's last word.
    @Test func anAnswerRightAfterTheEchoStaysWhicheverComesFirst() {
        var mixed = line(.mic, 9.9, 13.4, "보고서를 보내 드리겠습니다 네 알겠습니다")
        mixed.wordStarts = [9.9, 11, 11.5, 12.6, 12.78]
        for order in [[mixed, promise], [promise, mixed]] {
            var lines = LiveLines()
            order.forEach { lines.add($0) }
            #expect(lines.lines.map(\.text) == [promise.text, "네 알겠습니다"])
        }
    }

    private var promise: LiveLine {
        LiveLine(track: .system, start: 9.8, end: 12.5, text: "보고서를 보내 드리겠습니다", wordStarts: [9.8, 10.9, 11.4])
    }

    // MARK: The other side heard through the speakers

    private var remote: LiveLine { line(.system, 10, 14, "다음 주 화요일까지 파출소에 보고서를 보내 드리겠습니다") }
    /// The same sound, with a word the mic heard wrong.
    private var echo: LiveLine { line(.mic, 10.1, 14.1, "다음 주 화요일까지 탈출소에 보고서를 보내드리겠습니다") }

    @Test func anEchoThatIsTranscribedFirstIsNeverShown() {
        // The other side is over already, or its last batch of sound is still on its way.
        for end in [14.2, nil] {
            var lines = LiveLines()
            let (remote, echo) = (remote, echo)
            lines.expect(from: 9.8, to: nil)
            lines.expect(from: 9.8, to: end)
            lines.add(echo)
            #expect(lines.isWaiting(echo.id))
            #expect(lines.lines.isEmpty)
            lines.expect(from: 9.8, to: 14.2)
            #expect(lines.lines.isEmpty)
            lines.add(remote)
            #expect(lines.lines.map(\.id) == [remote.id])
            #expect(!lines.isWaiting(echo.id))
        }
    }

    @Test func anEchoThatIsTranscribedLastIsNeverShown() {
        var lines = LiveLines()
        let (remote, echo) = (remote, echo)
        lines.expect(from: 9.8, to: 14.2)
        lines.add(remote)
        // The other side goes on.
        lines.expect(from: 14.7, to: nil)
        lines.add(echo)
        #expect(!lines.isWaiting(echo.id))
        #expect(lines.lines.map(\.id) == [remote.id])
    }

    @Test func nothingWaitsWhileTheOtherSideIsSilent() {
        var lines = LiveLines()
        lines.add(line(.mic, 1, 3, "아직 아무도 말하지 않았어요"))
        #expect(lines.lines.count == 1)
        // Right after the other side, whose line is still to come, and right before it goes on.
        lines.expect(from: 4, to: 8)
        lines.expect(from: 9.6, to: nil)
        lines.add(line(.mic, 7.6, 10, "네 그렇게 하시죠"))
        #expect(lines.lines.count == 2)
        // A noise became no line.
        lines.expect(from: 9.6, to: 12)
        lines.expect(from: 20, to: nil)
        lines.expect(from: 20, to: 20)
        lines.add(line(.mic, 20, 22, "이제 시작할까요"))
        #expect(lines.lines.count == 3)
    }

    @Test func aLineShowsAtOnceWhenTheOtherSideBecomesNone() {
        var lines = LiveLines()
        lines.expect(from: 10, to: 14)
        lines.add(line(.mic, 10, 13, "저는 반대합니다"))
        #expect(lines.lines.isEmpty)
        lines.expect(from: 10, to: 10)
        #expect(lines.lines.count == 1)
    }

    @Test func soundThatBrokeOffHoldsNothingUpForLong() {
        var lines = LiveLines()
        lines.expect(from: 10, to: nil)
        lines.add(line(.mic, 21, 24, "소리가 안 들려요"))
        #expect(lines.lines.isEmpty)
        lines.add(line(.mic, 24, 26, "제 말 들리세요"))
        #expect(lines.lines.count == 1)
    }

    @Test func bothShowWhenTheySayDifferentThingsAtOnce() {
        var lines = LiveLines()
        let remote = remote
        let mine = line(.mic, 9.5, 13, "잠깐만요 그건 제가 먼저 말씀드릴게요")
        let short = line(.mic, 13.3, 13.9, "네")
        lines.expect(from: 9.8, to: nil)
        lines.add(mine)
        lines.add(short)
        #expect(lines.lines.isEmpty)
        lines.add(remote)
        #expect(lines.lines.map(\.id) == [mine.id, remote.id, short.id])
    }

    @Test func aWaitingLineComesWithWhoSaidItAndWithoutTheEchoInIt() {
        var lines = LiveLines()
        let speaker = LiveSpeaker(session: UUID(), track: .mic, index: 0)
        var mixed = line(.mic, 10, 16, "보고서를 보내 드리겠습니다 저희는 내일 확인할게요")
        mixed.wordStarts = [10, 11, 11.5, 13, 14, 15]
        lines.expect(from: 9.8, to: 12.7)
        lines.add(mixed)
        lines.tell(speaker, line: mixed.id)
        #expect(lines.lines.isEmpty)
        lines.add(promise)
        #expect(lines.lines.last?.text == "저희는 내일 확인할게요")
        #expect(lines.lines.last?.speaker == speaker)
    }

    @Test func aLineWaitsOnlySoLongForTheOtherSide() async {
        let live = LiveTranscript(engine: engine, patience: 0.2)
        live.begin(job, mode: .online)
        let tell = engine.sessions[0].onEvent
        let (remote, echo) = (remote, echo)
        let told = ContinuousClock.now
        tell(.coming(start: 9.8, end: nil))
        tell(.line(echo))
        await until { live.lines.map(\.id) == [echo.id] }
        #expect(ContinuousClock.now - told >= .milliseconds(200))
        // Late, the other side's line still takes the place of its echo.
        tell(.line(remote))
        await until { live.lines.map(\.id) == [remote.id] }
    }

    @Test func aWaitingLineIsKeptWhenTheTextStops() async {
        // Captions are switched off, the Mac is too warm, or the helper went away.
        let stops: [(LiveTranscript, (LiveEvent) -> Void) -> Void] = [
            { live, _ in live.setResting(true) },
            { live, _ in live.setTooWarm(true) },
            { _, tell in tell(.crashed) },
            { _, tell in tell(.failed("x")) }
        ]
        for stop in stops {
            let live = LiveTranscript(engine: engine, patience: 60)
            live.begin(job, mode: .online)
            guard let tell = engine.sessions.last?.onEvent else {
                return
            }
            tell(.coming(start: 9.8, end: nil))
            tell(.line(echo))
            tell(.ready)
            await until { live.state == .listening }
            #expect(live.lines.isEmpty)
            stop(live, tell)
            await until { live.lines.count == 1 }
            live.end()
            #expect(live.lines.isEmpty)
        }
    }

    @Test func aPauseLeavesAWaitingLineItsTime() async {
        let live = LiveTranscript(engine: engine, patience: 0.2)
        live.begin(job, mode: .online)
        let tell = engine.sessions[0].onEvent
        let told = ContinuousClock.now
        tell(.coming(start: 9.8, end: nil))
        tell(.line(echo))
        tell(.ready)
        // The line is in by now, and waits.
        await until { live.state == .listening }
        live.pause()
        await until { live.lines.count == 1 }
        #expect(ContinuousClock.now - told >= .milliseconds(200))
    }

    @Test func whoSpeaksComesInWithItsSession() async {
        let minsu = Person(name: "김민수", colorIndex: 0)
        let live = LiveTranscript(engine: engine, person: { $0 == minsu.id ? minsu : nil })
        live.begin(job, mode: .online)
        let first = LiveSpeaker(session: engine.sessions[0].job.id, track: .system, index: 0)
        let said = line(.system, 0, 1, "첫 줄")
        engine.sessions[0].onEvent(.line(said))
        engine.sessions[0].onEvent(.speaker(first, line: said.id))
        await until { live.names.label(of: live.lines.first ?? said) == .number(1) }
        engine.sessions[0].onEvent(.person(minsu.id, first))
        await until { live.names.label(of: live.lines.first ?? said) == .named("김민수") }
        engine.sessions[0].onEvent(.crashed)
        await until { engine.sessions.count == 2 }
        // Nobody of the last session is taken for this one's first voice, nor is their number.
        let second = LiveSpeaker(session: engine.sessions[1].job.id, track: .system, index: 0)
        engine.sessions[1].onEvent(.line(LiveLine(track: .system, start: 5, end: 6, text: "다음", speaker: second)))
        await until { live.lines.count == 2 }
        #expect(live.lines.map { live.names.label(of: $0) } == [.named("김민수"), .number(2)])
        live.end()
        #expect(live.names == LiveNames())
    }
}
