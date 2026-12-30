import Foundation
import TactEngineKit

/// How many voices each track can have, from who is listed and how many others the user said would come.
enum SpeakerCount {
    /// `listed` and `others` leave the user out. Without a number the voices alone tell, so nothing is bound.
    static func bound(_ tracks: [Track], mode: MeetingMode, surelyOnline: Bool, listed: Int, others: Int?) -> [Track] {
        guard let others else {
            return tracks
        }
        // The user and one other person on a call: `VoiceJoining.joinCall` settles that better by itself.
        if surelyOnline, listed == 1, others == 0 {
            return tracks
        }
        let remote = listed + others
        return tracks.map { track in
            var track = track
            if surelyOnline {
                // Others may sit beside the user, unless nobody else came.
                track.speakers = track.kind == .system ? bounds(least: others, most: remote) : others == 0 ? bounds(most: 1) : nil
            } else if mode == .inPerson, tracks.count == 1 {
                track.speakers = bounds(least: others, most: remote + 1)
            } else {
                // In a hybrid meeting the user can be heard on either side.
                let hasUser = track.kind == .mic || tracks.count == 1 || mode == .hybrid
                track.speakers = bounds(most: hasUser ? remote + 1 : remote)
            }
            return track
        }
    }

    private static func bounds(least: Int = 0, most: Int) -> SpeakerBounds {
        let most = max(1, most)
        return SpeakerBounds(least: least > 0 ? min(least, most) : nil, most: most)
    }
}

extension Library {
    /// The people listed for a recording, without the user.
    private func listed(in recording: Recording) -> Int {
        expectedPeople(in: recording).filter { $0 != me }.count
    }

    /// How many come besides the people listed, or nil when the voices tell.
    func others(in recording: Recording) -> Int? {
        AttendeeLimit.others(recording.others, with: listed(in: recording))
    }

    /// Online because the user or the saved meeting said so, not because Automatic guessed it.
    func isSurelyOnline(_ recording: Recording) -> Bool {
        let meeting = meetings.first { $0.id == recording.meetingID }
        return recording.mode == .online && recording.hasSystemTrack && (recording.modePicked == true || meeting?.mode == .online)
    }

    /// Its tracks, with how many voices each can have.
    func boundedTracks(of recording: Recording) -> [Track] {
        SpeakerCount.bound(recording.tracks, mode: recording.mode, surelyOnline: isSurelyOnline(recording),
                           listed: listed(in: recording), others: others(in: recording))
    }
}
