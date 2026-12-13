import Foundation

/// When transcription starts after a recording stops.
public enum TranscriptionTiming: String, Codable, Sendable, CaseIterable {
    case immediately
    case onReturn
    case manual

    /// English in both languages.
    public var title: String {
        switch self {
        case .immediately: "Immediately"
        case .onReturn: "On return"
        case .manual: "Manual"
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

    /// After a failed attempt: retry with backoff, or give up and wait for the user. One that already
    /// had a transcript keeps it and is simply done again.
    /// `final` errors (audio that can't be read) fail at once: another try would fail the same way.
    public static func afterFailure(_ recording: Recording, error: String, final: Bool = false, now: Date) -> Recording {
        var copy = recording
        copy.lastError = error
        if final || recording.attempts >= maxAttempts {
            copy.status = recording.result == nil ? .failed : .done
            copy.nextAttemptAt = nil
            if recording.result != nil {
                copy.lastError = Recording.againErrorPrefix + error
            }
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
    /// Recordings whose audio should be deleted now. Audio is kept until a transcript exists. An
    /// uploaded file counts from when it was added, not from when it was recorded.
    public static func expiredAudio(
        in recordings: [Recording],
        keepDays: Int?,
        now: Date,
        addedAt: (Recording) -> Date? = { _ in nil }
    ) -> [Recording] {
        guard let keepDays else {
            return []
        }
        let cutoff = now.addingTimeInterval(-Double(keepDays) * 86_400)
        return recordings.filter { !$0.audioDeleted && $0.status == .done && max($0.startedAt, addedAt($0) ?? $0.startedAt) < cutoff }
    }

    /// Audio folders no recording points to: left by a crash in the second between the devices
    /// starting and the recording being saved, or during an upload's copy.
    public static func unusedAudioFolders(_ names: [String], recordings: [Recording]) -> [String] {
        let used = Set(recordings.map { URL(fileURLWithPath: $0.audioDirectory).lastPathComponent })
        return names.filter { UUID(uuidString: $0) != nil && !used.contains($0) }
    }
}
