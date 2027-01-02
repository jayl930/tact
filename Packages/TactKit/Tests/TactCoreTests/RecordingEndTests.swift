import Foundation
@testable import TactCore
import TactEngineKit
import Testing

/// What a recording is once it was stopped.
@Suite struct RecordingEndTests {
    private func recording(_ mode: MeetingMode = .auto) -> Recording {
        var recording = Recording(title: "Meeting", meetingID: nil, startedAt: Date(timeIntervalSince1970: 0), mode: mode, language: "ko",
                                  folderID: nil, attendeeIDs: [], audioDirectory: "/tmp/x", hasSystemTrack: true)
        recording.status = .recording
        return recording
    }

    private func end(long: Double? = nil, all: Double? = nil, _ timing: TranscriptionTiming = .immediately) -> RecordingEnd {
        RecordingEnd(at: Date(timeIntervalSince1970: 700), duration: 600, pauses: [RecordingPause(at: 60, length: 100)],
                     longSound: long, allSound: all, timing: timing)
    }

    @Test func itWaitsForWhatSettingsSaid() {
        let ended = end().applied(to: recording())
        #expect(ended.status == .queued && ended.waitReason == nil)
        let away = end(.onReturn).applied(to: recording())
        #expect(away.status == .waiting && away.waitReason == .onReturn)
        let manual = end(.manual).applied(to: recording())
        #expect(manual.status == .waiting && manual.waitReason == .manual)
        #expect(ended.duration == 600 && ended.endedAt == Date(timeIntervalSince1970: 700))
        #expect(ended.pauses == [RecordingPause(at: 60, length: 100)])
    }

    @Test func automaticSettlesOnWhatTheMacPlayed() {
        let silent = end(long: 0, all: 1).applied(to: recording())
        #expect(silent.mode == .inPerson && !silent.hasSystemTrack)
        let online = end(long: 60, all: 50).applied(to: recording())
        #expect(online.mode == .online && online.hasSystemTrack)
    }

    /// Picked last, Automatic settles as one that was it from the start.
    @Test func whatWasPickedLastCountsBeforeItSettles() {
        let (kim, folder) = (UUID(), UUID())
        var end = end(long: 60, all: 50)
        end.refile(as: MeetingAnswer(meetingID: nil, title: "Budget", mode: .auto, language: "en", folderID: folder, attendeeIDs: [kim]),
                   lastTitle: "Meeting")
        let ended = end.applied(to: recording(.inPerson))
        #expect(ended.mode == .online && ended.title == "Budget" && ended.language == "en")
        #expect(ended.folderID == folder && ended.attendeeIDs == [kim])

        // A name given in the window meanwhile stays.
        var named = recording(.inPerson)
        named.title = "Quarter"
        #expect(end.applied(to: named).title == "Quarter")
    }
}
