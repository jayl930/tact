import Foundation
import GRDB
import TactEngineKit

/// The voices Tact learned. Each clip holds a long list of numbers as text, so a change to one recording's clips
/// changes those in `voiceClips` instead of reading everyone's again.
extension Library {
    /// Takes back what was learned of a person's voice from one transcript: it was someone else.
    public func forgetVoice(of person: Person.ID, from recording: Recording.ID) throws {
        _ = try db.write { db in
            try VoiceClip.filter(Column("personID") == person && Column("recordingID") == recording).deleteAll(db)
        }
        reload(VoiceClip.databaseTableName)
    }

    /// Brings `voiceClips` in line with clips that were deleted and ones that were saved, given as they are stored.
    func followVoices(removing gone: [VoiceClip], adding saved: [VoiceClip]) {
        guard !gone.isEmpty || !saved.isEmpty else {
            return
        }
        let moved = Set((gone + saved).map(\.id))
        var clips = voiceClips.filter { !moved.contains($0.id) }
        for clip in saved {
            let place = clips.firstIndex { $0.createdAt < clip.createdAt } ?? clips.endIndex
            clips.insert(clip, at: place)
        }
        voiceClips = clips
    }

    /// A recording was deleted: what was learned from it stays, without the link to it (ON DELETE SET NULL).
    func unlinkVoices(from recording: Recording.ID) {
        guard voiceClips.contains(where: { $0.recordingID == recording }) else {
            return
        }
        voiceClips = voiceClips.map { clip in
            var clip = clip
            if clip.recordingID == recording {
                clip.recordingID = nil
            }
            return clip
        }
    }

    public func clips(of person: Person.ID) -> [VoiceClip] {
        voiceClips.filter { $0.personID == person }
    }

    /// How well Tact knows this person's voice, from the seconds of speech it learned.
    public func voiceStrength(of person: Person.ID) -> VoiceStrength {
        VoiceStrength(seconds: clips(of: person).reduce(0) { $0 + $1.duration })
    }

    /// True once this person's voice was learned from this transcript.
    public func learnedVoice(of person: Person.ID, from recording: Recording.ID) -> Bool {
        voiceClips.contains { $0.personID == person && $0.recordingID == recording }
    }

    /// One voiceprint per person and embedding model: the mean of their clips, longer ones counting more.
    public var voiceprints: [Voiceprint] {
        let grouped = Dictionary(grouping: voiceClips) { "\($0.personID)|\($0.embeddingModelID)" }
        return grouped.values.compactMap { clips in
            guard let first = clips.first,
                  let mean = VoiceMatching.weightedMean(clips.map(\.embedding), weights: clips.map(\.duration)) else {
                return nil
            }
            return Voiceprint(personID: first.personID, embedding: mean, embeddingModelID: first.embeddingModelID)
        }
    }
}
