import Foundation
import Testing
@testable import TactCore

/// Tact quit in the middle of a recording. Its pauses were saved as they came.
@Suite struct RecoveredPausesTests {
    private func recording(pauses: [RecordingPause]?) -> Recording {
        var recording = Recording(
            title: "T", meetingID: nil, startedAt: Date(timeIntervalSince1970: 1_000), mode: .inPerson,
            language: "ko", folderID: nil, attendeeIDs: [], audioDirectory: "/tmp/x", hasSystemTrack: false
        )
        recording.pauses = pauses
        return recording
    }

    @Test func theTimeOfDayAfterAPauseIsRight() throws {
        // 20 min, 10 min in.
        let paused = recording(pauses: [.init(at: 600, length: 1_200)])
        let recovered = try #require(QueuePolicy.recoverAfterLaunch(paused))
        #expect(recovered.status == .waiting)
        #expect(recovered.endedAt == nil)
        #expect(recovered.timeOfDay(atAudio: 599) == Date(timeIntervalSince1970: 1_599))
        #expect(recovered.timeOfDay(atAudio: 700) == Date(timeIntervalSince1970: 2_900))
    }

    @Test func oneThatWasNeverPausedCountsFromItsStart() throws {
        let recovered = try #require(QueuePolicy.recoverAfterLaunch(recording(pauses: nil)))
        #expect(recovered.timeOfDay(atAudio: 700) == Date(timeIntervalSince1970: 1_700))
    }
}
