import Foundation

/// How a recording ended, as its row in the library gets it. A full disk may be what ended it, and then the library
/// takes it only later: so it is settled at Stop, and doesn't depend on when it is written.
public struct RecordingEnd: Equatable, Sendable {
    public var at: Date
    /// Seconds of audio, without the pauses.
    public var duration: Double
    public var pauses: [RecordingPause]
    /// Seconds of sound that the Mac played, as `Recording.settleMode` takes them.
    public var longSound: Double?
    public var allSound: Double?
    public var timing: TranscriptionTiming
    private var refiling: Refiling?

    private struct Refiling: Equatable, Sendable {
        var answer: MeetingAnswer
        var lastTitle: String
    }

    public init(at: Date = Date(), duration: Double, pauses: [RecordingPause], longSound: Double? = nil, allSound: Double? = nil,
                timing: TranscriptionTiming) {
        self.at = at
        self.duration = duration
        self.pauses = pauses
        self.longSound = longSound
        self.allSound = allSound
        self.timing = timing
    }

    /// It became another meeting, or got other people or settings, since its row was last written. `lastTitle` as for
    /// `Recording.refile`.
    public mutating func refile(as answer: MeetingAnswer, lastTitle: String) {
        refiling = Refiling(answer: answer, lastTitle: lastTitle)
    }

    /// What the recording is from now on. The meeting or the folder it was given may have been deleted since: then it
    /// has none, and the library takes it all the same.
    @MainActor
    public func applied(to recording: Recording, in library: Library) -> Recording {
        var end = self
        if let answer = refiling?.answer {
            end.refiling?.answer.meetingID = library.meetings.first { $0.id == answer.meetingID }?.id
            end.refiling?.answer.folderID = library.folder(answer.folderID)?.id
        }
        return end.applied(to: recording)
    }

    func applied(to recording: Recording) -> Recording {
        var recording = recording
        if let refiling {
            recording.refile(as: refiling.answer, lastTitle: refiling.lastTitle)
        }
        recording.settleMode(long: longSound, all: allSound)
        recording.duration = duration
        recording.endedAt = at
        recording.pauses = pauses
        let (status, reason) = QueuePolicy.statusAfterRecording(timing: timing)
        recording.status = status
        recording.waitReason = reason
        return recording
    }
}
