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
    @Environment(AppSettings.self) private var settings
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
    /// The line under a corrected paragraph that offers to remember the word.
    @State private var offer: GlossaryOffer?
    @State private var showsPlaces = false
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
    @State private var found = FoundPlaces()

    private var languageName: String { Languages.name(recording.language) }

    var body: some View {
        @Bindable var navigation = navigation
        VStack(alignment: .leading, spacing: 0) {
            HeaderBand {
                EditableTitle(name: recording.title, size: TextRole.title.size, editing: $renaming) { title in
                    checkFile(try? queue.rename(recording.id, to: title, languageName: languageName))
                }
                Spacer(minLength: Space.small)
                FindBar(found: $found)
                moreMenu
            }
            heading
                .padding(.horizontal, Metrics.inset)
                .padding(.top, -Space.small)
                .padding(.bottom, Space.medium)

            if let result = recording.result {
                let paragraphs = Transcript.paragraphs(result)
                if !result.speakers.isEmpty || canSummarize {
                    HStack(alignment: .top, spacing: Space.medium) {
                        speakerChips(result)
                        if canSummarize {
                            Segmented(selection: $navigation.showsSummary, options: [false, true]) {
                                $0 ? tr("Summary", "요약") : tr("Transcript", "대화")
                            }
                            // In line with the first row of chips, which are a little lower than it.
                            .padding(.top, -2)
                        }
                    }
                    .padding(.horizontal, Metrics.inset)
                    .padding(.bottom, Space.medium)
                }
                deleteQuestion
                Rectangle().fill(Palette.hairline).frame(height: 1)
                if summaryShown {
                    SummaryView(recording: recording)
                } else if paragraphs.isEmpty {
                    Text(tr("No speech in this recording", "이 녹음에는 말소리가 없어요"))
                        .textRole(.body)
                        .foregroundStyle(Palette.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    text(result, paragraphs: paragraphs)
                }
                if !summaryShown, hasAudio, !loaded || player.duration > 0 {
                    PlayerBar(player: player, length: recording.duration, lanes: lanes(result)) { following = true }
                }
            } else {
                deleteQuestion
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
        .onChange(of: summaryShown) {
            saveEdit()
            player.pause()
        }
        .onChange(of: player.rate) { _, now in rate = Double(now) }
        .onChange(of: player.isPlaying) { _, now in
            if now {
                following = true
            }
        }
        .animation(Motion.row, value: confirmingDelete)
        .onRequest([.rename, .delete, .playPause, .back, .forward], perform: command)
        .alert(tr("The transcript file was edited", "회의록 파일이 수정됐어요"), isPresented: $fileWasEdited) {
            Button(tr("Overwrite", "덮어쓰기"), role: .destructive) {
                queue.export(recording.id, languageName: languageName, force: true)
            }
            Button(tr("Keep my edits", "파일 유지"), role: .cancel) {}
        } message: {
            Text(tr("The change is saved in Tact. Overwrite the file with it? Your edits in the file will be lost.",
                    "변경한 내용은 Tact에 저장됐어요. 파일도 덮어쓸까요? 파일에서 직접 수정한 내용은 사라져요."))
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

    /// Summaries show only with plugins on, and then for a transcript that has one or can get one:
    /// a plugin that passed its test and is on. Without that, a transcript looks as it always did.
    private var canSummarize: Bool {
        settings.pluginsEnabled && recording.result != nil
            && (recording.summary != nil || library.plugins.contains(where: \.isReady))
    }

    private var summaryShown: Bool { navigation.showsSummary && canSummarize }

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
        let when = "\(app.day(recording.startedAt)) \(app.timeRange(recording.startedAt, recording.end))"
        return [when, app.length(recording.duration), Languages.shown(recording.language)].joined(separator: " · ")
    }

    private var moreMenu: some View {
        MoreMenu {
            MenuRow(tr("Rename", "이름 변경")) { renaming = true }
            if let result = recording.result {
                MenuRow(tr("Copy text", "텍스트 복사")) { copy(result) }
            }
            if let path = recording.exportPath, FileManager.default.fileExists(atPath: path) {
                MenuRow(tr("Open Markdown file", "Markdown 파일 열기")) { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
            }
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

    /// The transcript as it is in its Markdown file, for pasting elsewhere.
    private func copy(_ result: MeetingResult) {
        let text = TranscriptRenderer.markdown(for: recording, result: result, names: library.names,
                                               languageName: languageName, language: queue.appLanguage)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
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

    /// Asked in place, like every other delete, under the title, time and speakers it is about.
    /// Return, ⌘⌫, Space and ← → from the keyboard or the menu bar.
    private func command(_ command: Navigation.Command) {
        switch command {
        case .rename:
            renaming = true
        case .delete:
            confirmingDelete = true
        case .playPause where player.isPlaying:
            player.pause()
        case _ where summaryShown:
            // The player is on the other side.
            break
        case .playPause:
            // Not while recording: the mic would pick it up.
            if player.duration > 0, !recorder.isRecording {
                player.play()
            }
        default:
            if player.duration > 0 {
                player.seek(to: min(max(0, player.position + (command == .back ? -5 : 5)), player.duration))
            }
        }
    }

    @ViewBuilder private var deleteQuestion: some View {
        if confirmingDelete {
            InlineConfirm(question: tr("Delete this transcript? Its audio and Markdown file move to the Trash.",
                                       "이 회의록을 삭제할까요? 오디오와 Markdown 파일은 휴지통으로 이동해요."),
                          cancel: { confirmingDelete = false }, confirm: delete)
                .padding(.horizontal, Metrics.inset)
                .padding(.bottom, Space.medium)
                .transition(Motion.reveal)
        }
    }

    /// One line, so the chips stay put under a speaker's menu; more than fit are counted in "+2".
    private func speakerChips(_ result: MeetingResult) -> some View {
        OneLineChips(items: result.speakers.sorted { $0.talkTime > $1.talkTime }.map(\.index)) { index, measuring in
            if let speaker = result.speakers.first(where: { $0.index == index }) {
                let open = openSpeaker == speaker.index
                SpeakerChip(
                    person: speaker.personID.flatMap(library.person),
                    name: label(speaker, in: result),
                    number: TranscriptRenderer.number(of: speaker, in: result, names: library.names),
                    talkTime: speaker.talkTime,
                    open: open && !measuring
                ) {
                    openSpeaker = open ? nil : speaker.index
                }
                .menuAnchor(open && !measuring)
            }
        }
        .disabled(!canEdit)
    }

    private func lanes(_ result: MeetingResult) -> [PlayerBar.Lane] {
        PlayerBar.makeLanes(result, name: { label($0, in: result) }, person: { $0.personID.flatMap(library.person) },
                            number: { TranscriptRenderer.number(of: $0, in: result, names: library.names) })
    }

    // MARK: Text

    private func text(_ result: MeetingResult, paragraphs: [TranscriptParagraph]) -> some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(paragraphs) { paragraph in
                        let speaker = result.speakers.first { $0.index == paragraph.speaker }
                        VStack(alignment: .leading, spacing: 2) {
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
                                marks: showsPlaces ? offer?.marks(in: paragraph.lines) ?? [:] : [:],
                                found: found.mark,
                                play: { play(line: $0, of: result) },
                                edit: { startEditing(paragraph, in: result) },
                                save: saveEdit,
                                cancel: { editing = nil }
                            )
                            offerLine(under: paragraph)
                        }
                        .id(paragraph.id)
                        // While a speaker's menu is open, their own lines stand out.
                        .opacity(openSpeaker == nil || openSpeaker == paragraph.speaker ? 1 : 0.35)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(TextLayout.space)) } action: { frame in
                            layout.frames[paragraph.id] = frame
                        }
                        .onDisappear { layout.frames[paragraph.id] = nil }
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: openSpeaker)
                .padding(EdgeInsets(top: 18, leading: 24, bottom: 24, trailing: 24))
            }
            .coordinateSpace(.named(TextLayout.space))
            .findsPlaces(of: navigation.transcriptSearch, in: result, paragraphs: paragraphs, found: $found, scroll: scroll)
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
                scroll.scrollTo(paragraph.id, anchor: TextLayout.anchor(of: line, in: paragraph, of: result))
            }
            return
        }
        let lineY = frame.minY + frame.height * TextLayout.fraction(of: line, in: paragraph, of: result)
        guard lineY < height * 0.3 || lineY > height * 0.7 else {
            return
        }
        withAnimation(.easeInOut(duration: 0.25)) {
            position.scrollTo(x: 0, y: max(0, layout.visible.minY + lineY - height * 0.3))
        }
    }

}

extension TranscriptDetail {
    private func startEditing(_ paragraph: TranscriptParagraph, in result: MeetingResult) {
        saveEdit()
        offer = nil
        player.pause()
        draft = Transcript.text(of: paragraph, in: result.segments, language: recording.language)
        editing = paragraph
    }

    private func saveEdit() {
        guard let paragraph = editing else {
            return
        }
        editing = nil
        let old = recording.result.map { Transcript.text(of: paragraph, in: $0.segments, language: recording.language) } ?? ""
        checkFile(try? queue.edit(recording.id, lines: paragraph.lines, text: draft, languageName: languageName))
        guard let result = library.recording(recording.id)?.result else {
            return
        }
        offer = GlossaryOffer.make(recording: recording, paragraph: paragraph, edit: (old, draft), result: result,
                                   glossary: settings.glossary)
    }

    private func play(line: Int, of result: MeetingResult) {
        saveEdit()
        following = true
        clickedLine = line
        player.play(from: result.segments[line].start)
    }

    // MARK: Glossary

    @ViewBuilder private func offerLine(under paragraph: TranscriptParagraph) -> some View {
        if let offer, offer.recordingID == recording.id, offer.paragraphID == paragraph.id, editing == nil {
            GlossaryOfferLine(offer: offer, showsPlaces: $showsPlaces) {
                self.offer?.remember(in: settings)
            } replace: {
                showsPlaces = false
                checkFile(self.offer?.replace(in: queue, languageName: languageName))
            } undo: {
                checkFile(offer.undo(settings: settings, queue: queue, languageName: languageName))
                self.offer = nil
            } close: {
                self.offer = nil
            }
            // Under the text, past the avatar.
            .padding(.leading, 34)
            .transition(Motion.reveal)
        }
    }
}

/// A transcript that isn't there yet: it is being made, failed, or waits.
private struct UnfinishedTranscript: View {
    @Environment(ProcessingQueue.self) private var queue
    @Environment(RecorderController.self) private var recorder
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
                return recording.statusText(queue, paused: recorder.isPaused) ?? ""
            }
            return tr("Transcribing · \(Int(progress.fraction * 100))%", "변환 중 · \(Int(progress.fraction * 100))%")
        case .failed:
            return tr("Couldn’t transcribe this recording", "이 녹음을 변환하지 못했어요")
        default:
            return recording.statusText(queue, paused: recorder.isPaused) ?? ""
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
