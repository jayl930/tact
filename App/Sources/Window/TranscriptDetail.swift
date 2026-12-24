import AppKit
import DesignSystem
import SwiftUI
import TactAudio
import TactCore
import TactEngineKit

struct TranscriptDetail: View {
    @Environment(Library.self) private var library
    @Environment(Deletions.self) private var deletions
    @Environment(ProcessingQueue.self) private var queue
    @Environment(Navigation.self) private var navigation
    @Environment(RecorderController.self) private var recorder
    @Environment(AppSettings.self) private var settings
    @Environment(Summarizer.self) private var summarizer
    let recording: Recording
    @State private var player = TrackPlayer()
    @AppStorage("playbackRate") private var rate = 1.0
    @State private var cursor = TranscriptCursor()
    /// The speaker whose menu is open.
    @State private var openSpeaker: Int?
    /// The paragraph being corrected, and its text so far.
    @State private var editing: TranscriptParagraph?
    @State private var draft = ""
    /// The line under a corrected paragraph that offers to remember the word.
    @State private var offer: GlossaryOffer?
    @State private var showsPlaces = false
    @State private var confirmingDelete = false
    @State private var confirmingAgain = false
    @State private var renaming = false
    /// The text scrolls along with playback, until the user scrolls it themselves.
    @State private var following = true
    @State private var position = ScrollPosition()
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
                    _ = try? queue.rename(recording.id, to: title, languageName: languageName)
                }
                Spacer(minLength: Space.small)
                // It searches the conversation, so it leaves while the summary shows.
                if !summaryShown {
                    FindBar(found: $found)
                }
                moreMenu
            }
            TranscriptHeading(recording: recording, showsSummary: summaryShown)
                .findsFiles(of: recording.id)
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
                    PlayerBar(player: player, length: recording.duration, lanes: lanes(result),
                              timeOfDay: recording.timeOfDay(atAudio:)) { following = true }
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
                    _ = try? queue.relabel(recording.id, speaker: speaker.index, as: person, languageName: languageName)
                }
                .id(speaker.index)
            }
        })
        .background {
            if let segments = recording.result?.segments {
                CursorTracker(player: player, segments: segments, language: recording.language, cursor: cursor)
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
        .animation(Motion.expand, value: confirmingDelete)
        .onRequest([.rename, .delete, .playPause, .back, .forward], perform: command)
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

    /// Summaries show while plugins are on. Without a plugin to make one, the Summary side leads to
    /// adding one. With plugins off, a transcript has no such side.
    private var canSummarize: Bool {
        settings.pluginsEnabled && recording.result != nil
    }

    private var summaryShown: Bool { navigation.showsSummary && canSummarize }

    // MARK: Header

    private var moreMenu: some View {
        MoreMenu {
            MenuRow(tr("Rename", "이름 변경")) { renaming = true }
            if let result = recording.result {
                MenuRow(tr("Copy text", "텍스트 복사")) { copy(result) }
                MenuRow(tr("Export transcript…", "회의록 내보내기…")) {
                    MarkdownExport.save(markdown(result), as: queue.fileName(for: recording, languageName: languageName))
                }
                if canSummarize, let summary = recording.summary {
                    MenuRow(tr("Export summary…", "요약 내보내기…")) { export(summary) }
                }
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
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(markdown(result), forType: .string)
    }

    private func markdown(_ result: MeetingResult) -> String {
        TranscriptRenderer.markdown(for: recording, result: result, names: library.names, languageName: languageName,
                                    language: queue.appLanguage)
    }

    private func export(_ summary: MeetingSummary) {
        let text = SummaryRenderer.markdown(for: recording, summary: summary, names: library.names, languageName: languageName,
                                            language: queue.appLanguage)
        MarkdownExport.save(text, as: summarizer.fileName(for: recording, languageName: languageName))
    }

    /// Goes on to the next one in the list, not back to the top.
    private func delete() {
        let listed = library.recordings.filter(navigation.filter.matches)
        let next = listed.firstIndex { $0.id == recording.id }.flatMap { index in
            listed.dropFirst(index + 1).first ?? listed.prefix(index).last
        }
        let left = deletions.delete(recording)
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
                player.seek(to: min(max(0, player.position(at: .now) + (command == .back ? -5 : 5)), player.duration))
            }
        }
    }

    @ViewBuilder private var deleteQuestion: some View {
        if confirmingDelete {
            let hasFile = recording.exportPath != nil || recording.summaryPath != nil
            InlineConfirm(question: hasFile
                              ? tr("Delete this transcript? Its audio and Markdown file move to the Trash.",
                                   "이 회의록을 삭제할까요? 오디오와 Markdown 파일은 휴지통으로 이동해요.")
                              : tr("Delete this transcript? Its audio moves to the Trash.", "이 회의록을 삭제할까요? 오디오는 휴지통으로 이동해요."),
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
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(TextRows(paragraphs: paragraphs)) { item in
                    switch item {
                    case let .paragraph(paragraph):
                        row(paragraph, of: result)
                            // While a speaker's menu is open, their own lines stand out.
                            .opacity(openSpeaker == nil || openSpeaker == paragraph.speaker ? 1 : 0.35)
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(TextLayout.space)) } action: { frame in
                                layout.frames[paragraph.id] = frame
                                // Set there at once, the text has arrived as soon as the paragraph is laid out.
                                if let arriving = layout.arriving, arriving.paragraph == paragraph.id, !arriving.moves {
                                    land(in: paragraphs, of: result)
                                }
                            }
                            .onDisappear { layout.frames[paragraph.id] = nil }
                    case .start, .gap, .end:
                        Color.clear
                            .frame(height: item.room)
                            .accessibilityHidden(true)
                    }
                }
            }
            // The rows are what the text can be scrolled to, each by what `ForEach` knows it by.
            .scrollTargetLayout()
            .animation(Motion.fade, value: openSpeaker)
            .padding(.horizontal, TextLayout.margin)
        }
        .coordinateSpace(.named(TextLayout.space))
        .findsPlaces(of: navigation.transcriptSearch, in: result, paragraphs: paragraphs, found: $found) {
            scroll(to: .paragraph($0), anchor: .center)
        }
        .scrollPosition($position)
        .onScrollGeometryChange(for: CGRect.self) { $0.visibleRect } action: { _, visible in
            layout.visible = visible
        }
        .onScrollPhaseChange { _, phase in
            layout.moving = phase != .idle
            if phase == .tracking || phase == .interacting {
                following = false
            } else if phase == .idle {
                if layout.overdue {
                    release()
                }
                land(in: paragraphs, of: result)
            }
        }
        .background {
            LineTracker(cursor: cursor) { line in
                let clicked = line == clickedLine
                clickedLine = nil
                if following, !clicked, let line {
                    follow(line, in: paragraphs, of: result)
                }
            }
        }
    }

    /// Scrolls only when the line being played leaves the middle of the text (30 to 70 % of its
    /// height), and then brings it up to 30 %, so reading isn't interrupted by every sentence.
    private func follow(_ line: Int, in paragraphs: [TranscriptParagraph], of result: MeetingResult) {
        guard let paragraph = paragraphs.first(where: { $0.lines.contains(line) }) else {
            return
        }
        let height = layout.visible.height
        if let frame = layout.frames[paragraph.id], height > 0 {
            let lineY = frame.minY + frame.height * TextLayout.fraction(of: line, in: paragraph, of: result)
            if TextLayout.middle.contains(lineY / height) {
                return
            }
        } else {
            // Not laid out: far from what is on screen. The text goes there by the paragraph's text
            // alone, and the line is looked at again when it has arrived (`land`).
            layout.arriving = (paragraph.id, Motion.scroll != nil)
        }
        let stop = layout.stop(line, in: paragraph, among: paragraphs, of: result, language: recording.language)
        scroll(to: stop.row, anchor: stop.anchor)
    }

    /// The text has come to a paragraph that was far away, which is laid out now: the line being
    /// played gets its place like any other, at once and not only with the next line. A turn later,
    /// when the scroll view has said where it stopped.
    private func land(in paragraphs: [TranscriptParagraph], of result: MeetingResult) {
        guard layout.arriving != nil else {
            return
        }
        Task {
            guard layout.arriving != nil else {
                return
            }
            guard following, let line = cursor.line, let paragraph = paragraphs.first(where: { $0.lines.contains(line) }) else {
                layout.arriving = nil
                return
            }
            // Still not laid out when the text stopped on its way: it has not arrived yet.
            if layout.frames[paragraph.id] != nil {
                layout.arriving = nil
                follow(line, in: paragraphs, of: result)
            }
        }
    }

    /// Lines a row up with the visible text, at this point of both: the one way the text is scrolled.
    /// A scroll through a `ScrollViewReader` beside the position was dropped about every other time
    /// when it came right after another one, and a scroll to an offset or an edge is not animated
    /// while the position holds a row.
    private func scroll(to row: TextRow.Target, anchor: UnitPoint?) {
        layout.asked += 1
        layout.overdue = false
        let asked = layout.asked
        withAnimation(Motion.scroll) {
            position.scrollTo(id: row, anchor: anchor)
        }
        Task {
            try? await Task.sleep(for: TextLayout.hold)
            if layout.asked == asked {
                release()
            }
        }
    }

    /// Lets go of the row the text was scrolled to, once it is there: the text is then where a user
    /// would have put it. For as long as the position holds a row, SwiftUI keeps that row at its share
    /// of the text's height, so the text would move when that height changes, with the window or the
    /// bar over it, and when the row's own does while it is edited. On its way still, the text is let
    /// go of when it stops.
    private func release() {
        layout.overdue = layout.moving
        if !layout.moving, position.viewID != nil {
            position = .free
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
        _ = try? queue.edit(recording.id, lines: paragraph.lines, text: draft, languageName: languageName)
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
        // The text stays where the click was, also when it was still on its way to another line.
        layout.arriving = nil
        player.play(from: result.segments[line].start)
    }

    /// A paragraph, and under it the offer to remember a word that was corrected in it.
    private func row(_ paragraph: TranscriptParagraph, of result: MeetingResult) -> some View {
        let speaker = result.speakers.first { $0.index == paragraph.speaker }
        return VStack(alignment: .leading, spacing: 2) {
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
    }

    // MARK: Glossary

    @ViewBuilder private func offerLine(under paragraph: TranscriptParagraph) -> some View {
        if let offer, offer.recordingID == recording.id, offer.paragraphID == paragraph.id, editing == nil {
            GlossaryOfferLine(offer: offer, showsPlaces: $showsPlaces) {
                self.offer?.remember(in: settings)
            } replace: {
                showsPlaces = false
                _ = self.offer?.replace(in: queue, languageName: languageName)
            } undo: {
                _ = offer.undo(settings: settings, queue: queue, languageName: languageName)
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
