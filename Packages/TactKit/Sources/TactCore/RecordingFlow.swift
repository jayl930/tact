import Foundation

/// The recording lifecycle as a pure state machine. The app's recorder controller feeds it events
/// and performs the effects it returns, so every transition is unit tested without a microphone.
public struct RecordingFlow: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case idle
        case starting
        case recording
        case paused
        case stopping
    }

    public enum Event: Equatable, Sendable {
        case startRequested
        case started
        case startFailed(String)
        case pauseRequested
        case resumeRequested
        case stopRequested
        /// No source delivers audio any more, or it can't be saved.
        case captureLost(String)
        case stopped
    }

    public enum Effect: Equatable, Sendable {
        case startCapture
        case pauseCapture
        case resumeCapture
        case stopCapture
        case notify(String)
        case finishRecording
    }

    public private(set) var state: State = .idle

    public init() {}

    public mutating func send(_ event: Event) -> [Effect] {
        switch (state, event) {
        case (.idle, .startRequested):
            state = .starting
            return [.startCapture]
        case (.starting, .started):
            state = .recording
            return []
        case (.starting, .startFailed(let message)):
            state = .idle
            return [.notify(message), .finishRecording]
        case (.recording, .pauseRequested):
            state = .paused
            return [.pauseCapture]
        case (.paused, .resumeRequested):
            state = .recording
            return [.resumeCapture]
        case (.recording, .stopRequested), (.paused, .stopRequested), (.starting, .stopRequested):
            state = .stopping
            return [.stopCapture]
        case (.recording, .captureLost(let message)), (.paused, .captureLost(let message)), (.starting, .captureLost(let message)):
            // Keep what was captured: stop and queue it, and tell the user.
            state = .stopping
            return [.notify(message), .stopCapture]
        case (.stopping, .stopped):
            state = .idle
            return [.finishRecording]
        default:
            return []
        }
    }

    public var isActive: Bool { state != .idle }
}
