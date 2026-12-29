import Foundation
import Testing
@testable import TactCore

@Suite struct LastRecordingTests {
    private func recording(_ status: Recording.Status) -> Recording {
        var recording = Recording(title: "Standup", meetingID: nil, startedAt: Date(timeIntervalSince1970: 0), mode: .inPerson,
                                  language: "en", folderID: nil, attendeeIDs: [], audioDirectory: "/tmp/standup",
                                  hasSystemTrack: false)
        recording.status = status
        return recording
    }

    @Test(arguments: [Recording.Status.done, .failed])
    func leavesOnceOpened(_ status: Recording.Status) {
        let recording = recording(status)
        var last = LastRecording()
        last.saved(recording.id)
        #expect(last.id == recording.id)
        last.opened(recording)
        #expect(last.id == nil)
    }

    /// Opened before its transcript is there, it goes on showing how that comes along.
    @Test(arguments: [Recording.Status.queued, .processing, .waiting])
    func staysUntilTranscribed(_ status: Recording.Status) {
        var recording = recording(status)
        var last = LastRecording(id: recording.id)
        last.opened(recording)
        #expect(last.id == recording.id)
        recording.status = .done
        last.opened(recording)
        #expect(last.id == nil)
    }

    @Test func anotherRecordingChangesNothing() {
        let id = UUID()
        var last = LastRecording(id: id)
        last.opened(recording(.done))
        #expect(last.id == id)
    }

    @Test func leavesWhenTheNextOneStarts() {
        var last = LastRecording(id: UUID())
        last.nextStarted()
        #expect(last.id == nil)
    }
}
