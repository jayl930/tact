import AppKit
import DesignSystem
import SwiftUI
import TactCore

/// What Tact asks about a finished recording before it is transcribed: which meeting it was and who was
/// there, on the card Record starts from. In the popover after Stop, and on the note's page.
struct MeetingQuestion: View {
    @Environment(PopoverModel.self) private var model
    /// The page shows the cards beside it further out, with arrows of its own.
    var onPage = false
    /// The × beside the title; the page has none.
    var close: (() -> Void)?
    @State private var pointerIsOn = false

    var body: some View {
        VStack(spacing: 14) {
            if onPage {
                Text(title).textRole(.section)
                HStack(spacing: Space.small) {
                    PageArrow(edge: .leading)
                    cards
                        .frame(width: MeetingFace.width + 90)
                        .clipped()
                        .mask { EdgeFade() }
                    PageArrow(edge: .trailing)
                }
            } else {
                HStack {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    if let close {
                        CloseQuestion(action: close)
                    }
                }
                .frame(height: 28)
                .padding(.top, -4)
                .padding(.bottom, -6)
                cards
            }
            TranscribeButton { model.transcribeAsked() }
                .frame(width: MeetingFace.width)
                .padding(.top, -2)
        }
        .onHover { on in
            pointerIsOn = on
            if on {
                model.use()
            }
        }
        .background {
            if onPage {
                SwipeReader(isOn: pointerIsOn) { model.handle($0) }
            }
        }
        // No exit is reported when the popover closes under the pointer.
        .onChange(of: model.isOpen) { _, open in
            if !open {
                pointerIsOn = false
            }
        }
        // Someone who is reading or typing here has not left it unanswered.
        .onChange(of: model.draft) {
            model.use()
            model.keepPicks()
        }
        .onChange(of: model.pickerShown) { _, shown in
            if shown {
                model.use()
            }
        }
        .task(id: isInUse) {
            while isInUse, !Task.isCancelled {
                model.keepAsking()
                try? await Task.sleep(for: .seconds(20))
            }
        }
    }

    private var isInUse: Bool { model.isOpen && (pointerIsOn || model.pickerShown) }

    private var title: String { tr("Which meeting was this?", "어떤 회의였나요?") }

    private var cards: some View {
        MeetingStrip(shown: model.draft, hasArrows: !onPage)
    }
}

/// The question on a note's page, with picks of its own.
struct PageQuestion: View {
    @Environment(ProcessingQueue.self) private var queue
    @Environment(\.appActions) private var actions
    private let app: AppModel
    private let recording: Recording
    @State private var model: PopoverModel

    init(app: AppModel, recording: Recording) {
        self.app = app
        self.recording = recording
        _model = State(initialValue: PopoverModel(app: app, asking: recording))
    }

    var body: some View {
        MeetingQuestion(onPage: true)
            // Other cards are drawn anew: the name that was being typed here goes with the ones it was typed on.
            .id(ObjectIdentifier(model))
            .environment(model)
            .environment(\.appActions, actionsHere)
            .animation(Motion.fold, value: model.pickerShown)
            .animation(Motion.fold, value: model.showsSettings)
            // Moved, renamed or saved elsewhere from the header, or filled in on the popover's question: the card
            // starts from that. What is typed here comes back from the recording too, and changes nothing.
            .onChange(of: MeetingAnswer(recording)) { model = model.caughtUp() }
    }

    /// A folder added from the card is picked on this card, not in the popover.
    private var actionsHere: AppActions {
        var here = actions
        here.addFolder = { [model, queue] in
            if let folder = FolderChooser.choose(for: queue) {
                model.pick(folder)
            }
        }
        return here
    }
}

/// In Record's place and drawn like it: one icon in the same outline. A check, because the wave starts a recording.
private struct TranscribeButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let label = tr("Transcribe", "변환")
        GrowingBox(grown: false, hovering: hovering) {
            Button(action: action) {
                Image(systemName: "checkmark")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressableRow)
            .help(label)
            .accessibilityLabel(label)
            .reportsHover(to: $hovering)
        }
    }
}

private struct CloseQuestion: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let label = tr("Keep as a new meeting", "새 회의로 두기")
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .regular))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressableIcon)
        .opacity(hovering ? 1 : 0.75)
        .tracksHover($hovering)
        .padding(.trailing, -7)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// To the next card with a mouse, on the page, where there is room beside the cards.
private struct PageArrow: View {
    @Environment(PopoverModel.self) private var model
    let edge: HorizontalEdge

    var body: some View {
        let back = edge == .leading
        HoverIconButton(systemImage: back ? "chevron.left" : "chevron.right", size: 13,
                        label: back ? tr("Previous meeting", "이전 회의") : tr("Next meeting", "다음 회의")) {
            model.move(by: back ? -1 : 1)
        }
        .opacity(model.canMove ? 1 : 0)
        .allowsHitTesting(model.canMove)
        .animation(Motion.swap, value: model.canMove)
    }
}

/// The cards at the sides go out towards the edges.
private struct EdgeFade: View {
    var body: some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 42)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 42)
        }
    }
}

/// Hands on the trackpad's swipes over the cards. The popover has a monitor of its own for them.
private struct SwipeReader: View {
    let isOn: Bool
    let handle: (NSEvent) -> Bool
    @State private var monitor: Any?

    var body: some View {
        Color.clear
            .onChange(of: isOn) { _, on in on ? start() : stop() }
            .onDisappear(perform: stop)
    }

    private func start() {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            MainActor.assumeIsolated { handle(event) } ? nil : event
        }
    }

    private func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
    }
}

// MARK: - Asking

extension PopoverModel {
    /// Stands for "New meeting" among the cards about a recording, where it lies in the row with the others.
    static let newCard = UUID()

    /// The cards of a question about a finished recording. They start as it was recorded.
    convenience init(app: AppModel, asking recording: Recording) {
        self.init(app: app, role: .asking(recording.id), loop: MeetingLoop(shown: PopoverModel.firstCard(for: recording, in: app)),
                  startedAt: recording.startedAt)
        isOpen = true
        askedRecording = AskedRecording(recording)
        let isSaved = recording.meetingID != nil
        if !isSaved {
            newTitle = AppLanguage.isUntitledMeeting(recording.title) ? "" : recording.title
            newAttendees = recording.attendeeIDs.filter { app.library.person($0)?.isMe == false }
            newOthers = recording.others
        }
        let place = SavePlace(app.library.folder(recording.folderID))
        // A mode picked for this one recording counts over the meeting's own.
        let mode = isSaved && recording.modePicked != true ? nil : recording.mode
        overrides[recording.meetingID] = Override(mode: mode, language: recording.language, place: place)
    }

    /// The finished recording these cards ask about, nil for others.
    var asking: Recording.ID? {
        if case .asking(let id) = role {
            return id
        }
        return nil
    }

    /// The card a question starts on: its meeting, the one usually held at that time, or a new one, which
    /// it stays when the user had already named it or said who is there.
    static func firstCard(for recording: Recording, in app: AppModel) -> UUID {
        let ids = Set(app.library.meetings.map(\.id))
        if let id = recording.meetingID, ids.contains(id) {
            return id
        }
        let isUntouched = AppLanguage.isUntitledMeeting(recording.title) && recording.attendeeIDs.isEmpty && recording.others == nil
        let guess = MeetingGuess.meetingID(at: recording.startedAt, in: app.library.recordings)
        return guess.flatMap { isUntouched && ids.contains($0) ? $0 : nil } ?? newCard
    }

    /// A new meeting has been recorded: the popover asks which it was. The recorder holds it meanwhile.
    func ask(about id: Recording.ID) {
        guard let recording = app.library.recordings.first(where: { $0.id == id }) else {
            return
        }
        asked = PopoverModel(app: app, asking: recording)
        if !isOpen {
            reopen?()
        }
    }

    /// Whether the end of a recording is asked about: a new meeting nobody has said enough about, unless its
    /// screen is shown to others.
    func asks(about recording: Recording) -> Bool {
        isSetUp && !recording.isIdentified { app.library.person($0)?.isMe == true }
            && !app.switches.presentation(in: app.recorder.startedAs)
    }

    /// The question the popover shows. It is over once the recording is transcribed, asked for elsewhere
    /// or deleted.
    var question: PopoverModel? {
        guard let asked, let id = asked.asking, let recording = app.library.recordings.first(where: { $0.id == id }),
              recording.meetingID == nil, app.queue.canAnswer(recording), !app.recorder.isRecording else {
            return nil
        }
        return asked
    }

    /// The ×, and a next recording: it stays a new meeting, transcribed when Settings say.
    func dropQuestion() {
        guard let id = asked?.asking else {
            return
        }
        asked = nil
        app.queue.letGo(id)
    }

    /// Transcribes the recording as the meeting that is shown.
    func transcribeAsked() {
        guard let asking else {
            return
        }
        closePicker()
        let draft = draft
        // One that couldn't be saved isn't transcribed, so the question stays.
        SaveTrouble.telling {
            try app.queue.answer(asking, with: draft.answer, after: askedRecording, languageName: Languages.name(draft.language))
        }
    }

    /// What is typed and picked for a new meeting is kept in the recording as it changes, as while it was
    /// recorded: leaving the question loses nothing. That it was a saved meeting takes the ✓. Put away with the
    /// popover, these cards may be behind what was typed on the note's page, and keep nothing.
    func keepPicks() {
        // One that can't be written is tried again at the next change, and with the ✓.
        if isOpen, meeting == nil, let askedRecording, let kept = try? app.queue.keepPicks(draft.answer, of: askedRecording) {
            self.askedRecording = kept
        }
    }

    /// Something was done at the question: changed, the pointer came, or the people were opened.
    func use() {
        lastUsed = Date()
        keepAsking()
    }

    func keepAsking() {
        if let asking {
            app.queue.keepHolding(asking, lastUsed: lastUsed)
        }
    }

    /// The popover opens over the question. A recording that was changed in the window since is asked about as it
    /// is now.
    func openQuestion() {
        guard let question else {
            return
        }
        asked = question.caughtUp()
        asked?.opened()
    }

    /// These cards, or new ones when their recording was changed elsewhere since: they start as it is now.
    func caughtUp() -> PopoverModel {
        guard let asking, let recording = app.library.recordings.first(where: { $0.id == asking }),
              askedRecording?.isBehind(recording) == true else {
            return self
        }
        return PopoverModel(app: app, asking: recording)
    }

    /// The shortcut: Stop, or a new meeting, whichever one the popover was left on. Which it was is asked
    /// after it. False when the popover has something to say, or the last recording is still being put away.
    func recordNew() -> Bool {
        guard app.recorder.state != .stopping else {
            return app.switches.presentation(in: app.recorder.startedAs)
        }
        guard !app.recorder.isRecording else {
            return toggleRecording()
        }
        if !isNew {
            showNewForNow()
        }
        guard toggleRecording() else {
            return false
        }
        // Nobody saw the card that says the other side will be missing. The popover opens to say it, once and
        // never over a shared screen.
        guard app.recorder.warnIfMicOnly(), !presentation, !Self.toldMicOnly else {
            return true
        }
        Self.toldMicOnly = true
        return false
    }

    /// The popover has opened for that since Tact did.
    private static var toldMicOnly = false
}
