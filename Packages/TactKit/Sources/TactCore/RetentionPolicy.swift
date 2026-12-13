import Foundation

/// When recorded audio and leftover audio folders can be deleted.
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
