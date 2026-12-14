import AppKit
import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit
import UniformTypeIdentifiers

/// Transcribe one file recorded elsewhere: drop it, pick which meeting it was, press Transcribe.
struct UploadPage: View {
    @Environment(Library.self) private var library
    @Environment(Navigation.self) private var navigation
    @Environment(Uploader.self) private var uploader
    @Environment(ProcessingQueue.self) private var queue
    @State private var direction = 1
    @State private var choosingPeople = false
    @State private var dropTargeted = false

    var body: some View {
        ColumnPage(title: tr("Transcribe a file", "파일 업로드"),
                   subtitle: tr("Drop a recording and Tact transcribes it like a meeting.", "녹음 파일을 올리면 텍스트로 변환해 회의록을 만들어요.")) {
            VStack(alignment: .leading, spacing: 0) {
                if let file = uploader.file {
                    fileRow(file)
                    options(file)
                        .opacity(uploader.isRunning ? 0.6 : 1)
                        .disabled(uploader.isRunning)
                    TranscribeControl(ready: folder != nil) { start(file) }
                        .padding(.top, 18)
                } else {
                    dropArea
                    recentUploads
                }
                if let unreadable = uploader.unreadable {
                    Text(tr("Tact can’t read “\(unreadable.lastPathComponent)”. Use an audio file, or a video with sound.",
                            "“\(unreadable.lastPathComponent)” 파일을 읽을 수 없어요. 오디오 파일이나 소리가 있는 동영상을 사용해 주세요."))
                        .textRole(.secondary)
                        .foregroundStyle(Palette.failed)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 12)
                } else if let error = uploader.error {
                    Text(ErrorText.show(error))
                        .textRole(.secondary)
                        .foregroundStyle(Palette.failed)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 12)
                }
            }
            // The file's options are tiles made for this width.
            .frame(maxWidth: 440, alignment: .leading)
        }
        .animation(.easeInOut(duration: 0.3), value: uploader.isRunning)
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first, !uploader.isRunning else {
                return false
            }
            uploader.pick(url)
            return true
        } isTargeted: { dropTargeted = $0 }
        // ⌘O from anywhere, or ⌘N here. After this update, since the panel holds the app until it closes.
        .onRequest([.upload, .new], initial: true) { _ in
            if !uploader.isRunning {
                Task { choose() }
            }
        }
    }

    // MARK: File

    private var dropArea: some View {
        Button(action: choose) {
            VStack(spacing: 10) {
                Image(systemName: "waveform.badge.plus")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(Palette.secondary)
                Text(dropTargeted ? tr("Drop to add", "놓으면 추가돼요") : tr("Drop an audio file", "오디오 파일을 끌어다 놓으세요"))
                    .textRole(.section)
                Text(tr("or click to choose · m4a, mp3, wav, video", "또는 클릭해서 선택 · m4a, mp3, wav, 동영상"))
                    .textRole(.small)
                    .foregroundStyle(Palette.secondary)
                    .opacity(dropTargeted ? 0 : 1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 180)
            .background(dropTargeted ? Palette.tile : Palette.faint, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                // A file held over it: the dashes close into a solid line and the box leans in.
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(
                        dropTargeted ? Palette.text : uploader.unreadable != nil ? Palette.failed : Palette.outline,
                        style: StrokeStyle(lineWidth: 1.5, dash: dropTargeted ? [] : [5, 4])
                    )
            }
            .scaleEffect(dropTargeted ? 1.01 : 1)
            .animation(.easeOut(duration: 0.15), value: dropTargeted)
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.pressableRow)
    }

    private func fileRow(_ file: AudioFile) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform").font(.system(size: 14)).foregroundStyle(Palette.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.url.lastPathComponent).textRole(.body).lineLimit(1).truncationMode(.middle)
                Text(meta(file)).textRole(.small).monospacedDigit().foregroundStyle(Palette.secondary)
            }
            Spacer()
            if !uploader.isRunning {
                ActionButton(tr("Replace", "바꾸기"), kind: .quiet, action: choose)
            }
        }
        .frame(height: 52)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }

    private func meta(_ file: AudioFile) -> String {
        let app = AppLanguage.current
        let length = app.length(file.duration)
        guard let date = file.recordedAt else {
            return length
        }
        return length + " · " + tr("recorded \(app.date(date)), \(app.time(date))", "\(app.date(date)) \(app.time(date))")
    }

    /// Says what it is for, takes only what Tact can read, and opens where the last file came from.
    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .movie]
        panel.message = tr("Choose a recording to transcribe", "변환할 녹음 파일을 선택해 주세요")
        panel.prompt = tr("Choose", "선택")
        if let folder = UserDefaults.standard.url(forKey: "uploadFolder") {
            panel.directoryURL = folder
        }
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        UserDefaults.standard.set(url.deletingLastPathComponent(), forKey: "uploadFolder")
        uploader.pick(url)
    }

    /// The last few files transcribed here, with how far each one is; a click opens its transcript.
    @ViewBuilder private var recentUploads: some View {
        let recordings = uploader.recent.compactMap(library.recording)
        if !recordings.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("Recent uploads", "최근 업로드"))
                    .textRole(.secondary, emphasized: true)
                    .padding(.horizontal, 8)
                    .padding(.bottom, Space.tight)
                ForEach(recordings) { recording in
                    TranscriptRow(recording: recording, selected: false) { navigation.open(transcript: recording.id) }
                }
            }
            .padding(.horizontal, -8)
            .padding(.top, Space.large)
        }
    }

    // MARK: Meeting

    private var count: Int { library.meetings.count + 1 }
    private var meeting: Meeting? {
        uploader.choice.isNew ? nil : library.meetings.first { $0.id == uploader.choice.meetingID } ?? library.meetings.first
    }
    /// Saved meetings, then "New meeting".
    private var index: Int { library.meetings.firstIndex { $0.id == meeting?.id } ?? library.meetings.count }
    private var languages: [String] { Languages.supported }
    private var attendees: [UUID] { meeting.map { library.attendees(of: $0).map(\.id) } ?? uploader.choice.attendeeIDs }

    private var pickedLanguage: String {
        [uploader.choice.language, meeting?.language].compactMap { $0 }.first(where: languages.contains) ?? languages[0]
    }

    private var folder: Folder? {
        library.folder(uploader.choice.folderID ?? meeting?.folderID)
    }

    private func options(_ file: AudioFile) -> some View {
        @Bindable var uploader = uploader
        return VStack(alignment: .leading, spacing: 0) {
            // Nothing to flip through until a meeting is saved.
            if count > 1 {
                HStack(spacing: 4) {
                    Text(tr("\(index + 1) of \(count)", "\(index + 1) / \(count)"))
                        .textRole(.small)
                        .monospacedDigit()
                        .foregroundStyle(Palette.secondary)
                    Spacer()
                    IconButton(systemImage: "chevron.left", label: tr("Previous meeting", "이전 회의")) { move(by: -1) }
                    IconButton(systemImage: "chevron.right", label: tr("Next meeting", "다음 회의")) { move(by: 1) }
                }
                .padding(.bottom, 6)
            }
            VStack(alignment: .leading, spacing: 8) {
                Group {
                    if let meeting {
                        Text(meeting.name).lineLimit(1)
                    } else {
                        // Left empty, it is called what the file is.
                        TextField(hint: AppLanguage.current.untitledMeeting(file.recordedAt ?? Date()), text: $uploader.choice.name)
                            .textFieldStyle(.plain)
                            .accessibilityLabel(tr("Meeting name", "회의 이름"))
                    }
                }
                .textRole(.title)
                .frame(height: 28)
                people
            }
            .id(meeting?.id)
            .transition(.push(from: direction > 0 ? .trailing : .leading))
            .clipped()
            .padding(.bottom, 14)
            tiles
        }
        .padding(.top, 22)
    }

    @ViewBuilder
    private var people: some View {
        @Bindable var uploader = uploader
        let row = HStack(spacing: 8) {
            if !attendees.isEmpty {
                PeopleAvatars(ids: attendees, size: 22)
            } else if meeting == nil {
                Image(systemName: "plus")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 22, height: 22)
                    .overlay(Circle().strokeBorder(Palette.off, style: StrokeStyle(lineWidth: 1, dash: [2, 2])))
            }
            Text(attendees.isEmpty
                 ? (meeting == nil ? tr("Add people", "사람 추가") : tr("Anyone", "전체"))
                 : AppLanguage.people(attendees.count))
                .textRole(.secondary)
        }
        .foregroundStyle(Palette.secondary)
        .frame(height: 24)
        .contentShape(Rectangle())
        if meeting == nil {
            Button { choosingPeople.toggle() } label: { row }
                .buttonStyle(.plain)
                .popover(isPresented: $choosingPeople, arrowEdge: .bottom) {
                    PeoplePicker(ids: $uploader.choice.attendeeIDs) { choosingPeople = false }
                        .frame(width: 272)
                }
        } else {
            row
        }
    }

    private var tiles: some View {
        HStack(spacing: 8) {
            TileFace(label: tr("Language", "언어"), value: Languages.name(pickedLanguage),
                     position: languages.firstIndex(of: pickedLanguage) ?? 0, count: languages.count,
                     hint: tr("Click for the next language", "눌러서 다음 언어로 변경")) {
                let next = Self.next(languages, after: pickedLanguage)
                withAnimation(.smooth(duration: 0.35)) { uploader.choice.language = next }
            }
            if let folder {
                let ids = library.folders.map(\.id)
                TileFace(label: tr("Save to", "저장 위치"), value: folder.name,
                         position: ids.firstIndex(of: folder.id) ?? 0, count: ids.count, hint: folder.name) {
                    withAnimation(.smooth(duration: 0.35)) { uploader.choice.folderID = Self.next(ids, after: folder.id) }
                }
            } else {
                TileFace(label: tr("Save to", "저장 위치"), value: tr("Add folder", "폴더 추가"), position: 0, count: 0, muted: true) {
                    FolderChooser.choose(for: queue)
                }
            }
        }
    }

    private static func next<T: Equatable>(_ list: [T], after value: T) -> T {
        guard let i = list.firstIndex(of: value) else {
            return list.first ?? value
        }
        return list[(i + 1) % list.count]
    }

    /// Another meeting brings its own defaults.
    private func move(by step: Int) {
        direction = step
        withAnimation(.smooth(duration: 0.35)) {
            let next = (index + step + count) % count
            uploader.choice.isNew = next == library.meetings.count
            uploader.choice.meetingID = library.meetings.indices.contains(next) ? library.meetings[next].id : nil
            uploader.choice.language = nil
            uploader.choice.folderID = nil
        }
    }

    private func start(_ file: AudioFile) {
        let name = uploader.choice.name.trimmingCharacters(in: .whitespacesAndNewlines)
        uploader.start(LaunchDraft(
            meetingID: meeting?.id,
            title: meeting?.name ?? (name.isEmpty ? AppLanguage.current.untitledMeeting(file.recordedAt ?? Date()) : name),
            mode: meeting?.mode ?? .inPerson,
            language: pickedLanguage,
            folderID: folder?.id,
            attendeeIDs: attendees
        ))
    }
}

/// The Transcribe button, which grows into the progress bar, like Record does in the popover.
private struct TranscribeControl: View {
    @Environment(Uploader.self) private var uploader
    @Environment(ProcessingQueue.self) private var queue
    @Environment(Library.self) private var library
    let ready: Bool
    let start: () -> Void
    @State private var hovering = false

    var body: some View {
        let running = uploader.isRunning
        let shape = RoundedRectangle(cornerRadius: running ? 12 : 20, style: .circular)
        VStack(spacing: 10) {
            ZStack {
                shape
                    .fill(running ? Palette.tile : Palette.faint)
                    .overlay {
                        shape.strokeBorder(running ? .clear : hovering ? Palette.outlineHover : Palette.outline, lineWidth: 1.5)
                    }
                Button(action: start) {
                    HStack(spacing: 8) {
                        MiniWave()
                        Text(tr("Transcribe", "변환")).textRole(.section)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(running || !ready)
                .onHover { hovering = $0 }
                .animation(Motion.hover, value: hovering)
                .opacity(running ? 0 : 1)
                .accessibilityHidden(running)
                if running {
                    progress.transition(.opacity)
                }
            }
            .frame(height: running ? 60 : 40)
            .opacity(ready || running ? 1 : 0.4)
            if running {
                Text(tr("You can close this window. The transcript opens when it's done.",
                        "창을 닫아도 변환은 계속돼요. 끝나면 회의록이 열려요."))
                    .textRole(.small)
                    .foregroundStyle(Palette.secondary)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var progress: some View {
        let fraction = current?.fraction ?? 0
        return HStack(spacing: 14) {
            VStack(spacing: 8) {
                HStack {
                    Text(phase)
                    Spacer()
                    Text("\(Int(fraction * 100))%").monospacedDigit().foregroundStyle(Palette.secondary)
                }
                .textRole(.secondary)
                ProgressBar(fraction: fraction)
            }
            Button(action: uploader.cancel) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 28, height: 28)
                    .background(Palette.track, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(tr("Cancel", "취소"))
            .accessibilityLabel(tr("Cancel", "취소"))
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
    }

    /// Progress, once it is this file's turn.
    private var current: EngineProgress? {
        queue.current.flatMap { $0.recordingID == uploader.recordingID ? $0.progress : nil }
    }

    private var phase: String {
        if let current {
            return current.stage.title
        }
        let recording = uploader.recordingID.flatMap(library.recording)
        if recording?.nextAttemptAt != nil {
            return tr("Trying again soon", "곧 다시 시도해요")
        }
        // Queued behind another recording, or still being copied.
        return queue.current == nil ? EngineProgress.Stage.loading.title : tr("Waiting", "대기 중")
    }
}

/// The thin progress line on Upload and in an unfinished transcript.
struct ProgressBar: View {
    let fraction: Double
    var color = Palette.on

    var body: some View {
        GeometryReader { space in
            Capsule().fill(Palette.track)
            Capsule().fill(color).frame(width: space.size.width * min(max(fraction, 0), 1))
        }
        .frame(height: 4)
        .animation(.linear(duration: 0.3), value: fraction)
        .accessibilityElement()
        .accessibilityValue("\(Int(fraction * 100))%")
    }
}
