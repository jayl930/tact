import AppKit
import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit
import UniformTypeIdentifiers

/// Transcribe one file recorded elsewhere. The list holds the latest uploads; beside it, drop a file,
/// pick which meeting it was, press Transcribe.
struct UploadPage: View {
    @Environment(Library.self) private var library
    @Environment(Navigation.self) private var navigation
    @Environment(Uploader.self) private var uploader
    @Environment(ProcessingQueue.self) private var queue
    @State private var choosingPeople = false
    @State private var dropTargeted = false
    @FocusState private var typingName: Bool

    var body: some View {
        ListDetail {
            ListColumn(title: tr("Transcribe a file", "파일 업로드")) {
                recentUploads
            }
        } detail: {
            VStack(alignment: .leading, spacing: 0) {
                HeaderBand { header }
                Hairline()
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if let file = uploader.file {
                            options(file)
                                .opacity(uploader.isRunning ? 0.6 : 1)
                                .disabled(uploader.isRunning)
                            TranscribeControl(ready: folder != nil) { start(file) }
                                .padding(.top, Space.large)
                        } else {
                            dropArea
                        }
                        problem
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Metrics.inset)
                    .padding(.top, uploader.file == nil ? Space.large : Space.small)
                    .padding(.bottom, Space.xlarge)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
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

    /// The file's name with its length and when it was recorded, or "New file" before there is one.
    @ViewBuilder private var header: some View {
        if let file = uploader.file {
            Image(systemName: "waveform")
                .font(.system(size: 14))
                .foregroundStyle(Palette.secondary)
                .padding(.trailing, 4)
            Text(file.url.lastPathComponent)
                .textRole(.title)
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
            Spacer(minLength: Space.small)
            Text(meta(file)).textRole(.small).monospacedDigit().foregroundStyle(Palette.secondary).lineLimit(1)
            if !uploader.isRunning {
                ActionButton(tr("Replace", "바꾸기"), kind: .quiet, action: choose)
            }
        } else {
            PageTitle(tr("New file", "새 파일"))
            Spacer(minLength: Space.small)
        }
    }

    @ViewBuilder private var problem: some View {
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
            Text(tr("Recent uploads", "최근 업로드"))
                .textRole(.small)
                .foregroundStyle(Palette.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, Space.tight)
            ForEach(recordings) { recording in
                TranscriptRow(recording: recording, selected: false) { navigation.open(transcript: recording.id) }
            }
        }
    }

    // MARK: Meeting

    private var meeting: Meeting? {
        uploader.choice.isNew ? nil : library.meetings.first { $0.id == uploader.choice.meetingID } ?? library.meetings.first
    }
    private var languages: [String] { Languages.supported }
    private var attendees: [UUID] { meeting.map { library.attendees(of: $0).map(\.id) } ?? uploader.choice.attendeeIDs }

    private var pickedLanguage: String {
        [uploader.choice.language, meeting?.language].compactMap { $0 }.first(where: languages.contains) ?? languages[0]
    }

    private var folder: Folder? {
        library.folder(uploader.choice.folderID ?? meeting?.folderID)
    }

    /// The same rows as a meeting's recording settings. A new meeting also gets a name and its people.
    private func options(_ file: AudioFile) -> some View {
        @Bindable var uploader = uploader
        return VStack(alignment: .leading, spacing: 0) {
            setting(tr("Meeting", "회의"), first: true) {
                PopUpValue(label: tr("Meeting", "회의"), value: meeting?.name ?? tr("New meeting", "새 회의"), width: 260) {
                    ForEach(library.meetings) { saved in
                        MenuRow(saved.name, trailing: saved.id == meeting?.id ? "checkmark" : nil) { pick(saved.id) }
                    }
                    if !library.meetings.isEmpty {
                        MenuDivider()
                    }
                    MenuRow(tr("New meeting", "새 회의"), trailing: meeting == nil ? "checkmark" : nil) { pick(nil) }
                }
            }
            if meeting == nil {
                setting(tr("Name", "이름")) {
                    // Left empty, it is called after the day and time it was recorded.
                    TextField(hint: AppLanguage.current.untitledMeeting(file.recordedAt ?? Date()), text: $uploader.choice.name)
                        .textFieldStyle(.plain)
                        .textRole(.secondary)
                        .multilineTextAlignment(.trailing)
                        .padding(.horizontal, Space.small)
                        .focused($typingName)
                        .frame(width: 260, height: Metrics.control)
                        .background(Palette.tile, in: RoundedRectangle(cornerRadius: Radius.control))
                        .focusRing(typingName)
                        .accessibilityLabel(tr("Meeting name", "회의 이름"))
                }
            }
            setting(tr("Attendees", "참석자")) { people }
            setting(tr("Language", "언어")) {
                PopUpValue(label: tr("Language", "언어"), value: Languages.shown(pickedLanguage)) {
                    ForEach(languages, id: \.self) { code in
                        MenuRow(Languages.name(code), trailing: code == pickedLanguage ? "checkmark" : nil) { uploader.choice.language = code }
                    }
                }
            }
            setting(tr("Save to", "저장 위치")) {
                PopUpValue(label: tr("Save to", "저장 위치"), value: folder?.name ?? tr("Add folder", "폴더 추가")) {
                    ForEach(library.folders) { choice in
                        MenuRow(choice.name, trailing: choice.id == folder?.id ? "checkmark" : nil) { uploader.choice.folderID = choice.id }
                    }
                    if library.folders.isEmpty {
                        MenuRow(tr("Add folder", "폴더 추가")) { FolderChooser.choose(for: queue) }
                    }
                }
            }
        }
        .animation(Motion.row, value: meeting?.id)
    }

    /// A row with a line above it, except the first, as on the Meetings page.
    private func setting(_ title: String, first: Bool = false, @ViewBuilder value: () -> some View) -> some View {
        HStack(spacing: Space.medium) {
            Text(title).textRole(.body)
            Spacer(minLength: 0)
            value()
        }
        .frame(height: Metrics.formRow)
        .overlay(alignment: .top) {
            if !first {
                Hairline()
            }
        }
    }

    /// A saved meeting's people, or a button to pick them for a new one.
    @ViewBuilder
    private var people: some View {
        @Bindable var uploader = uploader
        let row = HStack(spacing: 8) {
            if !attendees.isEmpty {
                PeopleAvatars(ids: attendees, size: 22)
            }
            Text(attendees.isEmpty
                 ? (meeting == nil ? tr("Add people", "사람 추가") : tr("Anyone", "전체"))
                 : AppLanguage.people(attendees.count))
                .textRole(.secondary)
                .foregroundStyle(Palette.secondary)
        }
        .frame(height: Metrics.control)
        if meeting == nil {
            Button { choosingPeople.toggle() } label: {
                row
                    .padding(.horizontal, Space.small)
                    .background(Palette.tile, in: RoundedRectangle(cornerRadius: Radius.control))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .popover(isPresented: $choosingPeople, arrowEdge: .bottom) {
                PeoplePicker(ids: $uploader.choice.attendeeIDs) { choosingPeople = false }
                    .frame(width: 272)
            }
        } else {
            row
        }
    }

    /// Another meeting brings its own defaults.
    private func pick(_ id: UUID?) {
        uploader.choice.isNew = id == nil
        uploader.choice.meetingID = id
        uploader.choice.language = nil
        uploader.choice.folderID = nil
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
