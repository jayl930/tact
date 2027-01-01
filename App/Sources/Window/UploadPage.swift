import AppKit
import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit
import UniformTypeIdentifiers

/// Transcribe one file recorded elsewhere. Drop it (or choose it), check what it is in one card,
/// press the wave button. No list: a finished file opens as a transcript, and lives on Transcripts.
struct UploadPage: View {
    @Environment(Library.self) private var library
    @Environment(Uploader.self) private var uploader
    @Environment(AppSettings.self) private var settings
    @State private var choosingPeople = false
    @State private var dropTargeted = false
    @FocusState private var typingName: Bool

    /// The card's width: the file, its settings and the button line up in it.
    private static let card: CGFloat = 460

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HeaderBand { PageTitle(tr("Transcribe a file", "파일 업로드")) }
            Hairline()
            if let file = uploader.file {
                ScrollView {
                    VStack(spacing: 0) {
                        fileRow(file)
                        options(file)
                            .opacity(uploader.isRunning ? 0.45 : 1)
                            .disabled(uploader.isRunning)
                        TranscribeControl { start(file) }
                            .padding(.top, 18)
                        problem
                    }
                    .frame(width: Self.card)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 88)
                    .padding(.bottom, Space.xlarge)
                }
                .scrollBounceBehavior(.basedOnSize)
                .transition(Motion.dissolve)
            } else {
                empty.transition(Motion.dissolve)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(Motion.fade, value: uploader.file)
        .animation(Motion.fade, value: uploader.isRunning)
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty, !uploader.isRunning else {
                return false
            }
            uploader.pick(urls)
            return true
        } isTargeted: { dropTargeted = $0 }
        // ⌘O from anywhere, or ⌘N here. After this update, since the panel holds the app until it closes.
        .onRequest([.upload, .new], initial: true) { _ in
            if !uploader.isRunning {
                Task { choose() }
            }
        }
    }

    // MARK: Before a file

    /// No box: two file cards and a line. A file held over the page lifts the front card.
    private var empty: some View {
        VStack(spacing: Space.medium) {
            FileStack(lifted: dropTargeted)
                .padding(.bottom, Space.tight)
            Text(dropTargeted ? tr("Drop to add", "놓으면 추가돼요") : tr("Drag a recording here", "여기에 녹음 파일을 끌어다 놓으세요"))
                .textRole(.section)
                .contentTransition(.opacity)
            HStack(spacing: 4) {
                Text(tr("or", "또는")).foregroundStyle(Palette.secondary)
                Button(action: choose) {
                    Text(tr("choose a file", "파일 선택"))
                        .underline(color: Palette.outline)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
            }
            .textRole(.secondary)
            .opacity(dropTargeted ? 0 : 1)
            problem
        }
        .animation(Motion.swap, value: dropTargeted)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, Metrics.band)
    }

    @ViewBuilder private var problem: some View {
        if let unreadable = uploader.unreadable {
            message(tr("Tact can’t read “\(unreadable.lastPathComponent)”. Choose an audio file or a video with sound.",
                       "“\(unreadable.lastPathComponent)” 파일을 읽을 수 없어요. 오디오 파일이나 소리가 포함된 동영상을 선택해 주세요."))
        } else if let error = uploader.error {
            message(ErrorText.show(error))
        } else if uploader.leftOthers {
            message(tr("Tact transcribes one file at a time.", "한 번에 한 파일씩 변환할 수 있어요."), color: Palette.secondary)
        }
    }

    private func message(_ text: String, color: Color = Palette.failed) -> some View {
        Text(text)
            .textRole(.secondary)
            .foregroundStyle(color)
            .multilineTextAlignment(.center)
            .frame(maxWidth: Self.card)
            .padding(.top, 12)
    }

    // MARK: File

    /// The file's icon, name, length and when it was recorded, and × to take it away again.
    private func fileRow(_ file: AudioFile) -> some View {
        HStack(spacing: Space.medium) {
            Image(systemName: "waveform")
                .font(.system(size: 16))
                .foregroundStyle(Palette.text.opacity(0.85))
                .frame(width: 40, height: 40)
                .background(Palette.control, in: RoundedRectangle(cornerRadius: Radius.card))
            VStack(alignment: .leading, spacing: 3) {
                Text(file.url.lastPathComponent)
                    .textRole(.section)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(meta(file)).textRole(.small).monospacedDigit().foregroundStyle(Palette.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if !uploader.isRunning {
                Button(action: uploader.clear) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Palette.secondary)
                        .frame(width: 24, height: 24)
                        .background(Palette.track, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.pressable)
                .help(tr("Remove", "제거"))
                .accessibilityLabel(tr("Remove file", "파일 제거"))
                .transition(Motion.dissolve)
            }
        }
        .padding(.bottom, Space.standard)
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
        uploader.pick([url])
    }

    // MARK: Meeting

    private var meeting: Meeting? {
        uploader.choice.isNew ? nil : library.meetings.first { $0.id == uploader.choice.meetingID } ?? library.meetings.first
    }
    private var languages: [String] { Languages.supported }
    private var attendees: [UUID] { meeting.map { library.attendees(of: $0).map(\.id) } ?? uploader.choice.attendeeIDs }
    private var others: Int? {
        AttendeeLimit.others(meeting == nil ? uploader.choice.others : meeting?.others, with: attendees.count)
    }

    private var pickedLanguage: String {
        Languages.offered(uploader.choice.language ?? meeting?.language ?? SpokenLanguage.auto)
    }

    private var folder: Folder? {
        if uploader.choice.place == .tact {
            return nil
        }
        // One picked here, unless it was taken off the list since.
        return library.folder(uploader.choice.place?.folderID)
            ?? library.folder(meeting == nil ? settings.transcriptFolderID : meeting?.folderID)
    }

    /// One box of rows, values at the end. A new meeting also gets a name and its people.
    private func options(_ file: AudioFile) -> some View {
        @Bindable var uploader = uploader
        return VStack(spacing: 0) {
            setting(tr("Meeting", "회의"), first: true) {
                PopUpValue(label: tr("Meeting", "회의"), value: meeting?.name ?? tr("New meeting", "새 회의"), width: 260, plain: true) {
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
                    // The hint is drawn here: a plain field's own prompt stays on the left even when the text is right-aligned.
                    TextField("", text: $uploader.choice.name)
                        .textFieldStyle(.plain)
                        .textRole(.secondary)
                        .multilineTextAlignment(.trailing)
                        .focused($typingName)
                        .frame(maxWidth: 240)
                        .background(alignment: .trailing) {
                            if uploader.choice.name.isEmpty {
                                Text(AppLanguage.current.untitledMeeting(file.recordedAt ?? Date()))
                                    .textRole(.secondary)
                                    .foregroundStyle(Palette.secondary)
                                    .lineLimit(1)
                                    .allowsHitTesting(false)
                            }
                        }
                        .accessibilityLabel(tr("Meeting name", "회의 이름"))
                }
            }
            setting(tr("Attendees", "참여자")) { people }
            setting(tr("Language", "언어")) {
                PopUpValue(label: tr("Language", "언어"), value: Languages.shown(pickedLanguage), plain: true) {
                    ForEach(languages, id: \.self) { code in
                        MenuRow(Languages.choice(code), trailing: code == pickedLanguage ? "checkmark" : nil) { uploader.choice.language = code }
                    }
                }
            }
            setting(tr("Save to", "저장 위치")) {
                PlacePopUp(label: tr("Save to", "저장 위치"), folderID: folder?.id, plain: true) { uploader.choice.place = $0 }
            }
        }
        .padding(.horizontal, 14)
        .background(Palette.faint, in: RoundedRectangle(cornerRadius: Radius.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Palette.hairline))
        .animation(Motion.expand, value: meeting?.id)
    }

    /// A row with a line above it, except the first.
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
            Text(AppLanguage.people(attendees.count, others: others,
                                    nobody: meeting == nil ? tr("Add people", "사람 추가") : tr("Anyone", "전체")))
                .textRole(.secondary)
                .foregroundStyle(Palette.secondary)
        }
        .frame(height: Metrics.control)
        if meeting == nil {
            Button { choosingPeople.toggle() } label: {
                HStack(spacing: 5) {
                    row
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Palette.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .popover(isPresented: $choosingPeople, arrowEdge: .bottom) {
                PeoplePicker(ids: $uploader.choice.attendeeIDs, others: $uploader.choice.others) { choosingPeople = false }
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
        uploader.choice.place = nil
    }

    private func start(_ file: AudioFile) {
        let name = uploader.choice.name.trimmingCharacters(in: .whitespacesAndNewlines)
        uploader.start(LaunchDraft(
            meetingID: meeting?.id,
            title: meeting?.name ?? (name.isEmpty ? AppLanguage.current.untitledMeeting(file.recordedAt ?? Date()) : name),
            mode: meeting?.mode ?? .auto,
            language: pickedLanguage,
            folderID: folder?.id,
            attendeeIDs: attendees,
            others: others
        ))
    }
}

/// Two file cards, the front one with a wave on it. Lifted while a file is held over the page.
private struct FileStack: View {
    let lifted: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(Palette.tile)
                .frame(width: 44, height: 52)
                .rotationEffect(.degrees(-10))
                .offset(x: -10, y: 4)
            RoundedRectangle(cornerRadius: 8)
                .fill(Palette.control)
                .frame(width: 44, height: 52)
                .overlay {
                    Image(systemName: "waveform")
                        .font(.system(size: 17))
                        .foregroundStyle(Palette.text.opacity(0.85))
                }
                .shadow(color: .black.opacity(lifted ? 0.4 : 0), radius: 10, y: 8)
                .rotationEffect(.degrees(6))
                .offset(x: 10, y: lifted ? -6 : 0)
                .scaleEffect(lifted ? 1.04 : 1)
        }
        .frame(width: 84, height: 64)
        .animation(Motion.lift, value: lifted)
        .accessibilityHidden(true)
    }
}

/// The Transcribe button, which grows into the progress bar, like Record does in the popover.
private struct TranscribeControl: View {
    @Environment(Uploader.self) private var uploader
    @Environment(ProcessingQueue.self) private var queue
    @Environment(Library.self) private var library
    @Environment(NeuralEngineStore.self) private var neuralEngine
    let start: () -> Void
    @State private var hovering = false

    var body: some View {
        let running = uploader.isRunning
        VStack(spacing: 10) {
            GrowingBox(grown: running, hovering: hovering) {
                Button(action: start) {
                    MiniWave(scale: 1.25)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(running)
                .help(tr("Transcribe", "변환"))
                .accessibilityLabel(tr("Transcribe", "변환"))
                // The box draws the outline that darkens under the pointer, around the button.
                .reportsHover(to: $hovering)
                .opacity(running ? 0 : 1)
                .accessibilityHidden(running)
                if running {
                    progress.transition(Motion.reveal)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var progress: some View {
        let fraction = current?.fraction ?? preparing ?? 0
        return HStack(spacing: 14) {
            VStack(spacing: 8) {
                HStack {
                    Text(phase)
                    Spacer()
                    Text("\(Int(fraction * 100))%").monospacedDigit().numberRoll(Int(fraction * 100))
                        .foregroundStyle(Palette.secondary)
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

    /// How far macOS is with the model this waits for. Nothing is transcribed meanwhile.
    private var preparing: Double? {
        queue.current == nil ? neuralEngine.progress : nil
    }

    private var phase: String {
        if let current {
            return current.stage.title
        }
        if preparing != nil {
            return tr("Optimizing for this Mac", "이 Mac에 맞게 최적화 중")
        }
        let recording = uploader.recordingID.flatMap(library.recording)
        if recording?.nextAttemptAt != nil {
            return tr("Trying again soon", "곧 다시 시도해요")
        }
        // Queued behind another recording, or still being copied.
        return queue.current == nil ? EngineProgress.Stage.loading.title : tr("Waiting", "대기 중")
    }
}

/// The thin progress line on Upload and in an unfinished transcript. It eases forward; when a new task
/// starts it again from less, it is there at once instead of running backwards.
struct ProgressBar: View {
    let fraction: Double
    var color = Palette.on
    @State private var shown: Double

    init(fraction: Double, color: Color = Palette.on) {
        self.fraction = fraction
        self.color = color
        _shown = State(initialValue: fraction)
    }

    var body: some View {
        GeometryReader { space in
            Capsule().fill(Palette.track)
            Capsule().fill(color).frame(width: space.size.width * min(max(shown, 0), 1))
        }
        .frame(height: 4)
        .onChange(of: fraction) { old, new in
            withAnimation(new < old ? nil : Motion.progress) { shown = new }
        }
        .accessibilityElement()
        .accessibilityValue("\(Int(fraction * 100))%")
    }
}
