import AppKit
import Observation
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
        var folderID: UUID?
    }

    let app: AppModel
    private(set) var index = 0
    /// +1 when moving forward, −1 back: drives the slide direction.
    private(set) var direction = 1
    var pickerShown = false
    var search = ""
    var newAttendees: [UUID] = []
    /// What the new meeting is called; "Meeting" when left empty.
    var newTitle = ""
    private var overrides: [UUID?: Override] = [:]
    @ObservationIgnored private var lastSwipe = Date.distantPast

    init(app: AppModel) {
        self.app = app
    }

    private var meetings: [Meeting] { app.library.meetings }
    /// Saved meetings, then "New meeting".
    var count: Int { meetings.count + 1 }
    var isNew: Bool { index >= meetings.count }
    var meeting: Meeting? { isNew ? nil : meetings[index] }

    func prepare() {
        app.models.refresh()
        index = min(index, count - 1)
        pickerShown = false
        search = ""
    }

    func move(by step: Int) {
        direction = step >= 0 ? 1 : -1
        index = (index + step + count) % count
        pickerShown = false
    }

    func goToNew() {
        direction = 1
        index = count - 1
    }

    // MARK: Tiles

    var modes: [MeetingMode] { MeetingMode.allCases }
    var languages: [String] { app.settings.languages.isEmpty ? ["en"] : app.settings.languages }
    var folders: [Folder] { app.library.folders }

    var draft: LaunchDraft {
        let key = meeting?.id
        let override = overrides[key] ?? Override()
        let mode = override.mode ?? meeting?.mode ?? .inPerson
        let language = override.language ?? meeting?.language ?? languages[0]
        // A meeting's folder may have been removed since; fall back to the first one, or none.
        let folderIDs = folders.map(\.id)
        let folderID = [override.folderID, meeting?.folderID].compactMap { $0 }.first(where: folderIDs.contains)
            ?? folderIDs.first
        return LaunchDraft(
            meetingID: meeting?.id,
            title: meeting?.name ?? newTitleOrDefault,
            mode: mode,
            language: languages.contains(language) ? language : languages[0],
            folderID: folderID,
            attendeeIDs: meeting?.attendeeIDs ?? newAttendees
        )
    }

    private var newTitleOrDefault: String {
        let typed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty ? tr("Meeting", "회의") : typed
    }

    var hasFolder: Bool { draft.folderID != nil }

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
            override.folderID = Self.step(folders.map(\.id), from: current.folderID ?? UUID(), by: step)
        }
        overrides[key] = override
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

    func toggleRecording() {
        let recorder = app.recorder
        if recorder.isRecording {
            recorder.stop()
        } else if hasFolder && isSetUp {
            recorder.start(draft)
            overrides[meeting?.id] = nil
            if isNew {
                newTitle = ""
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
            guard abs(delta) > 8, Date().timeIntervalSince(lastSwipe) > 0.35 else {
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
