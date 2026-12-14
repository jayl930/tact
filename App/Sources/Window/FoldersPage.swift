import AppKit
import DesignSystem
import SwiftUI
import TactCore

/// Where transcripts are saved. These are exactly the choices under Save to; nothing else.
struct FoldersPage: View {
    @Environment(Library.self) private var library
    @Environment(ProcessingQueue.self) private var queue
    /// Asks under the row, with more to say, when transcripts are still on their way to it.
    @State private var removing: Folder?
    /// Asks in the row itself otherwise.
    @State private var confirming: Folder.ID?

    var body: some View {
        ColumnPage(title: tr("Folders", "폴더"),
                   subtitle: tr("Where Tact saves transcripts. These are the choices under Save to.",
                                "회의록을 저장할 폴더예요. 녹음할 때 저장 위치로 선택할 수 있어요.")) {
            ActionButton(tr("Add folder", "폴더 추가"), systemImage: "plus") { FolderChooser.choose(for: queue) }
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                if library.folders.isEmpty {
                    VStack(spacing: Space.small) {
                        Image(systemName: "folder")
                            .font(.system(size: 26, weight: .light))
                            .foregroundStyle(Palette.secondary)
                        Text(tr("No folders yet", "아직 폴더가 없어요")).textRole(.section)
                        Text(tr("Add a folder to start recording. Transcripts are saved there as Markdown files.",
                                "폴더를 추가하면 녹음을 시작할 수 있어요. 회의록은 폴더에 Markdown 파일로 저장돼요."))
                            .textRole(.secondary)
                            .foregroundStyle(Palette.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 300)
                    }
                    .frame(maxWidth: .infinity, minHeight: 320)
                } else {
                    VStack(spacing: 2) {
                        ForEach(library.folders) { folder in
                            FolderRow(
                                folder: folder,
                                transcripts: library.recordings.filter { $0.folderID == folder.id }.count,
                                confirming: confirming == folder.id,
                                ask: {
                                    // Transcripts still on their way here need more than a line to explain.
                                    if unsaved(in: folder) > 0 {
                                        confirming = nil
                                        removing = folder
                                    } else {
                                        removing = nil
                                        confirming = folder.id
                                    }
                                },
                                cancel: { confirming = nil },
                                remove: {
                                    confirming = nil
                                    try? library.delete(folder)
                                },
                                locate: { locate(folder) }
                            )
                            if removing?.id == folder.id {
                                InlineConfirm(question: removeQuestion(folder), confirmTitle: tr("Remove", "제거"),
                                              cancel: { removing = nil },
                                              confirm: {
                                                  removing = nil
                                                  try? library.delete(folder)
                                              })
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, Space.tight)
                                    .transition(Motion.reveal)
                            }
                        }
                    }
                    // The highlight has real inset; the rows sit 14 pt wider so their text lines up with the title.
                    .padding(.horizontal, -14)
                    .animation(Motion.row, value: library.folders.map(\.id))
                    .animation(Motion.row, value: removing?.id)
                }
            }
        }
        .onRequest([.new]) { _ in
            Task { FolderChooser.choose(for: queue) }
        }
    }

    /// Transcripts still on their way to the folder go to another one, or wait for a new one.
    private func removeQuestion(_ folder: Folder) -> String {
        let count = unsaved(in: folder)
        if let next = library.folders.first(where: { $0.id != folder.id }) {
            return tr("Remove \(folder.name)? \(AppLanguage.transcripts(count)) not saved here yet will go to \(next.name).",
                      "\(folder.name) 폴더를 제거할까요? 아직 저장하지 않은 회의록 \(count)개는 \(next.name) 폴더에 저장돼요.")
        }
        return tr("Remove \(folder.name)? \(AppLanguage.transcripts(count)) not saved here yet will wait until you add a folder.",
                  "\(folder.name) 폴더를 제거할까요? 아직 저장하지 않은 회의록 \(count)개는 폴더를 추가하면 저장돼요.")
    }

    /// A folder that was moved or renamed: point Tact at where it is now.
    private func locate(_ folder: Folder) {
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
    }

    /// Recordings that would still save their transcript here.
    private func unsaved(in folder: Folder) -> Int {
        library.recordings.filter { $0.folderID == folder.id && $0.exportPath == nil }.count
    }
}

private struct FolderRow: View {
    let folder: Folder
    let transcripts: Int
    let confirming: Bool
    let ask: () -> Void
    let cancel: () -> Void
    let remove: () -> Void
    let locate: () -> Void
    @State private var hovering = false

    var body: some View {
        let missing = !FileManager.default.fileExists(atPath: folder.path)
        HStack(spacing: 12) {
            Image(systemName: "folder")
                .font(.system(size: 16, weight: .light))
                .foregroundStyle(Palette.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(folder.name).textRole(.section).lineLimit(1)
                Text(missing ? tr("Can’t find this folder. It may have been moved or renamed.", "폴더를 찾을 수 없어요. 옮겨졌거나 이름이 바뀌었을 수 있어요.") : subtitle)
                    .textRole(.small)
                    .foregroundStyle(missing ? Palette.warning : Palette.secondary)
                    .lineLimit(missing ? 2 : 1)
            }
            Spacer(minLength: 8)
            if confirming {
                HStack(spacing: 8) {
                    Text(tr("Remove from Tact? Files stay.", "목록에서 제거할까요? 파일은 그대로 남아요."))
                        .textRole(.secondary)
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(1)
                    ActionButton(tr("Cancel", "취소"), kind: .quiet, action: cancel)
                    ActionButton(tr("Remove", "제거"), kind: .destructive, action: remove)
                }
                .fixedSize()
            } else if missing {
                HStack(spacing: 6) {
                    ActionButton(tr("Locate…", "위치 찾기…"), action: locate)
                    ActionButton(tr("Remove", "제거"), action: ask)
                }
                .fixedSize()
            } else {
                HStack(spacing: 18) {
                    ActionButton(tr("Show in Finder", "Finder에서 보기"), kind: .quiet) { NSWorkspace.shared.activateFileViewerSelecting([folder.url]) }
                    ActionButton(tr("Remove", "제거"), kind: .quiet, action: ask)
                        .accessibilityLabel(tr("Remove \(folder.name)", "\(folder.name) 제거"))
                }
                .opacity(hovering ? 1 : 0)
            }
        }
        // The highlight has real inset; the list sits 14 pt wider so icon and text line up with the header.
        .padding(.horizontal, 14)
        .frame(height: 54)
        .background(hovering && !confirming ? Palette.rowHover : .clear, in: RoundedRectangle(cornerRadius: 10))
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .animation(Motion.swap, value: confirming)
        // The buttons are invisible until hover, which also hides them from VoiceOver.
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: tr("Show in Finder", "Finder에서 보기")) { NSWorkspace.shared.activateFileViewerSelecting([folder.url]) }
        .accessibilityAction(named: tr("Remove", "제거")) { ask() }
    }

    private var subtitle: String {
        let parent = folder.url.deletingLastPathComponent().lastPathComponent
        let count = transcripts == 0 ? tr("Empty", "비어 있음") : AppLanguage.transcripts(transcripts)
        return tr("In \(parent)", "\(parent) 안") + " · \(count)"
    }
}

/// Picks a folder in Finder and adds it as a Save to choice.
@MainActor
enum FolderChooser {
    static func choose(for queue: ProcessingQueue) {
        let library = queue.library
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = tr("Add Folder", "폴더 추가")
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        guard !library.folders.contains(where: { $0.path == url.path }) else {
            return
        }
        let last = library.folders.map(\.position).max() ?? -1
        try? library.save(Folder(name: url.lastPathComponent, path: url.path, position: last + 1))
        queue.saveMissingFiles { Languages.name($0) }
    }
}
