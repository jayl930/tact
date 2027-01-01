import DesignSystem
import SwiftUI
import TactCore

/// Where a meeting is kept, and for how long its audio is.
struct IntroSaving: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        IntroPage(title: tr("Everything is saved in Tact", "모든 기록은 Tact에 저장돼요"),
                  note: tr("Saved in Tact by default. Add a folder only if you also want Markdown files.",
                           "기본으로 Tact에 저장돼요. 별도 파일로도 남기고 싶을 때만 폴더를 추가해 주세요.")) {
            VStack(spacing: 14) {
                tact
                folder
                audio
            }
        }
    }

    private var tact: some View {
        IntroRow(title: SavePlace.tactName,
                 note: tr("Transcripts and summaries stay right here.\nRead, search, and play them back anytime.",
                          "대화와 요약은 항상 여기에 있어요.\n읽고, 검색하고, 다시 들을 수 있어요.")) { room in
            NotePicture(room: room)
        } control: {
            Text(tr("Always", "항상"))
                .textRole(.body)
                .foregroundStyle(Palette.secondary)
                .frame(height: Metrics.control)
        }
    }

    private var folder: some View {
        IntroRow(title: tr("Folder", "폴더"),
                 note: tr("Also saves as Markdown files—easy to use with AI tools or other apps. Each meeting can have its own folder.",
                          "Markdown 파일로도 저장해요.\nAI 도구에 넘기거나 다른 앱에서 열기 좋아요.")) { room in
            FilesPicture(room: room)
        } control: {
            IntroFolder()
        }
    }

    private var audio: some View {
        IntroRow(title: tr("Keep audio", "오디오 보관"),
                 note: tr("Audio is deleted after this period.\nNotes and transcripts always stay.",
                          "이 기간이 지나면 오디오만 삭제돼요.\n텍스트 기록은 계속 남아요.")) { room in
            AudioPicture(room: room, days: settings.keepRecordings.days)
        } control: {
            PopUpValue(label: tr("Keep audio", "오디오 보관"), value: settings.keepRecordings.title, width: 140) {
                ForEach(AppSettings.KeepRecordings.allCases, id: \.self) { time in
                    MenuRow(time.title, trailing: time == settings.keepRecordings ? "checkmark" : nil) {
                        settings.keepRecordings = time
                    }
                }
            }
        }
    }
}

/// Adds a folder that notes without a meeting are saved in from then on, then says which one. Folders that are
/// only on the list are no reason to say so: the cards can be opened again long after the setup.
private struct IntroFolder: View {
    @Environment(Library.self) private var library
    @Environment(ProcessingQueue.self) private var queue
    @Environment(AppSettings.self) private var settings

    var body: some View {
        if let folder = library.folder(settings.transcriptFolderID) {
            HStack(spacing: 6) {
                Text(place(of: folder))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Palette.secondary)
                    .accessibilityHidden(true)
            }
            .textRole(.secondary)
            .frame(maxWidth: 180, alignment: .trailing)
            .fixedSize(horizontal: true, vertical: false)
            .frame(height: Metrics.control)
            .help(folder.path)
        } else {
            ActionButton(tr("Add folder", "폴더 추가"), action: add)
        }
    }

    private func add() {
        guard let folder = FolderChooser.choose(for: queue) else {
            return
        }
        settings.transcriptFolderID = folder.id
        // Summaries may have a folder of their own already, picked in Settings.
        if library.folder(settings.summaryFolderID) == nil {
            settings.summaryFolderID = folder.id
        }
    }

    /// "Documents › Meetings", with the names Finder shows.
    private func place(of folder: Folder) -> String {
        let parent = folder.url.deletingLastPathComponent().path
        return FileManager.default.displayName(atPath: parent) + " › " + folder.name
    }
}

// MARK: Pictures

/// The top of a note's page. It goes on below the picture.
private struct NotePicture: View {
    let room: CGSize

    var body: some View {
        let team = Someone.team
        let scale = max(0.4, min(1, (room.width - 40) / 264))
        let height = max(0, room.height - 22) / scale + 20
        VStack(alignment: .leading, spacing: 12) {
            Text(Someone.weekly).font(.system(size: 15, weight: .semibold))
            line(team[0], [176, 120])
            line(team[1], [150])
            line(team[2], [164, 92])
        }
        .padding([.top, .horizontal], Space.standard)
        .frame(width: 264, height: height, alignment: .topLeading)
        .raised(Palette.background, radius: 11)
        .scaled(scale, from: CGSize(width: 264, height: height))
        .offset(x: (room.width - 264 * scale) / 2, y: 22)
    }

    private func line(_ person: Someone, _ widths: [CGFloat]) -> some View {
        HStack(alignment: .top, spacing: 10) {
            IntroFace(person: person, size: 24)
            VStack(alignment: .leading, spacing: 6) {
                Text(person.name).font(.system(size: 11, weight: .semibold))
                ForEach(widths, id: \.self) { IntroGrayLine(width: $0) }
            }
        }
    }
}

/// A folder with two notes as Markdown files.
private struct FilesPicture: View {
    let room: CGSize

    var body: some View {
        IntroFitted(size: CGSize(width: 264, height: 106), room: room) {
            VStack(alignment: .leading, spacing: 0) {
                row("folder", tr("Meetings", "회의"), isFolder: true)
                Hairline().padding(.horizontal, 12)
                row("doc.text", tr("12-22 Weekly sync.md", "12-22 주간 회의.md"))
                row("doc.text", tr("12-21 Customer call.md", "12-21 고객 미팅.md"))
            }
            .padding(.vertical, 6)
            .raised(Palette.background, radius: 11)
        }
    }

    private func row(_ icon: String, _ name: String, isFolder: Bool = false) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .foregroundStyle(isFolder ? Palette.text : Palette.secondary)
                .frame(width: 16)
            Text(name).lineLimit(1)
        }
        .textRole(.secondary, emphasized: isFolder)
        .padding(.horizontal, 12)
        .frame(height: 31)
    }
}

/// Recorded audio, today's at the right. What is past its time is dimmed.
private struct AudioPicture: View {
    let room: CGSize
    /// How long audio is kept; nil for as long as the note.
    let days: Int?

    private static let heights: [CGFloat] = (0..<44).map { bar in
        let place = Double(bar)
        let wave = sin(place * 0.55) + 0.6 * sin(place * 0.23 + 1)
        return CGFloat(max(4, abs(wave) * 30))
    }

    /// The bars that are past their time.
    private var gone: Int { days == nil ? 0 : 16 }

    var body: some View {
        IntroFitted(size: CGSize(width: 261, height: 74), room: room) {
            VStack(spacing: 8) {
                HStack(spacing: 3) {
                    ForEach(Self.heights.indices, id: \.self) { bar in
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(bar < gone ? Palette.off : Palette.text)
                            .opacity(bar < gone ? 0.55 : 1)
                            .frame(width: 3, height: Self.heights[bar])
                    }
                }
                .frame(height: 52)
                HStack {
                    if let days {
                        Text(tr("\(days) days ago", "\(days)일 전"))
                    }
                    Spacer()
                    Text(tr("Today", "오늘"))
                }
                .textRole(.small)
                .foregroundStyle(Palette.secondary)
                .frame(height: 14)
            }
        }
    }
}
