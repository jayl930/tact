import Foundation

/// When transcription starts after a recording stops.
public enum TranscriptionTiming: String, Codable, Sendable, CaseIterable {
    case immediately
    case onReturn
    case manual

    public func title(_ language: AppLanguage) -> String {
        switch self {
        case .immediately: language.pick("Immediately", "바로 변환")
        case .onReturn: language.pick("On return", "돌아오면 변환")
        case .manual: language.pick("Manual", "직접 변환")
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

    /// The oldest queued recording that is due.
    public static func next(in recordings: [Recording], now: Date) -> Recording? {
        recordings
            .filter { $0.status == .queued && ($0.nextAttemptAt ?? .distantPast) <= now }
            .min { $0.startedAt < $1.startedAt }
    }

    /// After a failed attempt: retry with backoff, or give up and wait for the user.
    /// `final` errors (audio that can't be read) fail at once: another try would fail the same way.
    public static func afterFailure(_ recording: Recording, error: String, final: Bool = false, now: Date) -> Recording {
        var copy = recording
        copy.lastError = error
        if final || recording.attempts >= maxAttempts {
            copy.status = .failed
            copy.nextAttemptAt = nil
        } else {
            copy.status = .queued
            copy.nextAttemptAt = now.addingTimeInterval(30 * pow(4, Double(recording.attempts - 1)))
        }
        return copy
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
            return copy
        default:
            return nil
        }
    }
}

public enum RetentionPolicy {
    /// Recordings whose audio should be deleted now. Audio is kept until a transcript exists.
    public static func expiredAudio(in recordings: [Recording], keepDays: Int?, now: Date) -> [Recording] {
        guard let keepDays else {
            return []
        }
        let cutoff = now.addingTimeInterval(-Double(keepDays) * 86_400)
        return recordings.filter { !$0.audioDeleted && $0.status == .done && $0.startedAt < cutoff }
    }
}
