import AppKit
import DesignSystem
import SwiftUI
import TactCore
import UniformTypeIdentifiers

/// Where a transcript or a summary is saved: only in Tact, or also as a file in a folder.
enum SavePlace: Equatable {
    case tact
    case folder(Folder.ID)

    init(_ folder: Folder?) {
        self = folder.map { .folder($0.id) } ?? .tact
    }

    var folderID: Folder.ID? {
        if case .folder(let id) = self {
            return id
        }
        return nil
    }

    /// As it is called in both languages.
    static let tactName = "Tact"
}

/// The rows of a menu that picks a place: Tact, each folder, and a new one, which is picked at once.
struct PlaceRows: View {
    @Environment(Library.self) private var library
    @Environment(FolderPresence.self) private var presence
    @Environment(ProcessingQueue.self) private var queue
    /// Nil ticks none: the file is somewhere else.
    let current: SavePlace?
    let pick: (SavePlace) -> Void

    var body: some View {
        row(SavePlace.tactName, .tact)
        ForEach(library.folders) { folder in
            row(folder.name, .folder(folder.id))
                // On a drive that is away, say.
                .disabled(presence.isMissing(folder))
        }
        MenuDivider()
        MenuRow(title: tr("Add folder", "폴더 추가"), muted: true) {
            if let folder = FolderChooser.choose(for: queue) {
                pick(.folder(folder.id))
            }
        } icon: {
            Image(systemName: "plus").textRole(.small)
        }
    }

    private func row(_ name: String, _ place: SavePlace) -> some View {
        MenuRow(title: name, trailing: place == current ? "checkmark" : nil) {
            pick(place)
        } icon: {
            Image(systemName: "folder").textRole(.small)
        }
    }
}

/// A place as the value of a setting.
struct PlacePopUp: View {
    @Environment(Library.self) private var library
    let label: String
    /// Nil, or a folder that was taken off the list, is Tact.
    let folderID: Folder.ID?
    var plain = false
    let pick: (SavePlace) -> Void

    var body: some View {
        let folder = library.folder(folderID)
        PopUpValue(label: label, value: folder?.name ?? SavePlace.tactName, plain: plain, scrolls: true) {
            PlaceRows(current: SavePlace(folder), pick: pick)
        }
    }
}

/// Under a transcript's title: where the transcript, or its summary while that shows, is saved. The menu
/// saves it somewhere else. A file that can't be found is drawn faint, and can be saved again. So can one that
/// was edited outside Tact, which the menu says: Tact doesn't write over it, so it no longer has what the note says.
struct PlaceChip: View {
    @Environment(Library.self) private var library
    @Environment(ProcessingQueue.self) private var queue
    @Environment(Summarizer.self) private var summarizer
    let recording: Recording
    let kind: FileKind
    @State private var open = false
    @State private var hovering = false
    /// The file was edited outside Tact, as found when the menu was opened.
    @State private var edited = false
    /// The file couldn't be found when the menu was opened. The open menu goes by that: its rows would change under
    /// the pointer when a drive comes back.
    @State private var wasMissing = false

    private var path: String? { kind == .transcript ? recording.exportPath : recording.summaryPath }
    private var hash: String? { kind == .transcript ? recording.exportHash : recording.summaryHash }
    private var folder: Folder? { library.folder(kind == .transcript ? recording.folderID : recording.summaryFolderID) }

    /// Only once Tact has looked for it: it may just have been moved.
    private var missing: Bool {
        path.map { library.missingFiles.contains($0) && !FileManager.default.fileExists(atPath: $0) } ?? false
    }

    /// The folder on the list its file is in, or will be. Nil for Tact, and for a file somewhere else.
    private var listed: Folder? {
        guard let path else {
            return folder
        }
        let parent = URL(fileURLWithPath: path).deletingLastPathComponent().standardizedFileURL.path
        return library.folders.first { $0.url.standardizedFileURL.path == parent }
    }

    private var title: String {
        if let listed {
            return listed.name
        }
        guard let path else {
            return SavePlace.tactName
        }
        return URL(fileURLWithPath: path).deletingLastPathComponent().pathComponents.filter { $0 != "/" }.suffix(2).joined(separator: " › ")
    }

    var body: some View {
        let missing = missing
        Button(action: toggle) {
            HeaderChip(symbol: "folder", title: title, lit: hovering || open, opens: true)
                .foregroundStyle(missing ? Palette.dim : Palette.secondary)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(missing ? tr("Can’t find the file", "파일을 찾을 수 없어요") : tr("Change save location", "저장 위치 변경"))
        .accessibilityValue(missing ? tr("Can’t find the file", "파일을 찾을 수 없어요") : "")
        .accessibilityLabel(tr("Save to: \(title)", "저장 위치: \(title)"))
        .tactMenu(isPresented: $open, width: 200) { height in
            ScrollingMenu(height: height) {
                if let path {
                    if !wasMissing {
                        MenuRow(tr("Show in Finder", "Finder에서 보기")) {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                        }
                        MenuDivider()
                        if edited {
                            leftAlone
                            MenuDivider()
                        }
                    } else if let folder = folder ?? listed {
                        MenuRow(tr("Save again", "다시 저장")) { saveAgain(in: folder) }
                        MenuDivider()
                    }
                }
                PlaceRows(current: path != nil && listed == nil ? nil : SavePlace(listed)) { place in
                    save(in: place)
                }
            }
        }
    }

    @ViewBuilder private var leftAlone: some View {
        Text(tr("Edited outside Tact, so Tact left it as it is.", "Tact 밖에서 수정된 파일이라 그대로 뒀어요."))
            .textRole(.small)
            .foregroundStyle(Palette.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Space.small)
            .padding(.vertical, Space.tight)
        // Without a folder on the list there is nowhere to write a new one.
        if folder != nil {
            MenuRow(tr("Save again", "다시 저장"), action: saveBesideIt)
        }
    }

    /// The file is looked at before the menu is there, which takes a few thousandths of a second: a line that
    /// came into an open menu would move the rows under the pointer.
    private func toggle() {
        guard !open else {
            open = false
            return
        }
        Task {
            edited = await isEdited()
            wasMissing = missing
            open = true
        }
    }

    private func isEdited() async -> Bool {
        guard let path, let hash else {
            return false
        }
        return await Task.detached(priority: .userInitiated) { TranscriptExporter.isEdited(path, hash: hash) }.value
    }

    private var languageName: String { Languages.name(recording.language) }

    /// A new file in the same folder. The edited one stays, and is no longer Tact's.
    private func saveBesideIt() {
        switch kind {
        case .transcript:
            SaveTrouble.telling { try queue.saveAgain(recording.id, languageName: languageName) }
        case .summary:
            summarizer.saveAgain(recording.id, languageName: languageName)
        }
    }

    private func save(in place: SavePlace) {
        switch kind {
        case .transcript: queue.save(recording.id, in: place.folderID, languageName: languageName)
        case .summary: summarizer.save(recording.id, in: place.folderID, languageName: languageName)
        }
    }

    private func saveAgain(in folder: Folder) {
        let lost = path
        Task {
            // It may have turned up since, or been saved elsewhere: then there is nothing to save again.
            await library.findFiles(of: recording.id, fresh: true)
            let now = library.row(recording.id)
            guard let lost, (kind == .transcript ? now?.exportPath : now?.summaryPath) == lost,
                  library.missingFiles.contains(lost), !FileManager.default.fileExists(atPath: lost) else {
                return
            }
            // The missing file is let go of, and the folder gets a new one.
            save(in: .folder(folder.id))
        }
    }
}

/// Where a meeting's transcripts and summaries are saved, and what their files are called.
struct MeetingPlaces: View {
    @Environment(Library.self) private var library
    @Environment(ProcessingQueue.self) private var queue
    @Environment(Summarizer.self) private var summarizer
    @Environment(AppSettings.self) private var settings
    let meeting: Meeting
    /// Scrolls the page until the view with this id is in it.
    let show: (String) -> Void
    /// Earlier ones that are only in Tact, after a folder was picked: the user says whether they go too.
    @State private var earlierTranscripts: Earlier?
    @State private var earlierSummaries: Earlier?

    private struct Earlier: Equatable {
        let folder: Folder
        let ids: [Recording.ID]
    }

    private var hasSummaries: Bool { settings.makesSummaries(in: library) }

    var body: some View {
        let transcripts = library.folder(meeting.folderID)
        let summaries = hasSummaries ? library.folder(meeting.summaryRule?.folderID) : nil
        DetailSection(title: tr("Save to", "저장 위치")) {
            VStack(spacing: 0) {
                SettingRow(title: tr("Transcript", "대화"), first: true) {
                    PlacePopUp(label: tr("Save transcripts to", "대화 저장 위치"), folderID: transcripts?.id) { place in
                        if change({ $0.folderID = place.folderID }) {
                            earlierTranscripts = earlier(.transcript, in: place)
                        }
                    }
                }
                // Right under its row, where the user is looking: further down could be out of view.
                if let earlierTranscripts {
                    let (count, folder) = (earlierTranscripts.ids.count, earlierTranscripts.folder.name)
                    question(tr("Save \(count == 1 ? "1 existing transcript" : "\(count) existing transcripts") to \(folder) as well?",
                                "기존 대화 \(count)개도 \(folder) 폴더에 저장할까요?"),
                             close: { self.earlierTranscripts = nil }, save: { save(earlierTranscripts, .transcript) })
                }
                if hasSummaries {
                    SettingRow(title: tr("Summary", "요약")) {
                        PlacePopUp(label: tr("Save summaries to", "요약 저장 위치"), folderID: summaries?.id) { place in
                            let isSaved = change { meeting in
                                var rule = meeting.summaryRule ?? SummaryRule()
                                rule.folderID = place.folderID
                                meeting.summaryRule = rule
                            }
                            if isSaved {
                                earlierSummaries = earlier(.summary, in: place)
                            }
                        }
                    }
                }
                if let earlierSummaries {
                    let (count, folder) = (earlierSummaries.ids.count, earlierSummaries.folder.name)
                    question(tr("Save \(count == 1 ? "1 existing summary" : "\(count) existing summaries") to \(folder) as well?",
                                "기존 요약 \(count)개도 \(folder) 폴더에 저장할까요?"),
                             close: { self.earlierSummaries = nil }, save: { save(earlierSummaries, .summary) })
                }
                if transcripts != nil || summaries != nil {
                    fileName(ofSummary: transcripts == nil)
                        .overlay(alignment: .top) { Hairline() }
                        .transition(Motion.reveal)
                }
            }
            .animation(Motion.expand, value: earlierTranscripts)
            .animation(Motion.expand, value: earlierSummaries)
            .animation(Motion.expand, value: transcripts == nil && summaries == nil)
        }
        // A folder that was taken off the list is no place to offer.
        .onChange(of: library.folders) {
            earlierTranscripts = earlierTranscripts.flatMap { library.folder($0.folder.id) == nil ? nil : $0 }
            earlierSummaries = earlierSummaries.flatMap { library.folder($0.folder.id) == nil ? nil : $0 }
        }
    }

    private func earlier(_ kind: FileKind, in place: SavePlace) -> Earlier? {
        let ids = library.onlyInTact(kind, of: meeting.id)
        guard let folder = library.folder(place.folderID), !ids.isEmpty else {
            return nil
        }
        return Earlier(folder: folder, ids: ids)
    }

    /// False when it couldn't be saved that they go there: the question stays then. All of them belong to the folder
    /// before the first file is written, so quitting Tact meanwhile leaves none of them out.
    private func save(_ earlier: Earlier, _ kind: FileKind) -> Bool {
        guard SaveTrouble.telling({ try library.keep(earlier.ids, in: earlier.folder.id, kind: kind) }) != nil else {
            return false
        }
        // One by one, so the app stays smooth.
        Task { [library, queue, summarizer] in
            for id in earlier.ids {
                // `saveMissingFiles` may have come by meanwhile: nothing is written twice.
                if let note = library.row(id), (kind == .transcript ? note.exportPath : note.summaryPath) == nil {
                    let languageName = Languages.name(note.language)
                    switch kind {
                    case .transcript: queue.export(id, languageName: languageName)
                    case .summary: summarizer.export(id, languageName: languageName)
                    }
                }
                await Task.yield()
            }
        }
        return true
    }

    private func question(_ text: String, close: @escaping () -> Void, save: @escaping () -> Bool) -> some View {
        InlineConfirm(question: text, confirmTitle: tr("Save", "저장"), cancelTitle: tr("Skip", "건너뛰기"), confirmKind: .secondary,
                      cancelKey: nil, cancel: close) {
            if save() {
                close()
            }
        }
        .padding(.vertical, 6)
        .id(text)
        // The section is the page's last: the question may open below what shows. Once it has its place, since there is
        // nowhere to scroll to before.
        .onGeometryChange(for: Bool.self) { $0.size.height > 0 } action: { isThere in
            if isThere {
                show(text)
            }
        }
        .transition(Motion.reveal)
    }

    /// False when it couldn't be saved.
    @discardableResult
    private func change(_ edit: (inout Meeting) -> Void) -> Bool {
        // As it is now: choosing a folder in Finder takes a while.
        guard var meeting = library.meetings.first(where: { $0.id == meeting.id }) else {
            return false
        }
        edit(&meeting)
        return SaveTrouble.telling { try library.update(meeting) } != nil
    }

    private func fileName(ofSummary: Bool) -> some View {
        let template = Binding(
            get: { FileNameTemplate(stored: meeting.fileName) },
            set: { new in change { $0.fileName = new == .standard ? nil : new.stored } }
        )
        let example = FileNameRow.example(title: meeting.name, mode: meeting.mode, language: meeting.language,
                                          attendees: meeting.attendeeIDs)
        return FileNameRow(template: template, example: example, languageName: Languages.example(meeting.language),
                           ofSummary: ofSummary)
    }
}

extension AppSettings {
    /// Plugins are on and one is ready. Until then nothing is said about where summaries go.
    func makesSummaries(in library: Library) -> Bool {
        pluginsEnabled && library.plugins.contains(where: \.isReady)
    }
}

/// Export in a transcript's menu: a copy as it is now, wherever the user wants it. Tact doesn't follow it,
/// so it lacks the hidden line of the files Tact keeps up to date.
@MainActor
enum MarkdownExport {
    static func save(_ markdown: String, as name: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [UTType(filenameExtension: "md")].compactMap(\.self)
        panel.canCreateDirectories = true
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        do {
            try Data(markdown.utf8).write(to: url, options: .atomic)
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
