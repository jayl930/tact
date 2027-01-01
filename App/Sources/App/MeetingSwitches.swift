import TactCore

/// The two switches at the top of the popover, live text and Presentation Mode. Each saved meeting keeps
/// its own, and "New meeting" (nil) has its own in the settings. A recording goes by those of the meeting it
/// started as, also when they change while it runs. Views read them straight from the library and the settings.
@MainActor
final class MeetingSwitches {
    private let library: Library
    private let settings: AppSettings
    /// Called after one was changed.
    var onChange: (() -> Void)?

    init(library: Library, settings: AppSettings) {
        self.library = library
        self.settings = settings
    }

    /// A meeting that was deleted while it is recorded goes on as a new one.
    private func meeting(_ id: Meeting.ID?) -> Meeting? {
        id.flatMap { id in library.meetings.first { $0.id == id } }
    }

    func showsLive(in id: Meeting.ID?) -> Bool {
        !settings.liveTextOff && (meeting(id)?.showsLive ?? settings.showsLive)
    }

    func presentation(in id: Meeting.ID?) -> Bool {
        meeting(id)?.presentation ?? settings.presentation
    }

    /// Live text is on somewhere, so the next recording may need it.
    var usesLive: Bool {
        !settings.liveTextOff && (settings.showsLive || library.meetings.contains(where: \.showsLive))
    }

    func setShowsLive(_ isOn: Bool, in id: Meeting.ID?) {
        if var meeting = meeting(id) {
            meeting.showsLive = isOn
            SaveTrouble.telling { try library.update(meeting) }
        } else {
            settings.showsLive = isOn
        }
        onChange?()
    }

    func setPresentation(_ isOn: Bool, in id: Meeting.ID?) {
        if var meeting = meeting(id) {
            meeting.presentation = isOn
            SaveTrouble.telling { try library.update(meeting) }
        } else {
            settings.presentation = isOn
        }
        onChange?()
    }
}
