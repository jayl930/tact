import SwiftUI
import TactCore

/// The cards over the recorder: until Stop they say which meeting it is that is being recorded, who is
/// there, and its mode, its language and where it is saved.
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
            newOthers = draft.others
        }
        // What was picked for this recording stays with the meeting it was picked for. Another one brings
        // its own mode, language and folder.
        overrides[draft.meetingID] = Override(mode: draft.mode, language: draft.language,
                                              place: SavePlace(app.library.folder(draft.folderID)))
    }

    /// The recording under way has the mic alone: in another mode it would seem to have the other side too.
    /// Every card keeps the mode it started in.
    var isModeFixed: Bool {
        if case .recording = role {
            return !app.recorder.takesMacSound
        }
        return false
    }

    /// The popover opens again over the recording. A name it was given in the window meanwhile is on the card.
    func opened() {
        prepare()
        if meeting == nil, let name = app.recorder.nameFromWindow {
            typedTitle = AppLanguage.isUntitledMeeting(name) ? "" : name
        }
        joinRow()
        isOpen = true
    }

    /// The recorder has grown and nothing moves: "New meeting" takes its place in the row, where it looks the
    /// same, and can be swiped away with the others.
    func joinRow() {
        if newLiesOver, app.recorder.state != .stopping {
            atOnce { newLiesOver = false }
        }
    }

    /// Stop was pressed: "New meeting" lies over the row again, as it will in the popover's own cards. The
    /// picker closes a turn later, on the card that is there to fold.
    func leaveRow() {
        guard meeting == nil, isOpen else {
            closePicker()
            return
        }
        atOnce { newLiesOver = true }
        DispatchQueue.main.async { [weak self] in
            self?.closePicker()
        }
    }

    func atOnce(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }

    /// Stop came before the mic gave any sound, so there is no recording: the popover's card says what its card
    /// said, also where that was changed since Record.
    func takeOver(_ cards: PopoverModel) {
        if cards.meeting == nil {
            newTitle = cards.newTitle
            newAttendees = cards.newAttendees
            newOthers = cards.newOthers
        }
        // What is the same still follows the meeting and Settings.
        let (own, last) = (draft, cards.draft)
        var override = overrides[meeting?.id] ?? Override()
        if last.mode != own.mode {
            override.mode = last.mode
        }
        if last.language != own.language {
            override.language = last.language
        }
        if last.folderID != own.folderID {
            override.place = SavePlace(app.library.folder(last.folderID))
        }
        overrides[meeting?.id] = override
    }

    /// The cards the keyboard is for, and a folder just added.
    var frontCards: PopoverModel { question ?? recorded ?? self }

    /// What the recording is put away as. The people of its meeting may have been changed in the window
    /// since. One whose meeting was deleted keeps its name and people, as any recording does, and its folder unless
    /// that is gone too.
    var finalDraft: LaunchDraft {
        guard meeting == nil, var last = app.recorder.active, last.meetingID != nil else {
            return draft
        }
        last.meetingID = nil
        last.folderID = app.library.folder(last.folderID)?.id
        return last
    }
}
