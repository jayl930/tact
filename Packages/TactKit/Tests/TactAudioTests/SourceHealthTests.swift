import Testing
@testable import TactAudio

@Suite struct SourceHealthTests {
    /// Looks once a second, like the watchdog, at a source whose last audio came at 0, and starts it again
    /// whenever that is due. Gives the seconds it did, and when it was lost.
    private func watch(_ health: inout SourceHealth, _ seconds: ClosedRange<Int>, isPaused: Bool = false) -> (restarts: [Int], lost: [Int]) {
        var (restarts, lost) = ([Int](), [Int]())
        for second in seconds {
            guard case .restart(let isLost) = health.step(lastAudio: 0, isPaused: isPaused, at: Double(second)) else {
                continue
            }
            restarts.append(second)
            if isLost {
                lost.append(second)
            }
            health.restarted(at: Double(second))
        }
        return (restarts, lost)
    }

    @Test func aMomentWithoutAudioIsFine() {
        var health = SourceHealth()
        #expect(health.step(lastAudio: 0, isPaused: false, at: 5) == .fine)
        #expect(health.step(lastAudio: 0, isPaused: false, at: 5.1) == .restart(isLost: false))
        health.restarted(at: 6)
        #expect(health.step(lastAudio: 0, isPaused: false, at: 8.9) == .wait)
        #expect(health.step(lastAudio: 0, isPaused: false, at: 9) == .restart(isLost: false))
    }

    @Test func itIsLostOnceWhenThreeRestartsDidNotHelpAndIsStillTried() {
        var health = SourceHealth()
        let (restarts, lost) = watch(&health, 0...200)
        #expect(restarts == [6, 9, 15, 24, 36, 51, 69, 90, 114, 141, 171])
        #expect(lost == [24])
        #expect(health.isLost)
    }

    @Test func audioMakesItFineAgain() {
        var health = SourceHealth()
        _ = watch(&health, 0...40)
        #expect(health.step(lastAudio: 41, isPaused: false, at: 41) == .fine)
        #expect(health == SourceHealth())
    }

    @Test func aPauseStartsItAgainAsOftenAndNeverLosesIt() {
        var health = SourceHealth()
        let (restarts, lost) = watch(&health, 0...200, isPaused: true)
        #expect(restarts == [6, 9, 15, 24, 36, 51, 69, 90, 114, 141, 171])
        #expect(lost.isEmpty)
        #expect(!health.isLost)
    }

    /// Nothing looked at it for a while after the pause, or the first look would have found nothing overdue.
    @Test func onlyTheRestartsWhileRecordingCount() {
        var health = SourceHealth()
        _ = watch(&health, 0...10)
        _ = watch(&health, 11...100, isPaused: true)
        let (restarts, lost) = watch(&health, 101...200)
        #expect(restarts == [114, 141, 171])
        #expect(lost == [141])
    }

    /// Lost before the pause, it is told once and not again during it.
    @Test func aLostOneIsStillTriedDuringAPause() {
        var health = SourceHealth()
        _ = watch(&health, 0...30)
        let (restarts, lost) = watch(&health, 31...60, isPaused: true)
        #expect(restarts == [36, 51])
        #expect(lost.isEmpty)
        #expect(health.isLost)
    }
}
