import Foundation
import Testing
@testable import TactAudio

@Suite struct SystemAudioCaptureTests {
    /// Swift code that takes the error as a plain `Error` crashes here.
    @Test func aStopWithoutAReasonIsSafe() {
        let capture = SystemAudioCapture()
        _ = capture.stopObserver.perform(NSSelectorFromString("stream:didStopWithError:"), with: NSObject(), with: nil)
    }
}
