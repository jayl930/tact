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
    @Environment(Navigation.self) private var navigation
    @Environment(RecorderController.self) private var recorder
    let recording: Recording
    @State private var player = TrackPlayer()
    @AppStorage("playbackRate") private var rate = 1.0
    /// Nil until something was played.
    @State private var cursor: TranscriptCursor?
    /// The speaker whose menu is open.
    @State private var openSpeaker: Int?
    /// The paragraph being corrected, and its text so far.
    @State private var editing: TranscriptParagraph?
    @State private var draft = ""
    @State private var fileWasEdited = false
    @State private var confirmingDelete = false
    @State private var confirmingAgain = false
    @State private var renaming = false
    /// The text scrolls along with playback, until the user scrolls it themselves.
    @State private var following = true
    @State private var position = ScrollPosition(idType: TranscriptParagraph.ID.self)
    /// Where the text is scrolled to and where its paragraphs are on screen, kept without redrawing.
    @State private var layout = TextLayout()
    /// A sentence that was clicked is in view already, so the text stays where it is.
    @State private var clickedLine: Int?
    /// True once the player has looked at the audio, which may be gone from the disk.
    @State private var loaded = false

    private var languageName: String { Languages.name(recording.language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HeaderBand {
                EditableTitle(name: recording.title, size: TextRole.title.size, editing: $renaming) { title in
                    checkFile(try? queue.rename(recording.id, to: title, languageName: languageName))
                }
                Spacer(minLength: Space.small)
                moreMenu
            }
            heading
                .padding(.horizontal, Metrics.inset)
                .padding(.top, -Space.small)
                .padding(.bottom, Space.medium)

            if let result = recording.result {
                let paragraphs = Transcript.paragraphs(result)
                if !result.speakers.isEmpty {
                    speakerChips(result)
                        .padding(.horizontal, Metrics.inset)
                        .padding(.bottom, Space.medium)
                }
                Rectangle().fill(Palette.hairline).frame(height: 1)
                if paragraphs.isEmpty {
                    Text(tr("No speech in this recording", "이 녹음에는 말소리가 없어요"))
                        .textRole(.body)
                        .foregroundStyle(Palette.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    text(result, paragraphs: paragraphs)
                }
                if hasAudio, !loaded || player.duration > 0 {
                    PlayerBar(player: player, length: recording.duration, stretches: stretches(paragraphs, in: result)) { following = true }
                }
            } else {
                UnfinishedTranscript(recording: recording)
            }
        }
        .floatingMenu(width: 208, close: { openSpeaker = nil }, content: { height in
            if let result = recording.result, let speaker = result.speakers.first(where: { $0.index == openSpeaker }) {
                SpeakerMenu(recording: recording, result: result, speaker: speaker, height: height) { person in
                    openSpeaker = nil
                    checkFile(try? queue.relabel(recording.id, speaker: speaker.index, as: person, languageName: languageName))
                }
                .id(speaker.index)
            }
        })
        .background {
            if let segments = recording.result?.segments {
                CursorTracker(player: player, segments: segments, language: recording.language, cursor: $cursor)
            }
        }
        .task(id: hasAudio) {
            if hasAudio {
                player.setRate(Float(rate))
                await player.load(recording.tracks.map { URL(fileURLWithPath: $0.path) })
                loaded = !Task.isCancelled
            } else {
                player.unload()
            }
        }
        .onLeave {
            saveEdit()
            player.pause()
        }
        .onDisappear { player.unload() }
        .onChange(of: canEdit) {
            // The transcript is about to be replaced.
            saveEdit()
            openSpeaker = nil
        }
        // The mic would record it.
        .onChange(of: recorder.isRecording) { _, now in
            if now {
                player.pause()
            }
        }
        .onChange(of: player.rate) { _, now in rate = Double(now) }
        .onChange(of: player.isPlaying) { _, now in
            if now {
                following = true
            }
        }
        .alert(tr("The transcript file was edited", "회의록 파일이 수정됐어요"), isPresented: $fileWasEdited) {
            Button(tr("Overwrite", "덮어쓰기"), role: .destructive) {
                queue.export(recording.id, languageName: languageName, force: true)
            }
            Button(tr("Keep my edits", "파일 유지"), role: .cancel) {}
        } message: {
            Text(tr("The change is saved in Tact. Overwrite the file with it? Your edits in the file will be lost.",
                    "변경한 내용은 Tact에 저장됐어요. 파일도 덮어쓸까요? 파일에서 직접 수정한 내용은 사라져요."))
        }
        .confirmationDialog(tr("Delete \"\(recording.title)\"?", "\"\(recording.title)\" 회의록을 삭제할까요?"), isPresented: $confirmingDelete) {
            Button(tr("Delete", "삭제"), role: .destructive) {
                delete()
            }
            Button(tr("Cancel", "취소"), role: .cancel) {}
        } message: {
            Text(tr("The transcript is removed from Tact. Its audio and Markdown file move to the Trash.",
                    "Tact에서 회의록이 삭제되고, 오디오와 Markdown 파일은 휴지통으로 이동해요."))
        }
        .confirmationDialog(tr("Transcribe again?", "다시 변환할까요?"), isPresented: $confirmingAgain) {
            Button(tr("Transcribe again", "다시 변환")) { queue.transcribeNow(recording.id) }
            Button(tr("Cancel", "취소"), role: .cancel) {}
        } message: {
            Text(tr("The text you corrected in this transcript will be replaced.", "이 회의록에서 직접 수정한 내용은 사라져요."))
        }
    }

    /// Being recorded, its files are still growing.
    private var hasAudio: Bool { !recording.audioDeleted && recording.status != .recording }

    /// Not while it is transcribed again: the text and the speakers are about to change.
    private var canEdit: Bool { recording.status != .queued && recording.status != .processing }

    // MARK: Header

    private var heading: some View {
        VStack(alignment: .leading, spacing: Space.tight) {
            // A narrow window puts the folder on its own line rather than cut the date and length.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Text(meta).fixedSize()
                    if let path = recording.exportPath {
                        Text("·").foregroundStyle(Palette.off)
                        FolderLink(file: URL(fileURLWithPath: path)).fixedSize()
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(meta).lineLimit(1)
                    if let path = recording.exportPath {
                        FolderLink(file: URL(fileURLWithPath: path))
                    }
                }
            }
            .textRole(.secondary)
            .foregroundStyle(Palette.secondary)
            if recording.status == .done, let error = recording.lastError {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(ErrorText.show(error)).foregroundStyle(Palette.failed).fixedSize(horizontal: false, vertical: true)
                    if recording.fileNotSaved {
                        ActionButton(tr("Save again", "다시 저장"), kind: .quiet) {
                            checkFile(queue.export(recording.id, languageName: languageName, force: false))
                        }
                    }
                }
                .textRole(.secondary)
            }
            if recording.status == .done, recording.result?.speakersFailed == true {
                Text(tr("Couldn't tell the speakers apart. Transcribe again to retry.", "참석자를 구분하지 못했어요. 다시 변환하면 구분할 수도 있어요."))
                    .textRole(.secondary)
                    .foregroundStyle(Palette.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var meta: String {
        let app = AppLanguage.current
        return [app.dayAndTime(recording.startedAt), app.length(recording.duration), languageName].joined(separator: " · ")
    }

    private var moreMenu: some View {
        MoreMenu {
            MenuRow(tr("Rename", "이름 변경")) { renaming = true }
            if let path = recording.exportPath {
                MenuRow(tr("Show in Finder", "Finder에서 보기")) {
                    let file = URL(fileURLWithPath: path)
                    let shown = FileManager.default.fileExists(atPath: path) ? file : file.deletingLastPathComponent()
                    NSWorkspace.shared.activateFileViewerSelecting([shown])
                }
            }
            if recording.status == .processing || recording.status == .queued {
                MenuRow(tr("Stop transcribing", "변환 정지")) { queue.stop(recording.id) }
            } else if recording.result != nil, !recording.audioDeleted {
                MenuRow(tr("Transcribe again", "다시 변환")) {
                    if recording.result?.edited == true {
                        confirmingAgain = true
                    } else {
                        queue.transcribeNow(recording.id)
                    }
                }
            }
            if recording.status != .recording {
                MenuDivider()
                MenuRow(tr("Delete", "삭제"), danger: true) { confirmingDelete = true }
            }
        }
    }

    /// Asks before overwriting when a change couldn't be written because the user edited the file.
    private func checkFile(_ written: Bool?) {
        if written == false {
            fileWasEdited = true
        }
    }

    /// Goes on to the next one in the list, not back to the top.
    private func delete() {
        let listed = library.recordings.filter(navigation.filter.matches)
        let next = listed.firstIndex { $0.id == recording.id }.flatMap { index in
            listed.dropFirst(index + 1).first ?? listed.prefix(index).last
        }
        let left = try? queue.delete(recording.id)
        if library.recording(recording.id) == nil {
            navigation.transcript = next?.id
        }
        if let left {
            // This view is gone by now, so not a SwiftUI alert.
            let alert = NSAlert()
            alert.messageText = tr("The Markdown file is still there", "Markdown 파일은 남아 있어요")
            alert.informativeText = tr("It couldn't be moved to the Trash. You can delete it in Finder.",
                                       "휴지통으로 옮기지 못했어요. Finder에서 직접 삭제할 수 있어요.")
            alert.addButton(withTitle: tr("Show in Finder", "Finder에서 보기"))
            alert.addButton(withTitle: tr("Close", "닫기"))
            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.activateFileViewerSelecting([left])
            }
        }
    }

    // MARK: Speakers

    private func label(_ speaker: Speaker, in result: MeetingResult) -> String {
        TranscriptRenderer.label(for: speaker, in: result, names: library.names, language: .current)
    }

    private func speakerChips(_ result: MeetingResult) -> some View {
        FlowLayout(spacing: 6) {
            ForEach(result.speakers.sorted { $0.talkTime > $1.talkTime }, id: \.index) { speaker in
                let open = openSpeaker == speaker.index
                SpeakerChip(
                    person: speaker.personID.flatMap(library.person),
                    name: label(speaker, in: result),
                    number: TranscriptRenderer.number(of: speaker, in: result, names: library.names),
                    open: open
                ) {
                    openSpeaker = open ? nil : speaker.index
                }
                .menuAnchor(open)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .disabled(!canEdit)
    }

    private func stretches(_ paragraphs: [TranscriptParagraph], in result: MeetingResult) -> [PlayerBar.Stretch] {
        let colors = Dictionary(uniqueKeysWithValues: result.speakers.map { speaker in
            let person = speaker.personID.flatMap(library.person)
            return (speaker.index, person.map { Palette.lane($0.colorIndex) } ?? Palette.unnamedLane(speaker.index))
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
                            name: speaker.map { label($0, in: result) } ?? tr("Speaker", "참석자"),
                            number: speaker.map { TranscriptRenderer.number(of: $0, in: result, names: library.names) } ?? 0,
                            cursor: cursor,
                            playing: player.isPlaying,
                            canPlay: player.duration > 0,
                            canEdit: canEdit,
                            draft: editing?.id == paragraph.id ? $draft : nil,
                            play: { line in
                                saveEdit()
                                following = true
                                clickedLine = line
                                player.play(from: result.segments[line].start)
                            },
                            edit: { startEditing(paragraph, in: result) },
                            save: saveEdit,
                            cancel: { editing = nil }
                        )
                        .id(paragraph.id)
                        // While a speaker's menu is open, their own lines stand out.
                        .opacity(openSpeaker == nil || openSpeaker == paragraph.speaker ? 1 : 0.35)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(transcriptTextSpace)) } action: { frame in
                            layout.frames[paragraph.id] = frame
                        }
                        .onDisappear { layout.frames[paragraph.id] = nil }
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: openSpeaker)
                .padding(EdgeInsets(top: 18, leading: 24, bottom: 24, trailing: 24))
            }
            .coordinateSpace(.named(transcriptTextSpace))
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGRect.self) { $0.visibleRect } action: { _, visible in
                layout.visible = visible
            }
            .onScrollPhaseChange { _, phase in
                if phase == .tracking || phase == .interacting {
                    following = false
                }
            }
            .onChange(of: cursor?.line) { _, line in
                let clicked = line == clickedLine
                clickedLine = nil
                if following, !clicked, let line, let paragraph = paragraphs.first(where: { $0.lines.contains(line) }) {
                    follow(line, in: paragraph, of: result, scroll: scroll)
                }
            }
        }
    }

    /// Scrolls only when the line being played leaves the middle of the text (30 to 70 % of its
    /// height), and then brings it up to 30 %, so reading isn't interrupted by every sentence.
    private func follow(_ line: Int, in paragraph: TranscriptParagraph, of result: MeetingResult, scroll: ScrollViewProxy) {
        let height = layout.visible.height
        guard let frame = layout.frames[paragraph.id], height > 0 else {
            // Not laid out yet: far from what is on screen.
            withAnimation(.easeInOut(duration: 0.25)) {
                scroll.scrollTo(paragraph.id, anchor: anchor(of: line, in: paragraph, of: result))
            }
            return
        }
        let lineY = frame.minY + frame.height * fraction(of: line, in: paragraph, of: result)
        guard lineY < height * 0.3 || lineY > height * 0.7 else {
            return
        }
        withAnimation(.easeInOut(duration: 0.25)) {
            position.scrollTo(x: 0, y: max(0, layout.visible.minY + lineY - height * 0.3))
        }
    }

    /// How far into the paragraph the line starts, by its share of the paragraph's text.
    private func fraction(of line: Int, in paragraph: TranscriptParagraph, of result: MeetingResult) -> CGFloat {
        let lengths = paragraph.lines.map { (line: $0, count: result.segments[$0].text.count) }
        let total = lengths.reduce(0) { $0 + $1.count }
        guard total > 0 else {
            return 0
        }
        return CGFloat(lengths.prefix { $0.line < line }.reduce(0) { $0 + $1.count }) / CGFloat(total)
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
}

/// A transcript that isn't there yet: it is being made, failed, or waits.
private struct UnfinishedTranscript: View {
    @Environment(ProcessingQueue.self) private var queue
    let recording: Recording

    var body: some View {
        let progress = queue.current.flatMap { $0.recordingID == recording.id ? $0.progress : nil }
        let running = recording.status == .processing || recording.status == .queued
        return VStack(spacing: 10) {
            Text(unfinishedTitle(progress)).textRole(.section).monospacedDigit()
            if running {
                ProgressBar(fraction: progress?.fraction ?? 0).frame(width: 260)
                if let progress {
                    Text(progress.stage.title).textRole(.secondary).foregroundStyle(Palette.secondary)
                }
            }
            if let error = recording.lastError, !running {
                Text(ErrorText.show(error))
                    .textRole(.secondary)
                    .lineSpacing(2)
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 340)
            }
            Group {
                if running {
                    ActionButton(tr("Stop transcribing", "변환 정지")) { queue.stop(recording.id) }
                } else if recording.status != .recording, !recording.audioDeleted {
                    ActionButton(recording.status == .failed ? tr("Transcribe again", "다시 변환") : tr("Transcribe", "변환")) {
                        queue.transcribeNow(recording.id)
                    }
                }
            }
            .padding(.top, 6)
        }
        .padding(EdgeInsets(top: 24, leading: 60, bottom: 64, trailing: 60))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }

    private func unfinishedTitle(_ progress: EngineProgress?) -> String {
        switch recording.status {
        case .processing, .queued:
            guard let progress else {
                return recording.statusText(queue) ?? ""
            }
            return tr("Transcribing · \(Int(progress.fraction * 100))%", "변환 중 · \(Int(progress.fraction * 100))%")
        case .failed:
            return tr("Couldn’t transcribe this recording", "이 녹음을 변환하지 못했어요")
        default:
            return recording.statusText(queue) ?? ""
        }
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
                Image(systemName: "folder").textRole(.small)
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
    /// The recording's length, until the player has opened its audio.
    let length: Double
    let stretches: [Stretch]
    let seeked: () -> Void
    /// Where the bar is being dragged to.
    @State private var dragged: Double?

    private var duration: Double { player.duration > 0 ? player.duration : max(length, 1) }
    private var position: Double { dragged ?? player.position }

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
            .accessibilityLabel(player.isPlaying ? tr("Pause", "일시정지") : tr("Play", "재생"))
            Text(Self.clock(position)).frame(minWidth: duration >= 3_600 ? 42 : 30, alignment: .leading)
            GeometryReader { space in
                ZStack(alignment: .leading) {
                    Canvas { context, size in
                        for stretch in stretches {
                            let x = stretch.start / duration * size.width
                            let width = max(1, (stretch.end - stretch.start) / duration * size.width)
                            let rect = CGRect(x: x, y: 0, width: width, height: size.height)
                            context.fill(Path(rect), with: .color(stretch.color.opacity(0.85)))
                        }
                    }
                    .background(Palette.track)
                    Rectangle().fill(Palette.played).frame(width: min(1, position / duration) * space.size.width)
                }
                .frame(height: 8)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        dragged = min(max(0, drag.location.x / space.size.width), 1) * duration
                    }
                    .onEnded { _ in
                        if let dragged {
                            seeked()
                            player.seek(to: dragged)
                        }
                        dragged = nil
                    })
            }
            .frame(height: 24)
            .accessibilityElement()
            .accessibilityLabel(tr("Position", "재생 위치"))
            .accessibilityValue(Self.clock(position))
            .accessibilityAdjustableAction { direction in
                player.seek(to: player.position + (direction == .increment ? 10 : -10))
            }
            Text(Self.clock(duration))
            Button { player.setRate(player.rate == 1 ? 1.5 : player.rate == 1.5 ? 2 : 1) } label: {
                Text(player.rate == 1.5 ? "1.5×" : "\(Int(player.rate))×").frame(width: 30, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("Speed", "속도"))
        }
        .disabled(player.duration == 0)
        .textRole(.small)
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

/// The transcript's text, which its paragraphs' places are measured in.
private let transcriptTextSpace = "transcriptText"

/// Where a transcript's text is scrolled to and where its paragraphs are within the visible part. A
/// class, so scrolling updates it without drawing the transcript again.
@MainActor
private final class TextLayout {
    var visible = CGRect.zero
    var frames: [TranscriptParagraph.ID: CGRect] = [:]
}
