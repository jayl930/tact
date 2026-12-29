import AppKit
import DesignSystem
import AVFoundation
import Observation
import SwiftUI
import TactCore
import TactEngineKit

/// State of the quick launcher: which meeting is shown and any one-off changes to its settings.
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
    /// The finished recording these cards ask about, nil for the popover's own, which start one.
    let asking: Recording.ID?
    /// The question about the last recording, with cards of its own. See `question`.
    var asked: PopoverModel?
    /// Which card is shown: a saved meeting, by its id, or "New meeting".
    private(set) var loop: MeetingLoop
    /// How far the cards are dragged from their place.
    private(set) var dragged: CGFloat = 0
    /// The pointer is dragging the cards, until its button is up: what is under it then is not clicked.
    private(set) var isDragging = false
    /// The cards are on their way, dragged or by themselves.
    private(set) var isMoving = false
    /// Counts the movements, so one that ends doesn't end the next.
    @ObservationIgnored private var moves = 0
    @ObservationIgnored private var lastMove = Date.distantPast
    var pickerShown = false
    /// The popover has come in: false while the panel is ordered out, so each opening starts from
    /// the same small, see-through state (PopoverRoot).
    var isOpen = false
    var newAttendees: [UUID] = []
    /// What the new meeting is called; "Meeting" when left empty.
    var newTitle = ""
    private var overrides: [UUID?: Override] = [:]
    /// What is picked for the next recording of a meeting, and typed for a new one.
    private struct Picks {
        var meetingID: UUID?
        var override: Override?
        var title: String
        var attendees: [UUID]
    }
    /// What Record cleared for the next meeting, given back if the recording doesn't start.
    private var cleared: Picks?
    /// A call the card offered to record: what the popover had before, given back unless it is recorded.
    private struct Call {
        var before: MeetingLoop
        var picks: Picks
    }
    /// Until its recording is over, or the popover closes without one.
    private var call: Call?
    /// Record was pressed before macOS was asked about the mic: the popover asks first, in place.
    private(set) var asksForMicrophone = false
    /// macOS's own question is open. It takes the popover away, which is no answer yet.
    @ObservationIgnored private var awaitsMicrophone = false
    /// Opens the popover again, after the system's mic question took it away.
    @ObservationIgnored var reopen: (() -> Void)?
    @ObservationIgnored private var lastSwipe = Date.distantPast

    init(app: AppModel) {
        self.app = app
        asking = nil
        loop = MeetingLoop(shown: app.library.meetings.first?.id)
        app.recorder.onStartFailed = { [weak self] in self?.startFailed() }
        app.recorder.onStopped = { [weak self] in self?.leaveCall() }
        app.recorder.asksAbout = { [weak self] in self?.asks(about: $0) ?? false }
        app.recorder.onAsk = { [weak self] in self?.ask(about: $0) }
    }

    /// The cards of a question about a finished recording. They start as it was recorded.
    init(app: AppModel, asking recording: Recording) {
        self.app = app
        asking = recording.id
        startedAt = recording.startedAt
        loop = MeetingLoop(shown: Self.firstCard(for: recording, in: app))
        isOpen = true
        let isSaved = recording.meetingID != nil
        if !isSaved {
            newTitle = AppLanguage.isUntitledMeeting(recording.title) ? "" : recording.title
            newAttendees = recording.attendeeIDs.filter { app.library.person($0)?.isMe == false }
        }
        let place = SavePlace(app.library.folder(recording.folderID))
        overrides[recording.meetingID] = Override(mode: isSaved ? nil : recording.mode, language: recording.language, place: place)
    }

    private func startFailed() {
        restoreCleared()
        // In the open popover the call can be tried again.
        if !isOpen {
            undoCall()
        }
    }

    /// Record failed to start, so its card shows what was picked for it again, not the meeting's own.
    private func restoreCleared() {
        guard let cleared else {
            return
        }
        putBack(cleared)
        self.cleared = nil
    }

    private var picks: Picks {
        Picks(meetingID: meeting?.id, override: overrides[meeting?.id], title: newTitle, attendees: newAttendees)
    }

    private func putBack(_ picks: Picks) {
        overrides[picks.meetingID] = picks.override
        if picks.meetingID == nil {
            newTitle = picks.title
            newAttendees = picks.attendees
        }
    }

    /// The call isn't recorded: everything is as it was before the card, unless the user went to another
    /// meeting since.
    private func undoCall() {
        guard let call else {
            return
        }
        leaveCall()
        putBack(call.picks)
    }

    /// Shows the meeting that was shown before the call's, unless the user went to another one since.
    private func leaveCall() {
        guard let call else {
            return
        }
        self.call = nil
        if meeting?.id == call.picks.meetingID {
            loop = call.before
        }
    }

    private var meetings: [Meeting] { app.library.meetings }
    /// In a question a new meeting is one of the cards; when recording it is beside them.
    private var meetingIDs: [Meeting.ID] { (asking == nil ? [] : [Self.newCard]) + meetings.map(\.id) }
    /// The cards stand still while a recording runs, unless they are about one that is over.
    private var isLocked: Bool { asking == nil && app.recorder.isRecording }
    /// When the meeting asked about began, for its usual name.
    @ObservationIgnored private var startedAt: Date?
    var hasMeetings: Bool { !meetings.isEmpty }
    /// "New meeting" lies over the cards.
    var isNew: Bool { asking == nil && loop.isNew(in: meetingIDs) }
    var meeting: Meeting? { saved(loop.current(in: meetingIDs)) }

    private func saved(_ id: Meeting.ID?) -> Meeting? {
        id.flatMap { id in meetings.first { $0.id == id } }
    }

    func prepare() {
        app.models.refresh()
        app.access.refresh()
        loop.settle(in: meetingIDs)
        question?.prepare()
        rest()
    }

    /// The popover is gone: the next opening starts with the people picker closed.
    func closed() {
        isOpen = false
        asked?.rest()
        rest()
        if !app.recorder.isRecording, !awaitsMicrophone {
            undoCall()
        }
    }

    /// At once: nothing of what was left open may still fade as the popover comes in again.
    private func rest() {
        var atOnce = Transaction()
        atOnce.disablesAnimations = true
        withTransaction(atOnce) {
            pickerShown = false
            dragged = 0
            isDragging = false
            isMoving = false
        }
    }

    func togglePicker() {
        guard !isLocked, !isDragging else {
            return
        }
        withAnimation(Motion.fold) { pickerShown.toggle() }
    }

    func closePicker() {
        withAnimation(Motion.fold) { pickerShown = false }
    }

    // MARK: Cards

    /// The places in the row of cards that are drawn.
    var cardPlaces: [Int] { loop.places(in: meetingIDs) }

    /// The meeting whose card lies at a place.
    func savedMeeting(at place: Int) -> Meeting? {
        saved(loop.meeting(at: place, in: meetingIDs))
    }

    /// There is another meeting to go to, and nothing in the way of going there.
    var canMove: Bool {
        meetingIDs.count > 1 && !isNew && !pickerShown && !isLocked
    }

    /// The next meeting, or the one before, however it was asked for. "New meeting" goes back to the
    /// one shown before it.
    func move(by step: Int) {
        guard !pickerShown, !isDragging, !isLocked else {
            return
        }
        if isNew {
            withAnimation(Motion.fade) { loop.closeNew() }
        } else if canMove {
            go(by: step)
        }
    }

    /// The +, and the × it turns into: "New meeting" comes in the shown card's place, and leaves it again.
    func toggleNew() {
        guard !app.recorder.isRecording else {
            return
        }
        if pickerShown {
            closePicker()
        }
        withAnimation(Motion.fade) {
            if isNew {
                loop.closeNew()
            } else {
                loop.openNew()
            }
        }
    }

    /// Slides the cards that many places on from where they are now; with 0 they go back to their place.
    private func go(by step: Int) {
        moves += 1
        let move = moves
        lastMove = Date()
        // With Reduce Motion nothing is on its way: the next card is there at once.
        isMoving = Motion.cards != nil
        withAnimation(Motion.cards) {
            loop.step(step, in: meetingIDs)
            dragged = 0
        } completion: { [weak self] in
            if let self, move == moves {
                isMoving = false
            }
        }
    }

    /// The cards follow the pointer. With Reduce Motion they stay, and the next one comes on letting go.
    func drag(to distance: CGFloat) {
        guard canMove else {
            return
        }
        if !isDragging {
            isDragging = true
            moves += 1
            isMoving = Motion.cards != nil
        }
        if isMoving {
            // Caught while they still slide, they come to the pointer from where they are: set at once,
            // they jumped the rest of the way.
            let sliding = Date().timeIntervalSince(lastMove) < Motion.cycleSeconds
            withAnimation(sliding ? Motion.cards : nil) { dragged = distance }
        }
    }

    /// Let go more than 40 pt away the next card takes the place, else the same one goes back to it.
    func drop(at distance: CGFloat) {
        guard isDragging else {
            return
        }
        go(by: abs(distance) > 40 ? (distance < 0 ? 1 : -1) : 0)
        // A button that was under the pointer all the way hears of the same click, now or before this.
        DispatchQueue.main.async { [weak self] in
            self?.isDragging = false
        }
    }

    // MARK: Settings

    var modes: [MeetingMode] { MeetingMode.allCases }
    var languages: [String] { Languages.supported }
    var folders: [Folder] { app.library.folders }

    /// What Record would start with.
    var draft: LaunchDraft { launchDraft(of: meeting) }

    /// The same for any card, nil for "New meeting".
    func launchDraft(of meeting: Meeting?) -> LaunchDraft {
        let override = overrides[meeting?.id] ?? Override()
        let mode = override.mode ?? meeting?.mode ?? .auto
        let language = Languages.offered(override.language ?? meeting?.language ?? SpokenLanguage.auto)
        // One picked here, unless it was taken off the list since.
        let folder = override.place == .tact ? nil : app.library.folder(override.place?.folderID)?.id ?? usualFolderID(of: meeting)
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
        return typed.isEmpty ? AppLanguage.current.untitledMeeting(startedAt ?? Date()) : typed
    }

    /// Where a meeting is saved unless that was changed on its card.
    private func usualFolderID(of meeting: Meeting?) -> Folder.ID? {
        app.library.folder(meeting == nil ? app.settings.transcriptFolderID : meeting?.folderID)?.id
    }

    /// Tact, then each folder: what a click on the third setting goes through.
    var places: [SavePlace] { [.tact] + folders.map { .folder($0.id) } }

    /// A folder just added from the card.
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

    /// A click on a setting: its next value, always sliding forward, round and round.
    func step(_ tile: TileKind) {
        withAnimation(Motion.cycle) { cycle(tile, by: 1) }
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
            override.place = place == SavePlace(app.library.folder(usualFolderID(of: meeting))) ? nil : place
        }
        overrides[key] = override
    }

    /// A setting on this meeting's card was changed for one recording only; the meeting itself keeps its own.
    func isChangedForNow(_ tile: TileKind, of meeting: Meeting?) -> Bool {
        guard let meeting, let override = overrides[meeting.id] else {
            return false
        }
        let draft = launchDraft(of: meeting)
        switch tile {
        case .mode: return override.mode != nil && draft.mode != meeting.mode
        case .language: return override.language != nil && draft.language != Languages.offered(meeting.language)
        case .folder: return override.place != nil && draft.folderID != usualFolderID(of: meeting)
        }
    }

    private static func step<T: Equatable>(_ list: [T], from value: T, by step: Int) -> T? {
        guard !list.isEmpty else {
            return nil
        }
        let i = list.firstIndex(of: value) ?? 0
        return list[(i + step + list.count) % list.count]
    }

    // MARK: Switches

    /// The meeting the two switches at the top are for: the one being recorded, or the shown one.
    private var switchedID: Meeting.ID? {
        if let active = app.recorder.active {
            return active.meetingID
        }
        return meeting?.id
    }

    var offersLive: Bool { !app.settings.liveTextOff }
    var showsLive: Bool { app.switches.showsLive(in: switchedID) }
    var presentation: Bool { app.switches.presentation(in: switchedID) }

    /// Kept with the meeting, like its people; the recording under way follows at once.
    func toggleLive() {
        app.switches.setShowsLive(!showsLive, in: switchedID)
    }

    func togglePresentation() {
        app.switches.setPresentation(!presentation, in: switchedID)
        if presentation, !app.recorder.isRecording {
            app.presentation.askPermission(for: switchedID)
        }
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
        if isDragging {
            isDragging = false
            go(by: 0)
        }
        // Another meeting than the call's was gone to since: this isn't the call.
        if let call, call.picks.meetingID != meeting?.id {
            undoCall()
        }
        // The popover shows `recorder.active` from here on, so the next meeting can start clean.
        cleared = picks
        dropQuestion()
        recorder.start(draft)
        overrides[meeting?.id] = nil
        if isNew {
            newTitle = ""
            newAttendees = []
            // What was typed before the call is still for the user's own next new meeting.
            if let call {
                putBack(call.picks)
            }
        }
        return true
    }

    /// Shows an empty new meeting for the next recording alone: what was there is back after it.
    func showNewForNow() {
        undoCall()
        let before = loop
        loop.show(nil, in: meetingIDs)
        call = Call(before: before, picks: picks)
        putBack(Picks(meetingID: nil, override: nil, title: "", attendees: []))
    }

    /// Records a meeting in another app: online, unless it is a hybrid one. The popover opens instead
    /// when something has to be allowed first, with that meeting shown.
    func recordCall(in id: UUID?) {
        guard !app.recorder.isRecording else {
            return
        }
        undoCall()
        let before = loop
        loop.show(id, in: meetingIDs)
        call = Call(before: before, picks: picks)
        if isNew {
            putBack(Picks(meetingID: nil, override: nil, title: "", attendees: []))
        }
        if !draft.mode.needsSystemAudio {
            overrides[meeting?.id, default: Override()].mode = .online
        }
        app.access.refresh()
        if app.access.systemAudio != .allowed || !toggleRecording() {
            reopen?()
        }
    }

    /// Shows macOS's question; once allowed, records right away and opens the popover again.
    func allowMicrophone() {
        guard !awaitsMicrophone else {
            return
        }
        awaitsMicrophone = true
        Task {
            let allowed = await AVCaptureDevice.requestAccess(for: .audio)
            awaitsMicrophone = false
            app.access.refresh()
            // Record may have been pressed another way meanwhile: this must not stop that.
            if asksForMicrophone, !app.recorder.isRecording {
                asksForMicrophone = false
                if allowed, toggleRecording() {
                    reopen?()
                }
            }
            // The popover closed for the question, and nothing came of it.
            if !isOpen, !app.recorder.isRecording {
                undoCall()
            }
        }
    }

}

// MARK: - Keyboard and trackpad

extension PopoverModel {

    /// Returns true when the event was used.
    func handle(_ event: NSEvent) -> Bool {
        // Arrows belong to a text field that is being typed in (the title, the people search).
        if let editor = event.window?.firstResponder as? NSTextView, editor.isFieldEditor {
            return false
        }
        if let question {
            return question.handle(event)
        }
        guard !isLocked else {
            return false
        }
        switch event.type {
        case .keyDown where !pickerShown:
            guard let step = [123: -1, 124: 1][event.keyCode] else {
                return false
            }
            // A key held down goes on card by card, not faster than they can be followed.
            if !event.isARepeat || Date().timeIntervalSince(lastMove) > Motion.cycleSeconds / 2 {
                move(by: step)
            }
            return true
        // The people picker scrolls its own grid.
        case .scrollWheel where !pickerShown:
            let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? -event.scrollingDeltaX : 0
            // One swipe is one meeting, however far it glides on.
            guard abs(delta) > 8, event.momentumPhase.isEmpty, !isDragging,
                  Date().timeIntervalSince(lastSwipe) > Motion.cycleSeconds else {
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
