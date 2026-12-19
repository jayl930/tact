import Testing
@testable import TactAudio

@Suite struct PausePlacementTests {
    @Test func aPauseSitsWhereTheAudioWasThen() {
        let first = RecordingSession.pause(from: 110, to: 170, start: 10, before: [])
        #expect(first.at == 100)
        #expect(first.length == 60)
        // 50 s more audio after resuming at 170.
        let second = RecordingSession.pause(from: 220, to: 230, start: 10, before: [first])
        #expect(second.at == 150)
        #expect(second.length == 10)
    }
}
