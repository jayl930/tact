import Foundation

/// The recordings kept with their transcripts and summaries while they are looked at: the last few that were used.
struct WholeRecordings {
    /// This bounds memory: a long meeting's transcript is megabytes. It is enough for the open note and the ones
    /// the user goes back and forth between.
    static let most = 8

    /// The one used last is at the end.
    private var all: [Recording] = []

    /// Finding one is using it.
    mutating func find(_ id: Recording.ID) -> Recording? {
        guard let place = all.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        let recording = all.remove(at: place)
        all.append(recording)
        return recording
    }

    /// Keeps one as it is now. The one that was used longest ago makes room for it.
    mutating func keep(_ recording: Recording) {
        remove(recording.id)
        if all.count >= Self.most {
            all.removeFirst()
        }
        all.append(recording)
    }

    mutating func remove(_ id: Recording.ID) {
        all.removeAll { $0.id == id }
    }
}
