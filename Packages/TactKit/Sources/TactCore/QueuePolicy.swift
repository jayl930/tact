import Foundation
import TactEngineKit

/// When transcription starts after a recording stops.
public enum TranscriptionTiming: String, Codable, Sendable, CaseIterable {
    case immediately
    case onReturn
    case manual

    public func title(_ language: AppLanguage) -> String {
        switch self {
        case .immediately: language.pick("Immediately", "즉시")
        case .onReturn: language.pick("On return", "복귀 후")
        case .manual: language.pick("Manual", "수동")
        }
    }
}

/// Pure decisions for the processing queue, so they can be tested with a fake clock.
public enum QueuePolicy {
    public static let maxAttempts = 3

    /// Status for a recording that just finished.
    public static func statusAfterRecording(timing: TranscriptionTiming) -> (Recording.Status, Recording.WaitReason?) {
        switch timing {
        case .immediately: (.queued, nil)
        case .onReturn: (.waiting, .onReturn)
        case .manual: (.waiting, .manual)
        }
    }

    /// The oldest queued recording that is due, and isn't one of those left out.
    public static func next(in recordings: [Recording], now: Date, except leftOut: Set<Recording.ID> = []) -> Recording? {
        recordings
            .filter { $0.status == .queued && ($0.nextAttemptAt ?? .distantPast) <= now && !leftOut.contains($0.id) }
            .min { $0.startedAt < $1.startedAt }
    }

    /// After a failed attempt: retry with backoff, or give up and wait for the user. One that already
    /// had a transcript keeps it and is simply done again.
    /// `final` errors (audio that can't be read) fail at once: another try would fail the same way.
    public static func afterFailure(_ recording: Recording, error: String, final: Bool = false, now: Date) -> Recording {
        var copy = recording
        copy.lastError = error
        if final || recording.attempts >= maxAttempts {
            copy.status = recording.transcribed ? .done : .failed
            copy.nextAttemptAt = nil
            if recording.transcribed {
                copy.lastError = Recording.againErrorPrefix + error
            }
        } else {
            copy.status = .queued
            copy.nextAttemptAt = now.addingTimeInterval(30 * pow(4, Double(recording.attempts - 1)))
        }
        return copy
    }

    /// Why a transcript stays though the recording was transcribed again: the new one lacks what can't be had back,
    /// a side of the conversation or the names the user gave. Nil when the new one can take its place. `people`
    /// are the ones there are, since a name can be of someone who was deleted.
    static func reasonToKeep(_ old: MeetingResult, over new: MeetingResult, people: Set<Person.ID>) -> EngineError? {
        if let missing = new.missingTrack, old.segments.contains(where: { $0.track == missing }) {
            return .unreadableAudio
        }
        let isNamed = old.speakers.contains { speaker in
            speaker.named == true && speaker.personID.map { people.contains($0) } == true
        }
        return new.speakersFailed == true && isNamed ? .failed("Couldn't tell the voices apart.") : nil
    }

    /// After launch, anything that was mid-flight goes back to the queue.
    public static func recoverAfterLaunch(_ recording: Recording) -> Recording? {
        var copy = recording
        switch recording.status {
        case .processing:
            // Tact quit mid-job. That attempt didn't fail, so it doesn't count.
            copy.status = .queued
            copy.attempts = max(0, recording.attempts - 1)
            return copy
        case .recording:
            // The app quit while recording. Keep whatever audio exists, but let the user decide.
            copy.status = .waiting
            copy.waitReason = .manual
            copy.lastError = "Tact quit while recording."
            // Nobody counted what the Mac played: keep its track. The app looks into the file afterwards.
            if copy.mode == .auto {
                copy.mode = copy.hasSystemTrack ? .online : .inPerson
            }
            return copy
        default:
            return nil
        }
    }
}
