import Foundation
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

    @Test func aCrashIsForgivenOnce() async {
        let live = LiveTranscript(engine: engine, restartDelay: 0)
        live.begin(job, mode: .hybrid)
        engine.sessions[0].onEvent(.line(line(.mic, 0, 1, "첫 줄")))
        engine.sessions[0].onEvent(.crashed)
        await until { engine.sessions.count == 2 }
        #expect(live.lines.count == 1)
        #expect(live.state == .starting)
        #expect(engine.sessions[1].job.id != engine.sessions[0].job.id)
        engine.sessions[1].onEvent(.crashed)
        await until { live.state == .unavailable }
        try? await Task.sleep(for: .milliseconds(30))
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

    @Test func aCrashIsExplainedOnlyAroundASession() async {
        let time = Mutex(Date(timeIntervalSince1970: 0))
        let live = LiveTranscript(engine: engine, restartDelay: 60) { time.withLock { $0 } }
        #expect(!live.explainsCrash)
        live.begin(job, mode: .hybrid)
        #expect(live.explainsCrash)
        engine.sessions[0].onEvent(.ready)
        await until { live.state == .listening }
        engine.sessions[0].onEvent(.crashed)
        await until { live.state == .starting }
        #expect(live.explainsCrash)
        time.withLock { $0 += 10 }
        #expect(!live.explainsCrash)
        live.end()
        #expect(!live.explainsCrash)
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
        lines.add(line(.system, 9.8, 12.5, "보고서를 보내 드리겠습니다"))
        let mic = lines.lines.first { $0.track == .mic }
        #expect(mic?.id == mixed.id)
        #expect(mic?.text == "저희는 내일 확인할게요")
        #expect(mic?.start == 13)
    }

    @Test func whoSpeaksComesInWithItsSession() async {
        let minsu = Person(name: "김민수", colorIndex: 0)
        let live = LiveTranscript(engine: engine, restartDelay: 0, person: { $0 == minsu.id ? minsu : nil })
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
