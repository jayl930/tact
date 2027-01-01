import Foundation
import TactCore

/// Who is in the shown meeting. For a saved meeting a change is kept with the meeting, so the next time it
/// is recorded the same people are there; people come and go in recurring meetings.
extension PopoverModel {
    var attendeeIDs: [UUID] {
        get { draft.attendeeIDs }
        set {
            defer { tellRecorder() }
            guard var meeting else {
                newAttendees = newValue
                newOthers = OtherPeople.kept(newOthers, with: newValue.count)
                return
            }
            // The user is never on the picker; keep them if an older list had them.
            let me = meeting.attendeeIDs.filter { app.library.person($0)?.isMe == true }
            meeting.attendeeIDs = newValue + me
            meeting.others = OtherPeople.kept(meeting.others, with: newValue.count)
            SaveTrouble.telling { try app.library.update(meeting) }
        }
    }

    /// How many come besides them, as `Meeting.others`.
    var others: Int? {
        get { draft.others }
        set {
            defer { tellRecorder() }
            guard var meeting else {
                newOthers = newValue
                return
            }
            meeting.others = newValue
            SaveTrouble.telling { try app.library.update(meeting) }
        }
    }
}
