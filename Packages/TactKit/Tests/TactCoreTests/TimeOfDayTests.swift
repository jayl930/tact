import Foundation
import Testing
@testable import TactCore

@Suite struct TimeOfDayTests {
    private func recording(duration: Double, endedAfter: Double?, pauses: [RecordingPause]?) -> Recording {
        var recording = Recording(
            title: "T", meetingID: nil, startedAt: Date(timeIntervalSince1970: 1_000), mode: .inPerson,
            language: "ko", folderID: nil, attendeeIDs: [], audioDirectory: "/tmp/x", hasSystemTrack: false
        )
        recording.duration = duration
        recording.endedAt = endedAfter.map { Date(timeIntervalSince1970: 1_000 + $0) }
        recording.pauses = pauses
        return recording
    }

    @Test func unpausedRecordingCountsFromItsStart() {
        let plain = recording(duration: 600, endedAfter: 601, pauses: [])
        #expect(plain.timeOfDay(atAudio: 120) == Date(timeIntervalSince1970: 1_120))
    }

    @Test func pausesBeforeThePlaceAreAddedAtTheirPoint() {
        // Paused 300 s at 100 s in, then 60 s at 200 s in.
        let paused = recording(duration: 400, endedAfter: 760, pauses: [.init(at: 100, length: 300), .init(at: 200, length: 60)])
        #expect(paused.timeOfDay(atAudio: 99) == Date(timeIntervalSince1970: 1_099))
        #expect(paused.timeOfDay(atAudio: 100) == Date(timeIntervalSince1970: 1_400))
        #expect(paused.timeOfDay(atAudio: 250) == Date(timeIntervalSince1970: 1_610))
    }

    @Test func pausedRecordingFromBeforePausesWereKeptHasNone() {
        #expect(recording(duration: 400, endedAfter: 760, pauses: nil).timeOfDay(atAudio: 10) == nil)
        #expect(recording(duration: 400, endedAfter: 402, pauses: nil).timeOfDay(atAudio: 10) == Date(timeIntervalSince1970: 1_010))
    }

    @Test func uploadedFileCountsFromItsStart() {
        #expect(recording(duration: 400, endedAfter: nil, pauses: nil).timeOfDay(atAudio: 10) == Date(timeIntervalSince1970: 1_010))
    }
}
