import Foundation
import TactCore

/// The cards over the recorder: until Stop they say which meeting it is that is being recorded, and who
/// is there.
extension PopoverModel {
    /// The cards of a recording that starts. They lie where the popover's own did, `row`, and "New meeting"
    /// is one of them.
    convenience init(app: AppModel, recording draft: LaunchDraft, over row: MeetingLoop) {
        var row = row
        row.show(draft.meetingID ?? PopoverModel.newCard, in: [PopoverModel.newCard] + app.library.meetings.map(\.id))
        self.init(app: app, role: .recording(draft.mode), loop: row, startedAt: Date())
        if draft.meetingID == nil {
            newTitle = AppLanguage.isUntitledMeeting(draft.title) ? "" : draft.title
            newAttendees = draft.attendeeIDs
        }
        // What was picked for this recording stays with the meeting it was picked for. Another one brings
        // its own language and folder.
        overrides[draft.meetingID] = Override(language: draft.language, place: SavePlace(app.library.folder(draft.folderID)))
    }

    /// The cards the keyboard is for.
    var frontCards: PopoverModel { question ?? recorded ?? self }

    /// What the recording is put away as. The people of its meeting may have been changed in the window
    /// since. One whose meeting was deleted keeps its name and people, as any recording does.
    var finalDraft: LaunchDraft {
        guard meeting == nil, var last = app.recorder.active, last.meetingID != nil else {
            return draft
        }
        last.meetingID = nil
        return last
    }
}
