import AppKit
import Observation
import TactCore

/// Every delete in the main window and every change to what a note says or is called, so Edit › Undo can take it
/// back. What it takes to undo a delete is kept until Tact quits; a transcript's files wait in the Trash.
@MainActor
@Observable
final class Deletions {
    enum Kind: CaseIterable {
        case transcript, meeting, person, group, folder, voiceClip, favorite, word
        /// Changes to a note.
        case text, replaceAll, speaker, split, title

        /// As Edit › Undo names it, in English and Korean.
        var names: (String, String) {
            switch self {
            case .transcript: ("Delete Note", "기록 삭제")
            case .meeting: ("Delete Meeting", "회의 삭제")
            case .person: ("Delete Person", "사람 삭제")
            case .group: ("Delete Group", "그룹 삭제")
            case .folder: ("Remove Folder", "폴더 제거")
            case .voiceClip: ("Remove Clip", "샘플 삭제")
            case .favorite: ("Remove Favorite", "즐겨찾기 제거")
            case .word: ("Remove Word", "단어 제거")
            case .text: ("Edit Text", "내용 수정")
            case .replaceAll: ("Replace All", "모두 바꾸기")
            case .speaker: ("Change Person", "사람 바꾸기")
            case .split: ("Split Voices", "목소리 나누기")
            case .title: ("Rename Note", "이름 변경")
            }
        }
    }

    /// The main window's own, so ⌘Z takes back typing and deletes in the order they were done. The window
    /// is let go some time after it closes; the next one's can still undo what was deleted before.
    @ObservationIgnored weak var undoManager: UndoManager? {
        didSet {
            guard let undoManager else {
                return
            }
            // A change to a note holds all that the note said, so they aren't kept without end.
            undoManager.levelsOfUndo = 100
            // Each its own ⌘Z: by itself the undo manager makes one of all that is added at once.
            undoManager.groupsByEvent = false
            for delete in deletes {
                undoManager.beginUndoGrouping()
                add(delete, to: undoManager)
                undoManager.endUndoGrouping()
            }
            undoManager.groupsByEvent = true
        }
    }
    /// The deletes that can be undone, oldest first. Not the changes to notes, which hold whole transcripts: they
    /// go with the window.
    @ObservationIgnored private var deletes: [Delete] = []
    /// Goes up when a change to a note was undone or done again: what the page has open is about the text before.
    private(set) var noteSteps = 0

    private struct Delete {
        let id = UUID()
        let kind: Kind
        let undo: () throws -> Void
        let redo: () -> Void
    }

    @ObservationIgnored private let library: Library
    @ObservationIgnored private let queue: ProcessingQueue
    @ObservationIgnored private let summarizer: Summarizer
    @ObservationIgnored private let navigation: Navigation

    init(library: Library, queue: ProcessingQueue, summarizer: Summarizer, navigation: Navigation) {
        self.library = library
        self.queue = queue
        self.summarizer = summarizer
        self.navigation = navigation
    }

    /// Returns its Markdown file when it couldn't go to the Trash.
    func delete(_ recording: Recording) -> URL? {
        let removed: ProcessingQueue.DeletedRecording
        do {
            guard let gone = try queue.delete(recording.id) else {
                return nil
            }
            removed = gone
        } catch {
            SaveTrouble.tell(error)
            return nil
        }
        // Only now: what comes back with an undo was read while it still waited for its summary, so that is asked
        // for again.
        summarizer.cancel(recording.id)
        undoable(.transcript) { [self] in
            try queue.restore(removed) { Languages.name($0) }
            summarizer.check(recording.id)
            show(recording)
        } redo: { [self] in
            _ = delete(recording)
        }
        return removed.left
    }

    func delete(_ meeting: Meeting) {
        delete(meeting, .meeting) { [navigation] in
            navigation.page = .meetings
            navigation.meetingList = ListMemory(selection: meeting.id)
        }
    }

    /// Their name leaves the transcripts' files, and comes back to them.
    func delete(_ person: Person) {
        delete(person, .person) { [self] in
            show(person.id)
            queue.rewriteFiles(naming: person.id) { Languages.name($0) }
        }
        queue.rewriteFiles(naming: person.id) { Languages.name($0) }
    }

    func delete(_ group: PersonGroup) {
        delete(group, .group) { [navigation] in
            navigation.page = .people
            navigation.teaching = false
            navigation.showsGroups = true
            navigation.groupList = ListMemory(selection: group.id)
        }
    }

    func delete(_ folder: Folder) {
        delete(folder, .folder) { [navigation, queue, summarizer] in
            // What couldn't be written before it was removed goes there after all.
            queue.saveMissingFiles { Languages.name($0) }
            summarizer.saveMissingFiles()
            navigation.page = .folders
            navigation.folder = folder.id
        }
    }

    func delete(_ clip: VoiceClip) {
        delete(clip, .voiceClip) { [self] in show(clip.personID) }
    }

    func delete(_ favorite: Favorite) {
        delete(favorite, .favorite) {}
    }

    /// Takes a word off the glossary. It comes back in its place, with what it was heard as.
    func delete(_ word: Glossary.Entry, from settings: AppSettings) {
        guard let place = settings.glossary.entries.firstIndex(where: { $0.word == word.word }) else {
            return
        }
        settings.glossary.remove(word.word)
        undoable(.word) { [navigation] in
            settings.glossary.restore(word, at: place)
            navigation.page = .settings
            navigation.settingsSection = .words
        } redo: { [self] in
            delete(word, from: settings)
        }
    }

    /// A note that came back, or that something in it did: a filter or a search that it isn't in makes way.
    private func show(_ recording: Recording) {
        if navigation.page != .transcripts || !navigation.filter.matches(recording) || !navigation.transcriptSearch.isEmpty {
            navigation.open(transcript: recording.id)
        }
        navigation.transcript = recording.id
    }

    private func show(_ person: Person.ID) {
        navigation.page = .people
        navigation.teaching = false
        navigation.showsGroups = false
        navigation.peopleList = ListMemory(selection: person)
    }

    private func delete<Record: LibraryRecord>(_ record: Record, _ kind: Kind, restored: @escaping () -> Void) {
        let deleted: Deleted
        do {
            deleted = try library.delete(record)
        } catch {
            SaveTrouble.tell(error)
            return
        }
        undoable(kind) { [self] in
            try library.restore(deleted)
            restored()
        } redo: { [self] in
            // The person's own delete, which also rewrites files.
            if let person = record as? Person {
                delete(person)
            } else {
                delete(record, kind, restored: restored)
            }
        }
    }

    private func undoable(_ kind: Kind, undo: @escaping () throws -> Void, redo: @escaping () -> Void) {
        guard let undoManager else {
            return
        }
        let delete = Delete(kind: kind, undo: undo, redo: redo)
        deletes.append(delete)
        add(delete, to: undoManager)
    }

    private func add(_ delete: Delete, to undoManager: UndoManager) {
        let names = delete.kind.names
        undoManager.registerUndo(withTarget: self) { [weak undoManager] deletions in
            MainActor.assumeIsolated {
                deletions.deletes.removeAll { $0.id == delete.id }
                do {
                    try delete.undo()
                } catch {
                    deletions.explain(error)
                    // Still there to undo, say once the name is free again.
                    DispatchQueue.main.async { deletions.undoable(delete.kind, undo: delete.undo, redo: delete.redo) }
                    return
                }
                undoManager?.registerUndo(withTarget: deletions) { _ in MainActor.assumeIsolated { delete.redo() } }
                undoManager?.setActionName(tr(names.0, names.1))
            }
        }
        undoManager.setActionName(tr(names.0, names.1))
    }

    private func explain(_ error: any Error) {
        let alert = NSAlert()
        alert.messageText = undoManager?.isRedoing == true ? tr("Couldn't redo", "다시 실행하지 못했어요") : tr("Couldn't undo", "되돌리지 못했어요")
        alert.informativeText = switch error {
        case is Library.NameTaken: tr("Its name is in use.", "이미 있는 이름이에요.")
        case is NoteChanged: tr("This note has changed since.", "그 뒤에 내용이 바뀐 기록이에요.")
        default: error.localizedDescription
        }
        alert.runModal()
    }
}

// MARK: Changes to a note

extension Deletions {
    /// Makes a change to what a note says or is called, for ⌘Z to take back. False when it couldn't be saved, which
    /// it says.
    @discardableResult
    func change(_ id: Recording.ID, _ kind: Kind, _ make: () throws -> Void) -> Bool {
        do {
            try undoable(kind, in: id, make)
            return true
        } catch {
            SaveTrouble.tell(error)
            return false
        }
    }

    /// Undoing it goes through here too: registered meanwhile, that is what ⇧⌘Z does, and the other way round.
    private func undoable(_ kind: Kind, in id: Recording.ID, _ change: () throws -> Void) throws {
        let before = queue.noteState(id)
        try change()
        if let before, let after = queue.noteState(id), after != before {
            add(kind, back: before, from: after)
        }
    }

    private func add(_ kind: Kind, back state: NoteState, from left: NoteState) {
        guard let undoManager else {
            return
        }
        undoManager.registerUndo(withTarget: self) { deletions in
            MainActor.assumeIsolated { deletions.put(kind, back: state, from: left) }
        }
        undoManager.setActionName(tr(kind.names.0, kind.names.1))
    }

    private func put(_ kind: Kind, back state: NoteState, from left: NoteState) {
        let language = Languages.name(library.recording(state.id)?.language ?? "")
        do {
            try undoable(kind, in: state.id) { try queue.put(back: state, from: left, languageName: language) }
        } catch let error as NoteChanged {
            // It won't fit later either. Kept, it would be in the way of the steps before it.
            explain(error)
            return
        } catch {
            SaveTrouble.tell(error)
            if undoManager?.isUndoing == true {
                // Still there to undo, say once there is room on the disk.
                DispatchQueue.main.async { self.add(kind, back: state, from: left) }
            }
            return
        }
        noteSteps += 1
        // Open already, it stays in the list whether it still fits what that is narrowed to or not.
        if navigation.page != .transcripts || navigation.transcript != state.id, let recording = library.recording(state.id) {
            show(recording)
        }
    }
}
