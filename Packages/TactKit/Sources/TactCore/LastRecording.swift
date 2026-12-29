import Foundation

/// The recording the popover shows under Record: the last one saved, until its transcript has been looked
/// at or the next recording starts.
public struct LastRecording: Equatable, Sendable {
    public private(set) var id: Recording.ID?

    public init(id: Recording.ID? = nil) {
        self.id = id
    }

    /// Stop saved a recording.
    public mutating func saved(_ id: Recording.ID) {
        self.id = id
    }

    /// Record was pressed again.
    public mutating func nextStarted() {
        id = nil
    }

    /// The recording is in front of the user. One that is still to be transcribed stays: how that goes is
    /// what it is shown for.
    public mutating func opened(_ recording: Recording) {
        guard recording.id == id, recording.status == .done || recording.status == .failed else {
            return
        }
        id = nil
    }
}
