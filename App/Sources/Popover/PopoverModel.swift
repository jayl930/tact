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

    /// What the cards are for.
    enum Role: Equatable {
        /// The popover's own: to start a recording.
        case launching
        /// To say what the recording under way is, which started in this mode.
        case recording(MeetingMode)
        /// To say what a finished recording was.
        case asking(Recording.ID)
    }

    struct Override: Equatable {
        var mode: MeetingMode?
        var language: String?
        var place: SavePlace?
    }

    let app: AppModel
    let role: Role
    /// The question about the last recording, with cards of its own. See `question`.
    var asked: PopoverModel?
    /// The recording under way, with cards of its own: they lie where these did, over the recorder.
    private(set) var recorded: PopoverModel?
    /// Which card is shown: a saved meeting, by its id, or "New meeting".
    private(set) var loop: MeetingLoop
    /// The recording's "New meeting" lies over the row, as the popover's own does: while Record folds the
    /// cards and from Stop on. One card is drawn all the way then, so it folds instead of being swapped.
    var newLiesOver = false
    /// How far the cards are dragged from their place.
    private(set) var dragged: CGFloat = 0
    /// The pointer is dragging the cards, until its button is up: what is under it then is not clicked.
    private(set) var isDragging = false
    /// The cards are on their way, dragged or by themselves.
    private(set) var isMoving = false
    /// Counts the movements, so one that ends doesn't end the next.
    @ObservationIgnored private var moves = 0
    @ObservationIgnored private(set) var lastMove = Date.distantPast
    var pickerShown = false
    /// The popover has come in: false while the panel is ordered out, so each opening starts from
    /// the same small, see-through state (PopoverRoot).
    var isOpen = false
    var newAttendees: [UUID] = []
    /// How many come to the new meeting besides them, as `Meeting.others`.
    var newOthers: Int?
    /// What the new meeting is called; "Meeting" when left empty.
    var newTitle = ""
    var overrides: [UUID?: Override] = [:]
    /// What is picked for the next recording of a meeting, and typed for a new one.
    private struct Picks {
        var meetingID: UUID?
        var override: Override?
        var title: String
        var attendees: [UUID]
        var others: Int?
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
    /// Opens the popover: after the system's mic question took it away, and when there is something to say.
    @ObservationIgnored var reopen: (() -> Void)?
    /// The recording these cards ask about, with what they have put in it. See `MeetingQuestion.swift`.
    @ObservationIgnored var askedRecording: AskedRecording?
    /// When something was last done at the question.
    @ObservationIgnored var lastUsed = Date()
    @ObservationIgnored var lastSwipe = Date.distantPast

    init(app: AppModel, role: Role, loop: MeetingLoop, startedAt: Date? = nil) {
        self.app = app
        self.role = role
        self.loop = loop
        self.startedAt = startedAt
    }

    /// The popover's own cards, which start a recording.
    convenience init(app: AppModel) {
        self.init(app: app, role: .launching, loop: MeetingLoop(shown: app.library.meetings.first?.id))
        app.recorder.onStartFailed = { [weak self] in self?.startFailed() }
        app.recorder.latestDraft = { [weak self] in self?.recorded?.finalDraft }
        app.recorder.onStopping = { [weak self] in self?.recorded?.leaveRow() }
        app.recorder.onStopped = { [weak self] in self?.recordingIsOver() }
        app.recorder.asksAbout = { [weak self] in self?.asks(about: $0) ?? false }
        app.recorder.onAsk = { [weak self] in self?.ask(about: $0) }
    }

    private func startFailed() {
        if let recorded {
            self.recorded = nil
            loop.lie(at: recorded.loop.place)
        }
        let isPresented = isPresented
        restoreCleared()
        guard !isOpen else {
            return
        }
        // In the open popover the call can be tried again, so it opens and says why. Never over a shared screen.
        if isPresented {
            undoCall()
        } else {
            reopen?()
        }
    }

    /// The meeting Record was last pressed for has its screen shown to others.
    private var isPresented: Bool { app.switches.presentation(in: cleared?.meetingID) }

    /// Shows the meeting the recording ended up as, unless it was a call's: then what was there before. The
    /// cards take over where the recording's lie, so none of them jumps.
    private func recordingIsOver() {
        guard let recorded else {
            leaveCall()
            return
        }
        self.recorded = nil
        let isPresented = isPresented
        let ended = recorded.meeting?.id
        if call == nil, ended != meeting?.id {
            loop.show(ended, in: meetingIDs)
        }
        // Stopped before the mic gave any sound: nothing was kept, so what was picked for it is still to be recorded.
        if call == nil, app.recorder.lastSaved == nil {
            restoreCleared()
            takeOver(recorded)
        }
        leaveCall()
        loop.lie(at: recorded.loop.place)
        // It stopped by itself: the popover says why. A turn later, as the question about it may open it as well.
        if app.recorder.lastError != nil, !isPresented {
            DispatchQueue.main.async { [weak self] in
                if let self, !isOpen {
                    reopen?()
                }
            }
        }
    }

    /// Nothing was recorded, so its card shows what was picked for it again, not the meeting's own.
    private func restoreCleared() {
        guard let cleared else {
            return
        }
        putBack(cleared)
        self.cleared = nil
    }

    private var picks: Picks {
        Picks(meetingID: meeting?.id, override: overrides[meeting?.id], title: newTitle, attendees: newAttendees,
              others: newOthers)
    }

    private func putBack(_ picks: Picks) {
        overrides[picks.meetingID] = picks.override
        if picks.meetingID == nil {
            newTitle = picks.title
            newAttendees = picks.attendees
            newOthers = picks.others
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
    /// About a recording, running or over, a new meeting is one of the cards; before one it is beside them.
    var hasNewCard: Bool { role != .launching }
    private var meetingIDs: [Meeting.ID] { (hasNewCard ? [Self.newCard] : []) + meetings.map(\.id) }
    /// The cards stand still: the popover's own while a recording runs, and that recording's once it is
    /// being put away.
    var isLocked: Bool {
        switch role {
        case .launching: app.recorder.isRecording
        case .recording: newLiesOver || app.recorder.state == .stopping || !app.recorder.isRecording
        case .asking: false
        }
    }
    /// When the meeting these cards are about began, for its usual name.
    @ObservationIgnored private let startedAt: Date?
    var hasMeetings: Bool { !meetings.isEmpty }
    /// "New meeting" lies over the cards.
    var isNew: Bool { !hasNewCard && loop.isNew(in: meetingIDs) }
    /// The card that lies over the row is shown, before, during or after a recording.
    var showsNewOver: Bool { isNew || newLiesOver }
    var meeting: Meeting? { saved(loop.current(in: meetingIDs)) }

    private func saved(_ id: Meeting.ID?) -> Meeting? {
        id.flatMap { id in meetings.first { $0.id == id } }
    }

    func prepare() {
        app.models.refresh()
        app.access.refresh()
        loop.settle(in: meetingIDs)
        openQuestion()
        recorded?.opened()
        rest()
    }

    /// The popover is gone: the next opening starts with the people picker closed.
    func closed() {
        isOpen = false
        asked?.closed()
        recorded?.closed()
        rest()
        if !app.recorder.isRecording, !awaitsMicrophone {
            undoCall()
        }
    }

    /// At once: nothing of what was left open may still fade as the popover comes in again.
    private func rest() {
        atOnce {
            pickerShown = false
            dragged = 0
            isDragging = false
            isMoving = false
            // Answered elsewhere since: in the setup, or in System Settings.
            if !awaitsMicrophone, AVCaptureDevice.authorizationStatus(for: .audio) != .notDetermined {
                asksForMicrophone = false
            }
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
        tellRecorder()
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
        go(by: !isLocked && abs(distance) > 40 ? (distance < 0 ? 1 : -1) : 0)
        // A button that was under the pointer all the way hears of the same click, now or before this.
        DispatchQueue.main.async { [weak self] in
            self?.isDragging = false
        }
    }
}

// MARK: - Settings and recording

extension PopoverModel {
    var modes: [MeetingMode] { MeetingMode.allCases }
    var languages: [String] { Languages.supported }
    var folders: [Folder] { app.library.folders }

    /// What Record would start with, or what the recording is as these cards have it.
    var draft: LaunchDraft { launchDraft(of: meeting) }

    /// The same for any card, nil for "New meeting".
    func launchDraft(of meeting: Meeting?) -> LaunchDraft {
        let override = overrides[meeting?.id] ?? Override()
        let mode: MeetingMode = if case .recording(let started) = role, isModeFixed {
            started
        } else {
            override.mode ?? meeting?.mode ?? .auto
        }
        let language = Languages.offered(override.language ?? meeting?.language ?? SpokenLanguage.auto)
        // One picked here, unless it was taken off the list since.
        let folder = override.place == .tact ? nil : app.library.folder(override.place?.folderID)?.id ?? usualFolderID(of: meeting)
        let attendees = meeting.map { app.library.attendees(of: $0).map(\.id) } ?? newAttendees
        return LaunchDraft(
            meetingID: meeting?.id,
            title: meeting?.name ?? newTitleOrDefault,
            mode: mode,
            language: language,
            folderID: folder,
            attendeeIDs: attendees,
            others: AttendeeLimit.others(meeting == nil ? newOthers : meeting?.others, with: attendees.count)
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
        tellRecorder()
    }

    /// The name typed for a new meeting.
    var typedTitle: String {
        get { newTitle }
        set {
            newTitle = newValue
            tellRecorder()
        }
    }

    /// The recording under way is what its cards say, at every change.
    func tellRecorder() {
        if case .recording = role {
            app.recorder.change(draft)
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
        tellRecorder()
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
        // The popover shows the recording's own cards from here on, so the next meeting can start clean.
        cleared = picks
        dropQuestion()
        let draft = draft
        let cards = PopoverModel(app: app, recording: draft, over: loop)
        cards.isOpen = isOpen
        // An open picker is theirs too, and closes as the card folds.
        cards.pickerShown = pickerShown
        cards.newLiesOver = isOpen && isNew
        pickerShown = false
        recorded = cards
        recorder.start(draft)
        overrides[meeting?.id] = nil
        if isNew {
            newTitle = ""
            newAttendees = []
            newOthers = nil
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
        putBack(Picks(meetingID: nil, override: nil, title: "", attendees: [], others: nil))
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
            putBack(Picks(meetingID: nil, override: nil, title: "", attendees: [], others: nil))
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
