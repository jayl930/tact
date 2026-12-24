import Testing
@testable import TactAudio

@Suite struct MicrophoneWatcherTests {
    @Test func aHelperBelongsToTheAppAroundIt() {
        let helper = "/Applications/Slack.app/Contents/Frameworks/Slack Helper.app/Contents/MacOS/Slack Helper"
        #expect(MicrophoneWatcher.outermostApp(in: helper) == "/Applications/Slack.app")
        #expect(MicrophoneWatcher.outermostApp(in: "/Applications/zoom.us.app/Contents/MacOS/zoom.us") == "/Applications/zoom.us.app")
    }

    @Test func aSystemServiceSitsInNoApp() {
        #expect(MicrophoneWatcher.outermostApp(in: "/usr/libexec/avconferenced") == nil)
    }
}
