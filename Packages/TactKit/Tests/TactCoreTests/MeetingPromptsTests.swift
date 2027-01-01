import Foundation
import Testing
@testable import TactCore

@Suite struct MeetingPromptsTests {
    private let zoom = "us.zoom.xos"
    private let chrome = "com.google.Chrome"

    /// Zoom took the microphone at 0 and Tact asked at 5.
    private func asked() -> MeetingPrompts {
        var prompts = MeetingPrompts()
        prompts.microphone(usedBy: [zoom], at: 0)
        prompts.advance(to: 5)
        return prompts
    }

    /// Recorded from 6, with the meeting going on.
    private func recorded() -> MeetingPrompts {
        var prompts = asked()
        prompts.recording(true, at: 6)
        return prompts
    }

    @Test func asksOnceTheMicrophoneHasBeenUsedForAWhile() {
        var prompts = MeetingPrompts()
        #expect(prompts.nextChange == nil)
        prompts.microphone(usedBy: [zoom], at: 0)
        #expect(prompts.nextChange == 5)
        prompts.advance(to: 4.9)
        #expect(prompts.prompt == nil)
        prompts.advance(to: 5)
        #expect(prompts.prompt == .started(app: zoom))
    }

    @Test func aShortUseIsNoMeeting() {
        var prompts = MeetingPrompts()
        prompts.microphone(usedBy: [zoom], at: 0)
        prompts.microphone(usedBy: [], at: 3)
        prompts.microphone(usedBy: [zoom], at: 4)
        prompts.advance(to: 6)
        #expect(prompts.prompt == nil)
        #expect(prompts.nextChange == 9)
    }

    @Test func theQuestionLeavesByItselfAndIsAskedOncePerMeeting() {
        var prompts = asked()
        #expect(prompts.nextChange == 35)
        prompts.advance(to: 35)
        #expect(prompts.prompt == nil)
        // Lets go for a moment, to change the microphone.
        prompts.microphone(usedBy: [], at: 100)
        prompts.microphone(usedBy: [zoom], at: 108)
        prompts.advance(to: 200)
        #expect(prompts.prompt == nil)
        #expect(prompts.nextChange == nil)
    }

    @Test func theNextMeetingIsAskedAboutAgain() {
        var prompts = asked()
        prompts.dismiss()
        #expect(prompts.prompt == nil)
        prompts.microphone(usedBy: [], at: 100)
        // Nothing advanced it in between.
        prompts.microphone(usedBy: [zoom], at: 111)
        prompts.advance(to: 116)
        #expect(prompts.prompt == .started(app: zoom))
    }

    @Test func theQuestionGoesWithItsMeeting() {
        var prompts = asked()
        prompts.microphone(usedBy: [], at: 7)
        #expect(prompts.prompt == .started(app: zoom))
        prompts.advance(to: 17)
        #expect(prompts.prompt == nil)
    }

    @Test func itStaysWhileThePointerIsOnIt() {
        var prompts = asked()
        prompts.hold(true, at: 34)
        prompts.advance(to: 60)
        #expect(prompts.prompt == .started(app: zoom))
        #expect(prompts.nextChange == nil)
        prompts.hold(false, at: 60)
        #expect(prompts.nextChange == 65)
        prompts.advance(to: 65)
        #expect(prompts.prompt == nil)
    }

    @Test func aShortHoldTakesNoTimeAway() {
        var prompts = asked()
        prompts.hold(true, at: 6)
        prompts.hold(false, at: 7)
        #expect(prompts.nextChange == 35)
    }

    @Test func recordingAnswersTheQuestionAndTheEndIsNoticed() {
        var prompts = recorded()
        #expect(prompts.prompt == nil)
        prompts.microphone(usedBy: [], at: 100)
        #expect(prompts.nextChange == 110)
        prompts.advance(to: 109)
        #expect(prompts.prompt == nil)
        prompts.advance(to: 110)
        #expect(prompts.prompt == .ended)
        // Waits for an answer.
        #expect(prompts.nextChange == nil)
        prompts.recording(false, at: 500)
        #expect(prompts.prompt == nil)
    }

    @Test func aRecordingStartedBeforeTheMeetingNoticesItsEndToo() {
        var prompts = MeetingPrompts()
        prompts.recording(true, at: 0)
        prompts.microphone(usedBy: [zoom], at: 10)
        prompts.advance(to: 15)
        #expect(prompts.prompt == nil)
        prompts.microphone(usedBy: [], at: 50)
        prompts.advance(to: 60)
        #expect(prompts.prompt == .ended)
    }

    @Test func aRecordingWithoutAMeetingIsNeverAskedAbout() {
        var prompts = MeetingPrompts()
        prompts.recording(true, at: 0)
        prompts.microphone(usedBy: [chrome], at: 10)
        prompts.microphone(usedBy: [], at: 12)
        prompts.advance(to: 100)
        #expect(prompts.prompt == nil)
        // Nor one that began after the meeting was over.
        var later = asked()
        later.microphone(usedBy: [], at: 20)
        later.advance(to: 30)
        later.recording(true, at: 40)
        later.advance(to: 100)
        #expect(later.prompt == nil)
    }

    @Test func theEndWaitsForTheLastMeetingApp() {
        var prompts = recorded()
        prompts.microphone(usedBy: [zoom, chrome], at: 20)
        prompts.advance(to: 25)
        prompts.microphone(usedBy: [chrome], at: 30)
        prompts.advance(to: 40)
        #expect(prompts.prompt == nil)
        prompts.microphone(usedBy: [], at: 50)
        prompts.advance(to: 60)
        #expect(prompts.prompt == .ended)
    }

    @Test func theEndIsTakenBackWhenAMeetingGoesOn() {
        var prompts = recorded()
        prompts.microphone(usedBy: [], at: 100)
        prompts.advance(to: 110)
        prompts.microphone(usedBy: [zoom], at: 120)
        #expect(prompts.prompt == .ended)
        prompts.advance(to: 125)
        #expect(prompts.prompt == nil)
        prompts.microphone(usedBy: [], at: 200)
        prompts.advance(to: 210)
        #expect(prompts.prompt == .ended)
    }

    @Test func keepRecordingIsAskedOnce() {
        var prompts = recorded()
        prompts.microphone(usedBy: [], at: 100)
        prompts.advance(to: 110)
        prompts.dismiss()
        prompts.advance(to: 1_000)
        #expect(prompts.prompt == nil)
    }

    @Test func stoppingDuringTheMeetingDoesNotAskToRecordItAgain() {
        var prompts = recorded()
        prompts.recording(false, at: 50)
        prompts.advance(to: 100)
        #expect(prompts.prompt == nil)
    }
}

/// What is said about a recording that goes on without a meeting, or not as it should.
@Suite struct RecordingPromptsTests {
    private let zoom = "us.zoom.xos"
    private let long = MeetingPrompts.longRecording

    /// Recorded from 0, with no meeting in an app.
    private func recorded(asksAboutMeetings: Bool = true) -> MeetingPrompts {
        var prompts = MeetingPrompts(asksAboutMeetings: asksAboutMeetings)
        prompts.recording(true, at: 0)
        return prompts
    }

    @Test func aQuietRoomIsAskedAboutUntilThereIsSound() {
        var prompts = recorded()
        prompts.quiet(true, at: 1_000)
        #expect(prompts.prompt == .forgotten)
        // Waits for an answer.
        prompts.advance(to: 5_000)
        #expect(prompts.prompt == .forgotten)
        prompts.quiet(false, at: 5_001)
        #expect(prompts.prompt == nil)
    }

    @Test func theNextQuietIsAskedAboutAgain() {
        var prompts = recorded()
        prompts.quiet(true, at: 1_000)
        prompts.dismiss()
        prompts.advance(to: 1_500)
        #expect(prompts.prompt == nil)
        prompts.quiet(false, at: 2_000)
        prompts.quiet(true, at: 3_000)
        #expect(prompts.prompt == .forgotten)
    }

    @Test func aQuietMeetingInAnAppIsNotForgotten() {
        var prompts = recorded()
        prompts.microphone(usedBy: [zoom], at: 10)
        prompts.advance(to: 15)
        prompts.quiet(true, at: 1_000)
        #expect(prompts.prompt == nil)
        // Nor is a long one, and its end is still noticed.
        prompts.advance(to: long)
        #expect(prompts.prompt == nil)
        #expect(prompts.nextChange == nil)
        prompts.microphone(usedBy: [], at: 8_000)
        prompts.advance(to: 8_010)
        #expect(prompts.prompt == .ended)
    }

    @Test func aLongRecordingIsAskedAboutOnce() {
        var prompts = recorded()
        #expect(prompts.nextChange == long)
        prompts.advance(to: long - 1)
        #expect(prompts.prompt == nil)
        prompts.advance(to: long)
        #expect(prompts.prompt == .forgotten)
        #expect(prompts.nextChange == nil)
        // The room was never quiet, so sound says nothing new.
        prompts.quiet(false, at: long + 10)
        #expect(prompts.prompt == .forgotten)
        prompts.dismiss()
        #expect(prompts.nextChange == nil)
        prompts.advance(to: 3 * long)
        #expect(prompts.prompt == nil)
        // The next recording is another one.
        prompts.recording(false, at: 30_000)
        #expect(prompts.nextChange == nil)
        prompts.recording(true, at: 40_000)
        #expect(prompts.nextChange == 40_000 + long)
    }

    @Test func aRecordingThatGetsLongWhileAQuestionWaitsIsNotAskedAboutAfterIt() {
        var prompts = recorded()
        prompts.microphone(usedBy: [zoom], at: 10)
        prompts.advance(to: 15)
        prompts.microphone(usedBy: [], at: 100)
        prompts.advance(to: 110)
        #expect(prompts.prompt == .ended)
        #expect(prompts.nextChange == nil)
        // Answered in time, it is still to come.
        var answered = prompts
        answered.dismiss()
        #expect(answered.nextChange == long)
        // Nothing advanced it before the pointer came to the ×.
        prompts.hold(true, at: long + 100)
        prompts.dismiss()
        #expect(prompts.nextChange == nil)
        prompts.advance(to: long + 101)
        #expect(prompts.prompt == nil)
    }

    @Test func aMeetingThatStartsIsNotForgotten() {
        var prompts = recorded()
        prompts.quiet(true, at: 1_000)
        prompts.microphone(usedBy: [zoom], at: 1_010)
        #expect(prompts.prompt == .forgotten)
        prompts.advance(to: 1_015)
        #expect(prompts.prompt == nil)
    }

    @Test func aNoticeCoversTheQuestion() {
        var prompts = recorded()
        prompts.quiet(true, at: 1_000)
        prompts.notice(.slept, at: 1_100)
        #expect(prompts.prompt == .notice(.slept))
        prompts.advance(to: 5_000)
        #expect(prompts.prompt == .notice(.slept))
        prompts.dismiss()
        #expect(prompts.prompt == .forgotten)
        prompts.dismiss()
        #expect(prompts.prompt == nil)
    }

    @Test func aQuestionCanComeAndGoUnderANotice() {
        var prompts = recorded()
        prompts.notice(.systemAudioLost, at: 100)
        prompts.quiet(true, at: 1_000)
        #expect(prompts.prompt == .notice(.systemAudioLost))
        prompts.quiet(false, at: 1_100)
        prompts.dismiss()
        #expect(prompts.prompt == nil)
        prompts.notice(.systemAudioLost, at: 2_000)
        #expect(prompts.nextChange == long)
        prompts.advance(to: long)
        #expect(prompts.prompt == .notice(.systemAudioLost))
        prompts.dismiss()
        #expect(prompts.prompt == .forgotten)
    }

    @Test func onlyTheNoticeThatIsOverIsCleared() {
        var prompts = recorded()
        prompts.notice(.systemAudioLost, at: 100)
        prompts.clearNotice([.systemAudioSilent], at: 110)
        #expect(prompts.prompt == .notice(.systemAudioLost))
        prompts.notice(.systemAudioSilent, at: 120)
        #expect(prompts.prompt == .notice(.systemAudioSilent))
        prompts.clearNotice([.systemAudioLost, .systemAudioSilent], at: 130)
        #expect(prompts.prompt == nil)
    }

    /// A mic that gives no sound any more is silent first, and lost when starting it again didn't help.
    @Test func aLostMicrophoneTakesThePlaceOfASilentOne() {
        var prompts = recorded()
        prompts.notice(.micSilent, at: 100)
        #expect(prompts.prompt == .notice(.micSilent))
        prompts.notice(.micLost, at: 120)
        #expect(prompts.prompt == .notice(.micLost))
        // It gives sound again, which is told before that it is back.
        prompts.clearNotice([.micSilent], at: 200)
        #expect(prompts.prompt == .notice(.micLost))
        prompts.clearNotice([.micLost], at: 200)
        #expect(prompts.prompt == nil)
    }

    @Test func aMicrophoneThatIsBackLeavesTheNewerNoticeAlone() {
        var prompts = recorded()
        prompts.notice(.micLost, at: 100)
        prompts.notice(.lowSpace, at: 110)
        prompts.clearNotice([.micLost], at: 120)
        #expect(prompts.prompt == .notice(.lowSpace))
    }

    @Test func aFullDiskIsToldAgainWhenItFillsUpAgain() {
        var prompts = recorded()
        prompts.notice(.lowSpace, at: 60)
        prompts.clearNotice([.lowSpace], at: 120)
        #expect(prompts.prompt == nil)
        prompts.notice(.lowSpace, at: 180)
        #expect(prompts.prompt == .notice(.lowSpace))
    }

    @Test func theEndOfTheRecordingClearsAll() {
        var prompts = recorded()
        prompts.quiet(true, at: 1_000)
        prompts.notice(.slept, at: 1_100)
        prompts.recording(false, at: 1_200)
        #expect(prompts.prompt == nil)
        #expect(prompts.nextChange == nil)
        prompts.recording(true, at: 1_300)
        #expect(prompts.prompt == nil)
    }

    @Test func onlyNoticesWithoutAskingAboutMeetings() {
        var prompts = MeetingPrompts(asksAboutMeetings: false)
        prompts.microphone(usedBy: [zoom], at: 0)
        prompts.advance(to: 5)
        #expect(prompts.prompt == nil)
        prompts.recording(true, at: 6)
        prompts.microphone(usedBy: [], at: 100)
        prompts.advance(to: 110)
        #expect(prompts.prompt == nil)
        prompts.quiet(true, at: 1_000)
        #expect(prompts.prompt == nil)
        prompts.advance(to: 6 + long)
        #expect(prompts.prompt == nil)
        prompts.notice(.slept, at: 8_000)
        #expect(prompts.prompt == .notice(.slept))
        prompts.dismiss()
        #expect(prompts.prompt == nil)
    }

    @Test func nothingIsSaidWithoutARecording() {
        var prompts = MeetingPrompts()
        prompts.quiet(true, at: 0)
        prompts.notice(.slept, at: 1)
        prompts.advance(to: 2 * long)
        #expect(prompts.prompt == nil)
        #expect(prompts.nextChange == nil)
    }
}

@Suite struct MeetingAppsTests {
    @Test func onlyMeetingAppsCount() {
        #expect(MeetingApps.app(for: "us.zoom.xos", safariIsOpen: false) == "us.zoom.xos")
        #expect(MeetingApps.app(for: "com.superduper.superwhisper", safariIsOpen: true) == nil)
        #expect(MeetingApps.app(for: "com.apple.VoiceMemos", safariIsOpen: true) == nil)
        // Whole IDs only, spelled either way.
        #expect(MeetingApps.app(for: "com.google.chrome", safariIsOpen: false) == "com.google.Chrome")
        #expect(MeetingApps.app(for: "com.google.Chrome.remotedesktop", safariIsOpen: false) == nil)
    }

    @Test func webKitIsSafariOnlyWhileSafariIsOpen() {
        #expect(MeetingApps.app(for: "com.apple.WebKit.GPU", safariIsOpen: true) == MeetingApps.safari)
        #expect(MeetingApps.app(for: "com.apple.WebKit.GPU", safariIsOpen: false) == nil)
    }

    @Test func faceTimeRunsInASystemService() {
        #expect(MeetingApps.app(for: "com.apple.avconferenced", safariIsOpen: false) == MeetingApps.faceTime)
    }
}

@Suite struct MeetingGuessTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul") ?? .gmt
        return calendar
    }

    /// In December 2026, where the 24th is a Thursday.
    private func time(_ day: Int, _ hour: Int, _ minute: Int = 0) throws -> Date {
        try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)))
    }

    private func recording(_ meetingID: UUID?, _ start: Date) -> Recording {
        Recording(title: "T", meetingID: meetingID, startedAt: start, mode: .online, language: "ko",
                  folderID: nil, attendeeIDs: [], audioDirectory: "/tmp/x", hasSystemTrack: true)
    }

    @Test func theMeetingOfThisWeekdayAndTime() throws {
        let (weekly, other) = (UUID(), UUID())
        let recordings = try [
            recording(other, time(23, 10)), recording(weekly, time(17, 10, 2)), recording(other, time(10, 10)),
            recording(nil, time(17, 10, 20)), recording(other, time(17, 15)),
        ]
        let now = try time(24, 9, 58)
        #expect(MeetingGuess.meetingID(at: now, in: recordings, calendar: calendar) == weekly)
        #expect(MeetingGuess.meetingID(at: now, in: recordings.reversed(), calendar: calendar) == weekly)
    }

    @Test func noneWhenTheTimeOrTheMeetingIsTooFarOff() throws {
        let weekly = UUID()
        let recordings = try [recording(weekly, time(17, 10))]
        #expect(try MeetingGuess.meetingID(at: time(24, 10, 30), in: recordings, calendar: calendar) == weekly)
        #expect(try MeetingGuess.meetingID(at: time(24, 10, 31), in: recordings, calendar: calendar) == nil)
        let old = try time(24, 10).addingTimeInterval(-42 * 86_400)
        #expect(try MeetingGuess.meetingID(at: time(24, 10), in: [recording(weekly, old)], calendar: calendar) == nil)
    }
}
