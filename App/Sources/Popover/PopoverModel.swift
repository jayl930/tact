import AppKit
import DesignSystem
import AVFoundation
import Observation
import SwiftUI
import TactCore

/// State of the quick launcher: which meeting is shown and any one-off changes to its tiles.
@MainActor
@Observable
final class PopoverModel {
    enum TileKind: CaseIterable {
        case mode, language, folder
    }

    private struct Override: Equatable {
        var mode: MeetingMode?
        var language: String?
        var place: SavePlace?
    }

    let app: AppModel
    /// The saved meeting shown, or nil for "New meeting". Not its position, which changes when meetings
    /// are reordered or deleted.
    private var meetingID: UUID?
    /// +1 when moving forward, −1 back: which way the meeting and its tile values slide.
    private(set) var direction = 1
    var pickerShown = false
    /// The popover has come in: false while the panel is ordered out, so each opening starts from
    /// the same small, see-through state (PopoverRoot).
    var isOpen = false
    var newAttendees: [UUID] = []
    /// What the new meeting is called; "Meeting" when left empty.
    var newTitle = ""
    private var overrides: [UUID?: Override] = [:]
    /// What Record cleared for the next meeting, given back if the recording doesn't start.
    private struct Cleared {
        var meetingID: UUID?
        var override: Override?
        var title: String
        var attendees: [UUID]
    }
    private var cleared: Cleared?
    /// Record was pressed before macOS was asked about the mic: the popover asks first, in place.
    private(set) var asksForMicrophone = false
    /// Opens the popover again, after the system's mic question took it away.
    @ObservationIgnored var reopen: (() -> Void)?
    @ObservationIgnored private var lastSwipe = Date.distantPast

    init(app: AppModel) {
        self.app = app
        meetingID = app.library.meetings.first?.id
        app.recorder.onStartFailed = { [weak self] in self?.restoreCleared() }
    }

    /// Record failed to start, so the tiles show what was picked for it again, not the meeting's own.
    private func restoreCleared() {
        guard let cleared else {
            return
        }
        overrides[cleared.meetingID] = cleared.override
        if cleared.meetingID == nil {
            newTitle = cleared.title
            newAttendees = cleared.attendees
        }
        self.cleared = nil
    }

    private var meetings: [Meeting] { app.library.meetings }
    /// Saved meetings, then "New meeting".
    var count: Int { meetings.count + 1 }
    var index: Int { meetings.firstIndex { $0.id == meetingID } ?? meetings.count }
    var isNew: Bool { meeting == nil }
    var meeting: Meeting? { meetings.first { $0.id == meetingID } }

    func prepare() {
        app.models.refresh()
        app.access.refresh()
        if meetingID != nil, meeting == nil {
            meetingID = meetings.first?.id
        }
        pickerShown = false
    }

    func move(by step: Int) {
        show((index + step + count) % count, direction: step >= 0 ? 1 : -1)
    }

    func goToNew() {
        show(count - 1, direction: 1)
    }

    /// Slides there, whether it came from a button, an arrow key or a swipe.
    private func show(_ index: Int, direction: Int) {
        slide(direction) { [self] in
            meetingID = meetings.indices.contains(index) ? meetings[index].id : nil
            pickerShown = false
        }
    }

    /// Makes `change` with everything sliding `direction`. A name or value that leaves goes the way it
    /// was last drawn with, so when the direction turns round the popover is drawn once with the new
    /// one first; otherwise after → the old name left the wrong way on ←, over the new one.
    private func slide(_ direction: Int, _ change: @escaping @MainActor @Sendable () -> Void) {
        guard direction != self.direction else {
            withAnimation(Motion.cycle, change)
            return
        }
        self.direction = direction
        DispatchQueue.main.async {
            withAnimation(Motion.cycle, change)
        }
    }

    // MARK: Tiles

    var modes: [MeetingMode] { MeetingMode.allCases }
    var languages: [String] { Languages.supported }
    var folders: [Folder] { app.library.folders }

    var draft: LaunchDraft {
        let key = meeting?.id
        let override = overrides[key] ?? Override()
        let mode = override.mode ?? meeting?.mode ?? .inPerson
        let language = Languages.offered(override.language ?? meeting?.language ?? languages[0])
        // One picked here, unless it was taken off the list since.
        let folder = override.place == .tact ? nil : app.library.folder(override.place?.folderID)?.id ?? usualFolderID
        return LaunchDraft(
            meetingID: meeting?.id,
            title: meeting?.name ?? newTitleOrDefault,
            mode: mode,
            language: language,
            folderID: folder,
            attendeeIDs: meeting.map { app.library.attendees(of: $0).map(\.id) } ?? newAttendees
        )
    }

    private var newTitleOrDefault: String {
        let typed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        // Read when Record is pressed, so the time of day is the start's.
        return typed.isEmpty ? AppLanguage.current.untitledMeeting(Date()) : typed
    }

    /// Where the shown meeting is saved unless its tile was changed.
    private var usualFolderID: Folder.ID? {
        app.library.folder(meeting == nil ? app.settings.transcriptFolderID : meeting?.folderID)?.id
    }

    /// Tact, then each folder: what a click on the third tile goes through.
    var places: [SavePlace] { [.tact] + folders.map { .folder($0.id) } }

    /// A folder just added from the tile.
    func pick(_ folder: Folder) {
        overrides[meeting?.id, default: Override()].place = .folder(folder.id)
    }

    /// Who is in the shown meeting. For a saved meeting the change is kept with the meeting, so the
    /// next time it is recorded the same people are there; people come and go in recurring meetings.
    var attendeeIDs: [UUID] {
        get { draft.attendeeIDs }
        set {
            guard var meeting else {
                newAttendees = newValue
                return
            }
            // The user is never on the picker; keep them if an older list had them.
            let me = meeting.attendeeIDs.filter { app.library.person($0)?.isMe == true }
            meeting.attendeeIDs = newValue + me
            try? app.library.update(meeting)
        }
    }

    /// A click on a tile: its next value, always sliding forward, round and round.
    func step(_ tile: TileKind) {
        slide(1) { [self] in cycle(tile, by: 1) }
    }

    func cycle(_ tile: TileKind, by step: Int) {
        let key = meeting?.id
        var override = overrides[key] ?? Override()
        let current = draft
        switch tile {
        case .mode:
            override.mode = Self.step(modes, from: current.mode, by: step)
        case .language:
            override.language = Self.step(languages, from: current.language, by: step)
        case .folder:
            let place = Self.step(places, from: SavePlace(app.library.folder(current.folderID)), by: step)
            // Back where it started is no change: a later one in Settings or the meeting counts again.
            override.place = place == SavePlace(app.library.folder(usualFolderID)) ? nil : place
        }
        overrides[key] = override
    }

    /// The shown meeting's tile was changed for this recording only; the meeting itself keeps its own.
    func isChangedForNow(_ tile: TileKind) -> Bool {
        guard let meeting, let override = overrides[meeting.id] else {
            return false
        }
        let draft = draft
        switch tile {
        case .mode: return override.mode != nil && draft.mode != meeting.mode
        case .language: return override.language != nil && draft.language != Languages.offered(meeting.language)
        case .folder: return override.place != nil && draft.folderID != usualFolderID
        }
    }

    private static func step<T: Equatable>(_ list: [T], from value: T, by step: Int) -> T? {
        guard !list.isEmpty else {
            return nil
        }
        let i = list.firstIndex(of: value) ?? 0
        return list[(i + step + list.count) % list.count]
    }

    // MARK: Recording

    /// The models are installed; until then Record sends people to the setup guide.
    var isSetUp: Bool {
        app.models.isReady(modelID: app.settings.modelID)
    }

    /// False when something has to be set up first; the popover says what.
    @discardableResult
    func toggleRecording() -> Bool {
        let recorder = app.recorder
        if recorder.isRecording {
            recorder.stop()
            return true
        }
        guard isSetUp else {
            return false
        }
        // macOS asks only once, in a window of its own that closes the popover. Say why first.
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            // In the popover's own animation, so its bottom edge moves with the card instead of first.
            withAnimation(Motion.fold) { asksForMicrophone = true }
            return false
        }
        asksForMicrophone = false
        // The popover shows `recorder.active` from here on, so the next meeting can start clean.
        cleared = Cleared(meetingID: meeting?.id, override: overrides[meeting?.id], title: newTitle, attendees: newAttendees)
        recorder.start(draft)
        overrides[meeting?.id] = nil
        if isNew {
            newTitle = ""
            newAttendees = []
        }
        return true
    }

    /// Records a meeting in another app: online, unless it is a hybrid one. The popover opens instead
    /// when something has to be allowed first, with that meeting shown.
    func recordCall(in id: UUID?) {
        guard !app.recorder.isRecording else {
            return
        }
        meetingID = meetings.first { $0.id == id }?.id
        if draft.mode == .inPerson {
            overrides[meetingID, default: Override()].mode = .online
        }
        app.access.refresh()
        if app.access.systemAudio != .allowed || !toggleRecording() {
            reopen?()
        }
    }

    /// Shows macOS's question; once allowed, records right away and opens the popover again.
    func allowMicrophone() {
        Task {
            let allowed = await AVCaptureDevice.requestAccess(for: .audio)
            app.access.refresh()
            asksForMicrophone = false
            if allowed, toggleRecording() {
                reopen?()
            }
        }
    }

    // MARK: Keyboard and trackpad

    /// Returns true when the event was used.
    func handle(_ event: NSEvent) -> Bool {
        // Arrows belong to a text field that is being typed in (the title, the people search).
        if let editor = event.window?.firstResponder as? NSTextView, editor.isFieldEditor {
            return false
        }
        guard !app.recorder.isRecording else {
            return false
        }
        switch event.type {
        case .keyDown where !pickerShown:
            switch event.keyCode {
            case 123: move(by: -1); return true
            case 124: move(by: 1); return true
            default: return false
            }
        case .scrollWheel:
            let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? -event.scrollingDeltaX : 0
            // One swipe is one meeting, however far it glides on.
            guard abs(delta) > 8, event.momentumPhase.isEmpty, Date().timeIntervalSince(lastSwipe) > Motion.cycleSeconds else {
                return delta != 0
            }
            lastSwipe = Date()
            move(by: delta > 0 ? 1 : -1)
            return true
        default:
            return false
        }
    }
}
