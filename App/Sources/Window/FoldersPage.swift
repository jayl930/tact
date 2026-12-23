import AppKit
import DesignSystem
import SwiftUI
import TactCore

/// Folders transcripts and summaries can be saved in as files. These are the choices under Save to besides
/// Tact itself. A list of them, and beside it the picked one: where it is, the meetings that save to it,
/// its latest files.
struct FoldersPage: View {
    @Environment(Library.self) private var library
    @Environment(Navigation.self) private var navigation
    @Environment(ProcessingQueue.self) private var queue

    private var selected: Folder? {
        library.folders.first { $0.id == navigation.folder } ?? library.folders.first
    }

    var body: some View {
        content
            .onRequest([.new, .previous, .next]) { command in
                if command == .new {
                    Task { FolderChooser.choose(for: queue) }
                } else {
                    navigation.folder = rowBeside(selected?.id, in: library.folders.map(\.id), command)
                }
            }
    }

    @ViewBuilder private var content: some View {
        if library.folders.isEmpty {
            VStack(spacing: 0) {
                HeaderBand(inset: Metrics.listInset) {
                    PageTitle(Page.folders.title)
                    Spacer(minLength: Space.small)
                    addButton
                }
                EmptyState(title: tr("No folders yet", "아직 폴더가 없어요"),
                           note: tr("Add a folder to also save transcripts or summaries as Markdown files.",
                                    "폴더를 추가하면 회의록이나 요약을 Markdown 파일로도 저장할 수 있어요.")) {
                    ActionButton(tr("Add folder", "폴더 추가"), systemImage: "plus") { FolderChooser.choose(for: queue) }
                }
            }
        } else {
            ListDetail {
                ListColumn(title: Page.folders.title) {
                    addButton
                } rows: {
                    Highlight(selected?.id) { lit in
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(library.folders) { folder in
                                PickRow(title: folder.name, subtitle: subtitle(folder), warning: Self.missing(folder),
                                        selected: folder.id == lit) {
                                    navigation.folder = folder.id
                                } icon: {
                                    Image(systemName: "folder")
                                }
                            }
                        }
                    }
                }
                .animation(Motion.row, value: library.folders.map(\.id))
            } detail: {
                if let folder = selected {
                    FolderDetail(folder: folder)
                        .id(folder.id)
                }
            }
            // A removed folder's place goes to the one below it.
            .onChange(of: library.folders.map(\.id)) { old, new in
                navigation.folder = rowAfterDeleting(navigation.folder ?? old.first, from: old, to: new) ?? navigation.folder
            }
        }
    }

    private var addButton: some View {
        ActionButton(tr("Add folder", "폴더 추가"), systemImage: "plus", kind: .quiet, iconOnly: true) { FolderChooser.choose(for: queue) }
    }

    private func subtitle(_ folder: Folder) -> String {
        if Self.missing(folder) {
            return tr("Can’t find this folder", "폴더를 찾을 수 없어요")
        }
        let parent = folder.url.deletingLastPathComponent().lastPathComponent
        let count = library.recordings.reduce(0) { $0 + $1.files(in: folder).count }
        let files = tr(count == 1 ? "1 file" : "\(count) files", "파일 \(count)개")
        return tr("In \(parent)", "\(parent) 안") + " · " + (count == 0 ? tr("Empty", "비어 있음") : files)
    }

    static func missing(_ folder: Folder) -> Bool {
        !FileManager.default.fileExists(atPath: folder.path)
    }
}

/// One folder: where it is, the meetings that save to it, and its latest files, each a click away.
private struct FolderDetail: View {
    @Environment(Library.self) private var library
    @Environment(Deletions.self) private var deletions
    @Environment(Navigation.self) private var navigation
    @Environment(ProcessingQueue.self) private var queue
    @Environment(Summarizer.self) private var summarizer
    @Environment(AppSettings.self) private var settings
    let folder: Folder
    @State private var confirming = false

    private var missing: Bool { FoldersPage.missing(folder) }
    /// What Tact saved here, the latest meeting first.
    private var files: [SavedFile] {
        library.recordings.flatMap { recording in
            recording.files(in: folder).map { SavedFile(recording: recording, kind: $0) }
        }
    }
    private var meetings: [Meeting] {
        library.meetings.filter { $0.folderID == folder.id || savesSummaries($0) }
    }

    private func savesSummaries(_ meeting: Meeting) -> Bool {
        meeting.summaryRule?.folderID == folder.id && settings.makesSummaries(in: library)
    }

    private struct SavedFile: Identifiable {
        let recording: Recording
        let kind: FileKind
        var id: String { kind.mark(recording.id) }
    }

    var body: some View {
        let files = files
        VStack(alignment: .leading, spacing: 0) {
            HeaderBand {
                Image(systemName: "folder")
                    .font(.system(size: 16, weight: .light))
                    .foregroundStyle(Palette.secondary)
                    .padding(.trailing, 4)
                PageTitle(folder.name)
                    .layoutPriority(1)
                    .opacity(confirming ? 0.5 : 1)
                Spacer(minLength: 8)
                ViewThatFits(in: .horizontal) {
                    buttons(compact: false)
                    buttons(compact: true)
                }
                .opacity(confirming ? 0.5 : 1)
            }
            if confirming {
                InlineConfirm(question: removeQuestion, confirmTitle: tr("Remove", "제거"),
                              cancel: { confirming = false }, confirm: { deletions.delete(folder) })
                    .padding(.horizontal, Metrics.inset)
                    .padding(.bottom, Space.medium)
                    .transition(Motion.reveal)
            }
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    DetailSection(title: tr("Location", "위치"), rule: false) {
                        VStack(spacing: 0) {
                            info(tr("Path", "경로"), missing ? tr("Can’t find this folder. It may have been moved or renamed.",
                                                                "폴더를 찾을 수 없어요. 옮겨졌거나 이름이 바뀌었을 수 있어요.") : path,
                                 warning: missing, first: true, help: missing ? nil : fullPath)
                            info(tr("Files", "파일"), Self.contents(files.map(\.kind)))
                        }
                    }
                    if !meetings.isEmpty {
                        DetailSection(title: tr("Meetings saved here", "여기에 저장하는 회의")) {
                            VStack(spacing: 2) {
                                ForEach(meetings) { meeting in
                                    LinkRow(title: meeting.name, value: saved(by: meeting)) {
                                        navigation.meeting = meeting.id
                                        navigation.page = .meetings
                                    }
                                }
                            }
                        }
                    }
                    if !files.isEmpty {
                        DetailSection(title: tr("Latest files", "최근 파일")) {
                            VStack(spacing: 2) {
                                ForEach(files.prefix(5)) { file in
                                    TranscriptRow(recording: file.recording, selected: false, fullDate: true, trailing: file.kind.name) {
                                        navigation.open(transcript: file.recording.id)
                                        navigation.showsSummary = file.kind == .summary
                                    }
                                }
                            }
                            .padding(.horizontal, -8)
                        }
                    }
                }
                .padding(.horizontal, Metrics.inset)
                .padding(.bottom, Space.large)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .animation(Motion.expand, value: confirming)
        .onRequest([.delete]) { _ in confirming = true }
    }

    /// "2 transcripts, 6 summaries"
    private static func contents(_ kinds: [FileKind]) -> String {
        let summaries = kinds.count { $0 == .summary }
        let transcripts = kinds.count - summaries
        let parts = [
            transcripts == 0 ? nil : AppLanguage.transcripts(transcripts),
            summaries == 0 ? nil : tr(summaries == 1 ? "1 summary" : "\(summaries) summaries", "요약 \(summaries)개"),
        ].compactMap(\.self)
        return parts.isEmpty ? tr("Empty", "비어 있음") : parts.joined(separator: ", ")
    }

    /// "Transcript, Summary": what a meeting saves here.
    private func saved(by meeting: Meeting) -> String {
        [
            meeting.folderID == folder.id ? FileKind.transcript.name : nil,
            savesSummaries(meeting) ? FileKind.summary.name : nil,
        ].compactMap(\.self).joined(separator: ", ")
    }

    /// Show in Finder, or Locate… for a folder that moved, and Remove. `compact` keeps only icons.
    private func buttons(compact: Bool) -> some View {
        HStack(spacing: 6) {
            if missing {
                ActionButton(tr("Locate…", "위치 찾기…"), action: locate)
            } else {
                ActionButton(tr("Show in Finder", "Finder에서 보기"), systemImage: "arrow.up.forward.app", iconOnly: compact) {
                    NSWorkspace.shared.activateFileViewerSelecting([folder.url])
                }
            }
            ActionButton(tr("Remove from list", "목록에서 제거"), systemImage: "minus.circle", kind: .danger, iconOnly: compact) {
                confirming = true
            }
        }
        .fixedSize()
    }

    private func info(_ title: String, _ value: String, warning: Bool = false, first: Bool = false,
                      help: String? = nil) -> some View {
        HStack(spacing: Space.medium) {
            Text(title).textRole(.body)
            Spacer(minLength: Space.medium)
            Text(value)
                .textRole(.secondary)
                .foregroundStyle(warning ? Palette.warning : Palette.secondary)
                .lineLimit(1)
                .truncationMode(.head)
                .help(help ?? "")
        }
        .frame(height: Metrics.formRow)
        .overlay(alignment: .top) {
            if !first {
                Hairline()
            }
        }
    }

    /// The last two folders, as in a transcript's header: "exports › 04_회의록".
    private var path: String {
        folder.path.split(separator: "/", omittingEmptySubsequences: true).suffix(2).joined(separator: " › ")
    }

    /// All of it, in the tooltip: "~ › Documents › exports › 04_회의록".
    private var fullPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let shown = folder.path.hasPrefix(home) ? "~" + folder.path.dropFirst(home.count) : folder.path
        return shown.split(separator: "/", omittingEmptySubsequences: true).joined(separator: " › ")
    }

    /// Files stay where they are. What saves here goes on in Tact: meetings, and recordings without one.
    private var removeQuestion: String {
        let count = meetings.count
        let isDefault = settings.transcriptFolderID == folder.id
            || settings.summaryFolderID == folder.id && settings.makesSummaries(in: library)
        let savers = [
            count == 0 ? nil : tr(count == 1 ? "1 meeting" : "\(count) meetings", "회의 \(count)개"),
            isDefault ? tr("recordings without a meeting", "회의를 고르지 않은 녹음") : nil,
        ].compactMap(\.self)
        guard !savers.isEmpty else {
            return tr("Remove \(folder.name) from Tact? Its files stay.", "\(folder.name) 폴더를 목록에서 제거할까요? 파일은 그대로 남아요.")
        }
        return tr("Remove \(folder.name) from Tact? Its files stay, and \(savers.joined(separator: " and ")) will save in Tact.",
                  "\(folder.name) 폴더를 목록에서 제거할까요? 파일은 그대로 남아요. \(savers.joined(separator: "와 "))\(isDefault ? "은" : "는") 앞으로 Tact에 저장돼요.")
    }

    /// A folder that was moved or renamed: point Tact at where it is now.
    private func locate() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = tr("Use This Folder", "이 폴더 사용")
        panel.directoryURL = folder.url.deletingLastPathComponent()
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        var moved = folder
        moved.path = url.path
        moved.name = url.lastPathComponent
        try? library.update(moved)
        queue.saveMissingFiles { Languages.name($0) }
        summarizer.saveMissingFiles()
    }
}

/// Picks a folder in Finder and adds it as a Save to choice.
@MainActor
enum FolderChooser {
    /// The folder that was added, or the one on the list already.
    @discardableResult
    static func choose(for queue: ProcessingQueue) -> Folder? {
        let library = queue.library
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = tr("Add Folder", "폴더 추가")
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else {
            return nil
        }
        if let known = library.folders.first(where: { $0.path == url.path }) {
            return known
        }
        let last = library.folders.map(\.position).max() ?? -1
        let folder = Folder(name: url.lastPathComponent, path: url.path, position: last + 1)
        try? library.save(folder)
        return library.folder(folder.id)
    }
}

extension FileKind {
    @MainActor var name: String {
        switch self {
        case .transcript: tr("Transcript", "회의록")
        case .summary: tr("Summary", "요약")
        }
    }
}

extension Recording {
    /// Its files that are in a folder, or were when Tact last saw them.
    func files(in folder: Folder) -> [FileKind] {
        let inside = folder.path + "/"
        var kinds: [FileKind] = []
        if summaryPath?.hasPrefix(inside) == true {
            kinds.append(.summary)
        }
        if exportPath?.hasPrefix(inside) == true {
            kinds.append(.transcript)
        }
        return kinds
    }
}
