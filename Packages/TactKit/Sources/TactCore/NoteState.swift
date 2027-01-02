import Foundation
import TactEngineKit

/// What a note says and is called, and the voices learned from it, at one moment: what Edit › Undo goes back to.
public struct NoteState: Equatable, Sendable {
    public let id: Recording.ID
    public let title: String
    public let result: MeetingResult?
    public let clips: [VoiceClip]
}

/// A change to a note can't be taken back: it was transcribed again or changed otherwise since, or is gone.
public struct NoteChanged: Error {}

extension ProcessingQueue {
    public func noteState(_ id: Recording.ID) -> NoteState? {
        library.recording(id).map { recording in
            NoteState(id: id, title: recording.title, result: recording.result, clips: library.voiceClips.filter { $0.recordingID == id })
        }
    }

    /// Goes back to `state`, from `left`, which is how the change left the note. Only what the change touched, its
    /// title or its text and speakers, goes back and has to be as it was left, and a text isn't put back while a new
    /// one is on its way. Its files follow.
    public func put(back state: NoteState, from left: NoteState, languageName: String) throws {
        let (changesTitle, changesResult) = (state.title != left.title, state.result != left.result)
        guard let recording = library.recording(state.id), !changesTitle || recording.title == left.title,
              !changesResult || recording.result == left.result && recording.status != .queued && recording.status != .processing else {
            throw NoteChanged()
        }
        if changesTitle {
            try rename(state.id, to: state.title, languageName: languageName)
        }
        guard changesResult, let result = state.result else {
            return
        }
        let (gone, back) = voices(of: state, from: left, in: result, hasAudio: !recording.audioDeleted)
        try library.update(state.id, removing: gone, adding: back) { $0.result = result }
        export(state.id, languageName: languageName)
        onChange?(state.id, false)
    }

    /// What the change did to the voices learned from the note is taken back too: a sample it brought goes, one it took
    /// comes back, unless there is another of that person by now. One that was learned since for someone who isn't in
    /// the note any more was another's voice. Without the audio it can't be learned again, so then it stays, as
    /// when a speaker is named otherwise (`VoiceTeacher.named`).
    private func voices(of state: NoteState, from left: NoteState, in result: MeetingResult,
                        hasAudio: Bool) -> (gone: [VoiceClip], back: [VoiceClip]) {
        let named = Set(result.speakers.compactMap(\.personID))
        let learned = library.voiceClips.filter { $0.recordingID == state.id }
        let gone = learned.filter { clip in
            !state.clips.contains(clip) && (left.clips.contains(clip) || hasAudio && !named.contains(clip.personID))
        }
        var known = Set(learned.filter { !gone.contains($0) }.map(\.personID))
        let back = state.clips.filter { clip in
            !left.clips.contains(clip) && library.person(clip.personID) != nil && known.insert(clip.personID).inserted
        }
        return (gone, back)
    }
}
