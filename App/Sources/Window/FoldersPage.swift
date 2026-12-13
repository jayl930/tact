import AppKit
import DesignSystem
import SwiftUI
import TactCore

/// Where transcripts are saved. These are exactly the choices under Save to; nothing else.
struct FoldersPage: View {
    @Environment(Library.self) private var library
    @Environment(ProcessingQueue.self) private var queue
    /// Asks first when transcripts are still on their way to it.
    @State private var removing: Folder?
    /// Asks in the row itself otherwise.
    @State private var confirming: Folder.ID?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("Folders", "폴더")).font(.system(size: 20, weight: .semibold)).kerning(-0.3)
                    Text(tr("Where Tact saves transcripts. These are the choices under Save to.", "회의록을 저장할 폴더예요. 녹음할 때 저장 위치로 선택할 수 있어요."))
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.secondary)
                }
                Spacer()
                Button { FolderChooser.choose(for: queue) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus").font(.system(size: 9, weight: .bold))
                        Text(tr("Add folder", "폴더 추가")).font(.system(size: 12, weight: .semibold))
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .foregroundStyle(Palette.buttonForeground)
                    .background(Palette.buttonBackground, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.pressable)
            }
            .padding(.bottom, 16)

            if library.folders.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "folder")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(Palette.secondary)
                    Text(tr("No folders yet", "아직 폴더가 없어요")).font(.system(size: 15, weight: .semibold))
                    Text(tr("Add a folder to start recording. Transcripts are saved there as Markdown files.",
                            "폴더를 추가하면 녹음을 시작할 수 있어요. 회의록은 폴더에 Markdown 파일로 저장돼요."))
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 300)
                }
                .padding(.bottom, 60)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(library.folders) { folder in
                            FolderRow(
                                folder: folder,
                                transcripts: library.recordings.filter { $0.folderID == folder.id }.count,
                                confirming: confirming == folder.id,
                                ask: {
                                    // Transcripts still on their way here need more than a line to explain.
                                    if unsaved(in: folder) > 0 {
                                        removing = folder
                                    } else {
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
                        }
                        Text(tr("Removing a folder only takes it off this list. Files stay where they are.",
                                "목록에서 제거해도 폴더 안의 파일은 삭제되지 않아요."))
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 14)
                            .padding(.horizontal, 14)
                    }
                }
                .padding(.horizontal, -14)
            }
        }
        .padding(EdgeInsets(top: 22, leading: 28, bottom: 22, trailing: 28))
        .frame(maxWidth: 620)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .confirmationDialog(
            removing.map { tr("Remove \($0.name)?", "\($0.name) 폴더를 제거할까요?") } ?? "",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { folder in
            Button(tr("Remove", "제거"), role: .destructive) { try? library.delete(folder) }
            Button(tr("Cancel", "취소"), role: .cancel) {}
        } message: { folder in
            let count = unsaved(in: folder)
            if let next = library.folders.first(where: { $0.id != folder.id }) {
                Text(tr("\(AppLanguage.transcripts(count)) not saved here yet will go to \(next.name).",
                        "아직 저장하지 않은 회의록 \(count)개는 \(next.name) 폴더에 저장돼요."))
            } else {
                Text(tr("\(AppLanguage.transcripts(count)) not saved here yet will wait until you add a folder.",
                        "아직 저장하지 않은 회의록 \(count)개는 폴더를 추가하면 저장돼요."))
            }
        }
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
                Text(folder.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(missing ? tr("Can’t find this folder. It may have been moved or renamed.", "폴더를 찾을 수 없어요. 옮겨졌거나 이름이 바뀌었을 수 있어요.") : subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(missing ? Palette.warning : Palette.secondary)
                    .lineLimit(missing ? 2 : 1)
            }
            Spacer(minLength: 8)
            if confirming {
                HStack(spacing: 8) {
                    Text(tr("Remove from Tact? Files stay.", "목록에서 제거할까요? 파일은 그대로 남아요."))
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(1)
                    HeaderButton(tr("Cancel", "취소"), style: .quiet, action: cancel)
                    HeaderButton(tr("Remove", "제거"), style: .destructive, action: remove)
                }
                .fixedSize()
            } else if missing {
                HStack(spacing: 6) {
                    OutlineButton(tr("Locate…", "위치 찾기…"), action: locate)
                    OutlineButton(tr("Remove", "제거"), action: ask)
                }
                .fixedSize()
            } else {
                HStack(spacing: 18) {
                    TextAction(title: tr("Show in Finder", "Finder에서 보기")) { NSWorkspace.shared.activateFileViewerSelecting([folder.url]) }
                    TextAction(title: tr("Remove", "제거"), action: ask)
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
        .animation(.easeOut(duration: 0.15), value: hovering)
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

/// Plain secondary-grey text button that turns primary on hover.
private struct TextAction: View {
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12)).contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .foregroundStyle(hovering ? Palette.text : Palette.secondary)
        .onHover { hovering = $0 }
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
