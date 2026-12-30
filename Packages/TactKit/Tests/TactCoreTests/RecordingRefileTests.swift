import Foundation
import Testing
@testable import TactCore
@testable import TactEngineKit

/// What a recording is can be said while it runs, and then nothing is asked after it.
@Suite struct RecordingRefileTests {
    private let me = UUID()
    private let minho = UUID()
    private let usual = "11 Dec morning meeting"

    private func recording(_ title: String, meetingID: Meeting.ID? = nil, people: [Person.ID] = [], mode: MeetingMode = .online) -> Recording {
        Recording(title: title, meetingID: meetingID, startedAt: Date(timeIntervalSince1970: 0), mode: mode, language: "ko",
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

    @Test func peopleWhoAreNotListedCountAsSomeoneElse() {
        var budget = recording("Budget")
        for (others, known) in [(nil, false), (0, false), (1, true)] as [(Int?, Bool)] {
            budget.others = others
            #expect(isIdentified(budget) == known)
        }
        budget.title = usual
        #expect(!isIdentified(budget))
    }

    @Test func becomesAnotherMeetingWithItsSettings() {
        let weekly = UUID(), folder = UUID()
        var changed = recording(usual)
        changed.refile(as: MeetingAnswer(meetingID: weekly, title: "Weekly", mode: .inPerson, language: "en",
                                         folderID: folder, attendeeIDs: [minho], others: 2), lastTitle: usual)
        #expect(changed.others == 2)
        #expect(changed.meetingID == weekly)
        #expect(changed.title == "Weekly")
        #expect(changed.language == "en")
        #expect(changed.folderID == folder)
        #expect(changed.attendeeIDs == [minho])
        #expect(changed.mode == .inPerson && changed.modePicked == true)
        // What the Mac plays is still being recorded.
        #expect(changed.hasSystemTrack)
    }

    @Test func nameGivenInTheWindowStays() {
        var changed = recording("Budget")
        changed.refile(as: MeetingAnswer(meetingID: nil, title: "Weekly", mode: .online, language: "ko",
                                         folderID: nil, attendeeIDs: [minho]), lastTitle: usual)
        #expect(changed.title == "Budget")
        #expect(changed.attendeeIDs == [minho])
    }

    private func picked(_ mode: MeetingMode) -> MeetingAnswer {
        MeetingAnswer(meetingID: nil, title: usual, mode: mode, language: "ko", folderID: nil, attendeeIDs: [])
    }

    @Test func aPickedModeStaysAtStop() {
        var changed = recording(usual, mode: .auto)
        changed.refile(as: picked(.online), lastTitle: usual)
        #expect(changed.mode == .online && changed.modePicked == true)
        changed.settleMode(long: 0, all: 0)
        #expect(changed.mode == .online && changed.hasSystemTrack)
    }

    /// In person picked over Automatic keeps the Mac's track too: it goes only when Automatic finds it silent.
    @Test func pickingInPersonDeletesNothing() {
        var changed = recording(usual, mode: .auto)
        changed.refile(as: picked(.inPerson), lastTitle: usual)
        changed.settleMode(long: 0, all: 0)
        #expect(changed.mode == .inPerson && changed.modePicked == true)
        #expect(changed.hasSystemTrack)
    }

    /// A video the Mac played meanwhile doesn't make it an online meeting.
    @Test func inPersonStaysInPersonWhateverTheMacPlayed() {
        var changed = recording(usual, mode: .auto)
        changed.refile(as: picked(.inPerson), lastTitle: usual)
        let result = MeetingResult(segments: [Segment(start: 0, end: 5, text: "안녕하세요", speaker: 0, track: .system)],
                                   speakers: [], modelID: "m", embeddingModelID: "e")
        #expect(changed.settledMode(in: result) == .inPerson)
    }

    @Test func automaticStaysAutomaticUntilStop() {
        var changed = recording(usual, mode: .auto)
        changed.refile(as: picked(.auto), lastTitle: usual)
        #expect(changed.mode == .auto && changed.modePicked == false)
        changed.settleMode(long: 60, all: 50)
        #expect(changed.mode == .online && changed.modePicked == false)
    }

    @Test func backToAutomaticLeavesNothingBehind() {
        let before = recording(usual, mode: .auto)
        var changed = before
        changed.refile(as: picked(.online), lastTitle: usual)
        changed.refile(as: picked(.auto), lastTitle: usual)
        #expect(changed == before)
    }

    @Test func automaticCanBePickedWhileRecording() {
        var changed = recording(usual, mode: .online)
        changed.refile(as: picked(.auto), lastTitle: usual)
        #expect(changed.mode == .auto && changed.modePicked == false)
        // Started in another mode, the Mac's sound isn't counted against its track.
        changed.settleMode(long: 0, all: nil)
        #expect(changed.mode == .inPerson && changed.hasSystemTrack)
    }

    @Test func anUnchangedModeIsNotMarkedAsPicked() {
        var changed = recording(usual, mode: .online)
        changed.modePicked = nil
        changed.refile(as: picked(.online), lastTitle: usual)
        #expect(changed.mode == .online && changed.modePicked == nil)
    }
}
