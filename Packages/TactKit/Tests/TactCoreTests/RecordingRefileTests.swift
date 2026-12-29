import Foundation
import Testing
@testable import TactCore

/// What a recording is can be said while it runs, and then nothing is asked after it.
@Suite struct RecordingRefileTests {
    private let me = UUID()
    private let minho = UUID()
    private let usual = "11 Dec morning meeting"

    private func recording(_ title: String, meetingID: Meeting.ID? = nil, people: [Person.ID] = []) -> Recording {
        Recording(title: title, meetingID: meetingID, startedAt: Date(timeIntervalSince1970: 0), mode: .online, language: "ko",
                  folderID: nil, attendeeIDs: people, audioDirectory: "", hasSystemTrack: true)
    }

    private func isIdentified(_ recording: Recording) -> Bool {
        recording.isIdentified { $0 == me }
    }

    @Test func savedMeetingIsIdentified() {
        #expect(isIdentified(recording(usual, meetingID: UUID())))
    }

    @Test func newMeetingNeedsANameAndSomeoneElse() {
        #expect(isIdentified(recording("Budget", people: [minho])))
        #expect(isIdentified(recording("Budget", people: [me, minho])))
        #expect(!isIdentified(recording("Budget")))
        #expect(!isIdentified(recording("Budget", people: [me])))
        #expect(!isIdentified(recording(usual, people: [minho])))
        #expect(!isIdentified(recording("12월 11일 오전 회의", people: [minho])))
        #expect(!isIdentified(recording(usual)))
    }

    @Test func becomesAnotherMeetingButKeepsItsMode() {
        let weekly = UUID(), folder = UUID()
        var changed = recording(usual)
        changed.refile(as: MeetingAnswer(meetingID: weekly, title: "Weekly", mode: .inPerson, language: "en",
                                         folderID: folder, attendeeIDs: [minho]), lastTitle: usual)
        #expect(changed.meetingID == weekly)
        #expect(changed.title == "Weekly")
        #expect(changed.language == "en")
        #expect(changed.folderID == folder)
        #expect(changed.attendeeIDs == [minho])
        #expect(changed.mode == .online)
    }

    @Test func nameGivenInTheWindowStays() {
        var changed = recording("Budget")
        changed.refile(as: MeetingAnswer(meetingID: nil, title: "Weekly", mode: .online, language: "ko",
                                         folderID: nil, attendeeIDs: [minho]), lastTitle: usual)
        #expect(changed.title == "Budget")
        #expect(changed.attendeeIDs == [minho])
    }
}
