import AppKit
import DesignSystem
import SwiftUI
import TactAudio
import TactCore
import TactEngineKit

/// Where playback is in the transcript.
struct TranscriptCursor: Equatable {
    var line: Int
    /// Position of the word within the line.
    var word: Int
}

struct TranscriptDetail: View {
    @Environment(Library.self) private var library
    @Environment(ProcessingQueue.self) private var queue
    let recording: Recording
    @State private var player = TrackPlayer()
    /// Nil until something was played.
    @State private var cursor: TranscriptCursor?
    /// The paragraph whose speaker row is open.
    @State private var openSpeaker: Int?
    /// The paragraph being corrected, and its text so far.
    @State private var editing: TranscriptParagraph?
    @State private var draft = ""
    @State private var fileWasEdited = false
    @State private var confirmingDelete = false
    @State private var confirmingAgain = false
    @State private var title: String
    @State private var renaming = false
    @FocusState private var editingTitle: Bool

    init(recording: Recording) {
        self.recording = recording
        _title = State(initialValue: recording.title)
    }

    private var languageName: String { Languages.name(recording.language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                heading
                Spacer(minLength: 0)
                moreMenu
            }
            .padding(EdgeInsets(top: 16, leading: 24, bottom: 10, trailing: 18))

            if let result = recording.result {
                let paragraphs = Transcript.paragraphs(result.segments)
                speakerChips(result)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
                Rectangle().fill(Palette.hairline).frame(height: 1)
                text(result, paragraphs: paragraphs)
                if player.duration > 0 {
                    PlayerBar(player: player, stretches: stretches(paragraphs, in: result))
                }
            } else {
                unfinished
            }
        }
        .background {
            if let segments = recording.result?.segments {
                CursorTracker(player: player, segments: segments, language: recording.language, cursor: $cursor)
            }
        }
        .task(id: hasAudio) {
            if hasAudio {
                await player.load(recording.tracks.map { URL(fileURLWithPath: $0.path) })
            } else {
                player.unload()
            }
        }
        .onDisappear {
            saveEdit()
            player.unload()
        }
        .alert(tr("The transcript file was edited", "회의록 파일이 수정됐습니다"), isPresented: $fileWasEdited) {
            Button(tr("Overwrite", "덮어쓰기")) {
                _ = try? queue.export(recording.id, languageName: languageName, force: true)
            }
            Button(tr("Keep my edits", "파일 그대로 두기"), role: .cancel) {}
        } message: {
            Text(tr("The change is saved in Tact. Overwrite the file with it? Your edits in the file will be lost.",
                    "바뀐 내용은 Tact에 저장됐습니다. 파일도 덮어쓸까요? 파일에서 직접 고친 내용은 사라집니다."))
        }
        .confirmationDialog(tr("Delete \"\(recording.title)\"?", "\"\(recording.title)\" 회의록을 삭제할까요?"), isPresented: $confirmingDelete) {
            Button(tr("Delete", "삭제"), role: .destructive) {
                try? queue.delete(recording.id)
            }
            Button(tr("Cancel", "취소"), role: .cancel) {}
        } message: {
            Text(tr("The transcript is removed from Tact. Its audio and Markdown file move to the Trash.",
                    "Tact에서 회의록이 삭제되고, 오디오와 Markdown 파일은 휴지통으로 이동합니다."))
        }
        .confirmationDialog(tr("Transcribe again?", "다시 변환할까요?"), isPresented: $confirmingAgain) {
            Button(tr("Transcribe again", "다시 변환")) { queue.transcribeNow(recording.id) }
            Button(tr("Cancel", "취소"), role: .cancel) {}
        } message: {
            Text(tr("The text you corrected in this transcript will be replaced.", "이 회의록에서 직접 고친 내용이 바뀝니다."))
        }
    }

    /// Being recorded, its files are still growing.
    private var hasAudio: Bool { !recording.audioDeleted && recording.status != .recording }

    // MARK: Header

    private var heading: some View {
        VStack(alignment: .leading, spacing: 5) {
            // A plain title until clicked, so the window never opens with the cursor in it.
            if renaming {
                TextField(tr("Meeting", "회의"), text: $title)
                    .textFieldStyle(.plain)
                    .font(.system(size: 18, weight: .semibold))
                    .focused($editingTitle)
                    .onSubmit { editingTitle = false }
                    .onChange(of: editingTitle) { _, editing in
                        if !editing {
                            rename()
                        }
                    }
                    .onAppear { editingTitle = true }
                    .onExitCommand {
                        title = recording.title
                        editingTitle = false
                    }
                    .accessibilityLabel(tr("Title", "제목"))
            } else {
                Button(action: startRenaming) {
                    Text(recording.title)
                        .font(.system(size: 18, weight: .semibold))
                        .kerning(-0.3)
                        .lineLimit(1)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tr("Click to rename", "클릭해서 이름 변경"))
                .accessibilityHint(tr("Rename", "이름 변경"))
            }
            HStack(spacing: 8) {
                Text(meta).lineLimit(1)
                if let path = recording.exportPath {
                    Text("·").foregroundStyle(Palette.off)
                    FolderLink(file: URL(fileURLWithPath: path))
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(Palette.secondary)
        }
    }

    private var meta: String {
        let app = AppLanguage.current
        return [app.dayAndTime(recording.startedAt), app.length(recording.duration), languageName].joined(separator: " · ")
    }

    private var moreMenu: some View {
        Menu {
            Button(tr("Rename", "이름 변경"), action: startRenaming)
            if recording.status == .processing || recording.status == .queued {
                Button(tr("Stop transcribing", "변환 중지")) { queue.stop(recording.id) }
            } else if recording.status == .done, !recording.audioDeleted {
                Button(tr("Transcribe again", "다시 변환")) {
                    if recording.result?.edited == true {
                        confirmingAgain = true
                    } else {
                        queue.transcribeNow(recording.id)
                    }
                }
            }
            if recording.status != .recording {
                Divider()
                Button(tr("Delete", "삭제"), role: .destructive) { confirmingDelete = true }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Palette.secondary)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel(tr("More", "더 보기"))
    }

    private func startRenaming() {
        title = recording.title
        renaming = true
    }

    private func rename() {
        renaming = false
        checkFile(try? queue.rename(recording.id, to: title, languageName: languageName))
    }

    /// Asks before overwriting when a change couldn't be written because the user edited the file.
    private func checkFile(_ written: Bool?) {
        if written == false {
            fileWasEdited = true
        }
    }

    // MARK: Speakers

    private func label(_ speaker: Speaker, in result: MeetingResult) -> String {
        TranscriptRenderer.label(for: speaker, in: result, names: library.names, language: .current)
    }

    private func speakerChips(_ result: MeetingResult) -> some View {
        FlowLayout(spacing: 6) {
            ForEach(result.speakers.sorted { $0.talkTime > $1.talkTime }, id: \.index) { speaker in
                let person = speaker.personID.flatMap(library.person)
                HStack(spacing: 6) {
                    SpeakerAvatar(person: person, size: 16)
                    Text(label(speaker, in: result)).font(.system(size: 12)).lineLimit(1)
                }
                .padding(.leading, 4)
                .padding(.trailing, 9)
                .frame(height: 24)
                .background(person == nil ? .clear : Palette.tile, in: Capsule())
                .overlay {
                    if person == nil {
                        Capsule().strokeBorder(Palette.secondary, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func stretches(_ paragraphs: [TranscriptParagraph], in result: MeetingResult) -> [PlayerBar.Stretch] {
        let colors = Dictionary(uniqueKeysWithValues: result.speakers.map { speaker in
            (speaker.index, speaker.personID.flatMap(library.person).map { Palette.lane($0.colorIndex) } ?? Palette.unnamedLane)
        })
        return paragraphs.map { .init(start: $0.start, end: $0.end, color: colors[$0.speaker] ?? Palette.unnamedLane) }
    }

    // MARK: Text

    private func text(_ result: MeetingResult, paragraphs: [TranscriptParagraph]) -> some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(paragraphs) { paragraph in
                        let speaker = result.speakers.first { $0.index == paragraph.speaker }
                        ParagraphView(
                            recording: recording,
                            result: result,
                            paragraph: paragraph,
                            person: speaker?.personID.flatMap(library.person),
                            name: speaker.map { label($0, in: result) } ?? tr("Speaker", "화자"),
                            cursor: cursor,
                            playing: player.isPlaying,
                            canPlay: player.duration > 0,
                            speakerOpen: openSpeaker == paragraph.id,
                            draft: editing?.id == paragraph.id ? $draft : nil,
                            toggleSpeaker: {
                                withAnimation(.easeInOut(duration: 0.25)) {
                                    openSpeaker = openSpeaker == paragraph.id ? nil : paragraph.id
                                }
                            },
                            setPerson: { person in
                                checkFile(try? queue.relabel(recording.id, speaker: paragraph.speaker, as: person, languageName: languageName))
                            },
                            play: { line in
                                saveEdit()
                                player.play(from: result.segments[line].start)
                            },
                            edit: { startEditing(paragraph, in: result) },
                            save: saveEdit,
                            cancel: { editing = nil }
                        )
                        .id(paragraph.id)
                    }
                }
                .padding(EdgeInsets(top: 18, leading: 24, bottom: 24, trailing: 24))
            }
            .onChange(of: cursor?.line) { _, line in
                if let line, let paragraph = paragraphs.first(where: { $0.lines.contains(line) }) {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        scroll.scrollTo(paragraph.id, anchor: anchor(of: line, in: paragraph, of: result))
                    }
                }
            }
        }
    }

    /// Nil scrolls just enough to show the paragraph. One that may not fit on screen is lined up by
    /// how far into it the line is, which keeps the line in view.
    private func anchor(of line: Int, in paragraph: TranscriptParagraph, of result: MeetingResult) -> UnitPoint? {
        let lengths = paragraph.lines.map { (line: $0, count: result.segments[$0].text.count) }
        let total = lengths.reduce(0) { $0 + $1.count }
        guard total > 300 else {
            return nil
        }
        let before = lengths.prefix { $0.line < line }.reduce(0) { $0 + $1.count }
        return UnitPoint(x: 0, y: Double(before) / Double(total))
    }

    private func startEditing(_ paragraph: TranscriptParagraph, in result: MeetingResult) {
        saveEdit()
        player.pause()
        draft = Transcript.text(of: paragraph, in: result.segments, language: recording.language)
        editing = paragraph
    }

    private func saveEdit() {
        guard let paragraph = editing else {
            return
        }
        editing = nil
        checkFile(try? queue.edit(recording.id, lines: paragraph.lines, text: draft, languageName: languageName))
    }

    // MARK: No transcript yet

    private var unfinished: some View {
        let progress = queue.current.flatMap { $0.recordingID == recording.id ? $0.progress : nil }
        return VStack(spacing: 14) {
            Text(progress?.stage.title ?? recording.statusText(queue) ?? "").font(.system(size: 13, weight: .medium))
            if let progress {
                ProgressBar(fraction: progress.fraction).frame(width: 220)
            }
            if let error = recording.lastError {
                Text(ErrorText.show(error))
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }
            if recording.status == .processing || recording.status == .queued {
                PlainButton(tr("Stop", "중지")) { queue.stop(recording.id) }
            } else if recording.status != .recording, !recording.audioDeleted {
                PlainButton(recording.status == .failed ? tr("Try again", "다시 시도") : tr("Transcribe", "변환")) {
                    queue.transcribeNow(recording.id)
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// "Notes › Standups": the last two folders of a transcript's file. Click shows the file in Finder.
private struct FolderLink: View {
    let file: URL
    @State private var hovering = false

    var body: some View {
        Button {
            let shown = FileManager.default.fileExists(atPath: file.path) ? file : file.deletingLastPathComponent()
            NSWorkspace.shared.activateFileViewerSelecting([shown])
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "folder").font(.system(size: 11))
                Text(file.deletingLastPathComponent().pathComponents.filter { $0 != "/" }.suffix(2).joined(separator: " › "))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .underline(hovering)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(tr("Show in Finder", "Finder에서 보기"))
        .accessibilityHint(tr("Show in Finder", "Finder에서 보기"))
    }
}

/// A person's avatar, or a dashed "?" for a voice without a name.
struct SpeakerAvatar: View {
    let person: Person?
    let size: CGFloat

    var body: some View {
        if let person {
            Avatar(initial: person.initial, color: Palette.person(person.colorIndex), size: size, ring: .clear)
        } else {
            Text("?")
                .font(.system(size: size * 0.45, weight: .medium))
                .foregroundStyle(Palette.secondary)
                .frame(width: size, height: size)
                .overlay(Circle().strokeBorder(Palette.secondary, style: StrokeStyle(lineWidth: 1, dash: [2.5, 2])))
                .accessibilityHidden(true)
        }
    }
}

/// Turns the playing time into a line and word. A view of its own, so only it redraws with every tick.
private struct CursorTracker: View {
    let player: TrackPlayer
    let segments: [Segment]
    let language: String
    @Binding var cursor: TranscriptCursor?

    var body: some View {
        Color.clear.onChange(of: player.position) { _, now in
            guard now > 0, let line = Transcript.line(at: now, in: segments) else {
                cursor = nil
                return
            }
            let words = Transcript.words(of: segments[line], language: language)
            let next = TranscriptCursor(line: line, word: words.lastIndex { $0.start <= now } ?? 0)
            if cursor != next {
                cursor = next
            }
        }
    }
}

/// Play, the time, who speaks when, and the speed.
struct PlayerBar: View {
    struct Stretch: Equatable {
        var start: Double
        var end: Double
        var color: Color
    }

    let player: TrackPlayer
    let stretches: [Stretch]

    var body: some View {
        HStack(spacing: 12) {
            Button {
                if player.isPlaying {
                    player.pause()
                } else {
                    player.play()
                }
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 10))
                    .frame(width: 30, height: 30)
                    .background(Palette.tile, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.isPlaying ? tr("Pause", "일시 정지") : tr("Play", "재생"))
            Text(Self.clock(player.position)).frame(minWidth: 30, alignment: .leading)
            GeometryReader { space in
                ZStack(alignment: .leading) {
                    Canvas { context, size in
                        for stretch in stretches {
                            let x = stretch.start / player.duration * size.width
                            let width = max(1, (stretch.end - stretch.start) / player.duration * size.width)
                            context.fill(Path(CGRect(x: x, y: 0, width: width, height: size.height)), with: .color(stretch.color.opacity(0.85)))
                        }
                    }
                    .background(Palette.track)
                    Rectangle().fill(Palette.played).frame(width: player.position / player.duration * space.size.width)
                }
                .frame(height: 8)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onEnded { drag in
                    player.seek(to: drag.location.x / space.size.width * player.duration)
                })
            }
            .frame(height: 24)
            .accessibilityElement()
            .accessibilityLabel(tr("Position", "재생 위치"))
            .accessibilityValue(Self.clock(player.position))
            .accessibilityAdjustableAction { direction in
                player.seek(to: player.position + (direction == .increment ? 10 : -10))
            }
            Text(Self.clock(player.duration))
            Button { player.setRate(player.rate == 1 ? 1.5 : player.rate == 1.5 ? 2 : 1) } label: {
                Text(player.rate == 1.5 ? "1.5×" : "\(Int(player.rate))×").frame(width: 30, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("Speed", "속도"))
        }
        .font(.system(size: 11))
        .monospacedDigit()
        .foregroundStyle(Palette.secondary)
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }

    /// "1:04", "1:02:09"
    static func clock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        return total >= 3600
            ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
            : String(format: "%d:%02d", total / 60, total % 60)
    }
}
