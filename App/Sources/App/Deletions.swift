import AppKit
import Observation
import TactCore

/// Every delete in the main window, so Edit › Undo can take it back. What it takes to undo one is kept
/// until Tact quits; a transcript's files wait in the Trash.
@MainActor
@Observable
final class Deletions {
    enum Kind: CaseIterable {
        case transcript, meeting, person, group, folder, voiceClip, favorite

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
    /// What can be undone, oldest first.
    @ObservationIgnored private var deletes: [Delete] = []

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
        guard let removed = try? queue.delete(recording.id) else {
            return nil
        }
        undoable(.transcript) { [self] in
            try queue.restore(removed) { Languages.name($0) }
            // Its summary may have come while it was gone.
            summarizer.check(recording.id)
            if navigation.page != .transcripts || !navigation.filter.matches(recording) || !navigation.transcriptSearch.isEmpty {
                navigation.open(transcript: recording.id)
            }
            navigation.transcript = recording.id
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

    private func show(_ person: Person.ID) {
        navigation.page = .people
        navigation.teaching = false
        navigation.showsGroups = false
        navigation.peopleList = ListMemory(selection: person)
    }

    private func delete<Record: LibraryRecord>(_ record: Record, _ kind: Kind, restored: @escaping () -> Void) {
        guard let deleted = try? library.delete(record) else {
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
        alert.messageText = tr("Couldn't undo", "되돌리지 못했어요")
        alert.informativeText = error is Library.NameTaken
            ? tr("Its name is in use.", "이미 있는 이름이에요.")
            : error.localizedDescription
        alert.runModal()
    }
}
