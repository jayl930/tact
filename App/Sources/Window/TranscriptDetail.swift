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
    /// The text scrolls along with playback, until the user moves it themselves.
    @State private var following = TextFollowing()
    /// Where the text is scrolled to: it is there again after the summary was shown in its place.
    @State private var place = TextPlace()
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
                // It searches the conversation, so it leaves while the summary shows. Without speech there
                // is nothing to search, and no text to tell it that the places it knew are gone.
                if !summaryShown, recording.result.map(Transcript.hasSpeech) == true {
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
                    Text(tr("No speech detected in this recording", "이 녹음에는 말소리가 없어요"))
                        .textRole(.body)
                        .foregroundStyle(Palette.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    text(result, paragraphs: paragraphs)
                }
                if !summaryShown, canPlay {
                    PlayerBar(player: player, length: recording.duration, lanes: lanes(result),
                              timeOfDay: recording.timeOfDay(atAudio:)) { following.on = true }
                }
            } else {
                deleteQuestion
                UnfinishedTranscript(recording: recording)
            }
        }
        .floatingMenu(width: 220, close: { openSpeaker = nil }, content: { height in
            if let result = recording.result, let group = openSpeaker.flatMap(result.group(of:)) {
                SpeakerMenu(recording: recording, result: result, group: group, height: height) { person in
                    openSpeaker = nil
                    _ = try? queue.relabel(recording.id, speaker: group.main.index, as: person, languageName: languageName)
                } split: {
                    openSpeaker = nil
                    _ = try? queue.split(recording.id, speaker: group.main.index, languageName: languageName)
                }
                .id(group.main.index)
            }
        })
        .background {
            if let segments = recording.result?.segments {
                CursorTracker(player: player, segments: segments, language: recording.language, cursor: cursor)
            }
            PlayTracker(player: player) { following.on = true }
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
        .onDisappear {
            player.unload()
            // Shown again, the page opens its audio again, and its sentences are links from the start.
            loaded = false
        }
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
        .modifier(TellsOpened(recording: recording))
        .onChange(of: player.rate) { _, now in rate = Double(now) }
        .animation(Motion.expand, value: confirmingDelete)
        .onRequest([.rename, .delete, .playPause, .back, .forward], perform: command)
        .confirmationDialog(tr("Transcribe again?", "다시 변환할까요?"), isPresented: $confirmingAgain) {
            Button(tr("Transcribe again", "다시 변환")) { queue.transcribeNow(recording.id) }
            Button(tr("Cancel", "취소"), role: .cancel) {}
        } message: {
            Text(tr("Any edits you made to this transcript will be replaced.", "직접 수정한 대화 내용은 덮어씌워져요."))
        }
    }

    /// Being recorded, its files are still growing.
    private var hasAudio: Bool { !recording.audioDeleted && recording.status != .recording }

    /// Whether the recording can be played. It is taken to be so while its audio is being opened, and
    /// only once that has failed is it not. So the player bar is there from the start, and every
    /// sentence is a link from the start: made links only when the audio was open, the whole text was
    /// laid out and drawn a second time, a moment after it was first made. A recording whose audio
    /// turns out to be missing pays that instead: its links and its bar go a moment after they came.
    private var canPlay: Bool { hasAudio && (!loaded || player.duration > 0) }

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
                MenuRow(tr("Export transcript…", "대화 내보내기…")) {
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
            alert.messageText = tr("The Markdown file is still there", "Markdown 파일이 남아 있어요")
            alert.informativeText = tr("It couldn't be moved to the Trash. You can delete it in Finder.",
                                       "휴지통으로 옮기지 못했어요. Finder에서 직접 삭제해 주세요.")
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
                              ? tr("Delete this note? Its audio and Markdown files will move to the Trash.",
                                   "이 기록을 삭제할까요? 오디오와 Markdown 파일은 휴지통으로 이동해요.")
                              : tr("Delete this note? Its audio will move to the Trash.", "이 기록을 삭제할까요? 오디오는 휴지통으로 이동해요."),
                          cancel: { confirmingDelete = false }, confirm: delete)
                .padding(.horizontal, Metrics.inset)
                .padding(.bottom, Space.medium)
                .transition(Motion.reveal)
        }
    }

    /// One line, so the chips stay put under a speaker's menu; more than fit are counted in "+2".
    private func speakerChips(_ result: MeetingResult) -> some View {
        let groups = result.groups
        return OneLineChips(items: groups.map(\.main.index)) { index, measuring in
            if let group = groups.first(where: { $0.main.index == index }) {
                let speaker = group.main
                let open = openSpeaker == speaker.index
                SpeakerChip(
                    person: speaker.personID.flatMap(library.person),
                    name: label(speaker, in: result),
                    number: TranscriptRenderer.number(of: speaker, in: result, names: library.names),
                    talkTime: group.talkTime,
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
        let lit = openSpeaker.flatMap(result.group(of:))
        return TranscriptText(paragraphs: paragraphs, result: result, language: recording.language, search: navigation.transcriptSearch,
                       found: $found, cursor: cursor, following: following, place: place, editing: editing?.id,
                       offered: offered, stamp: RowStamp()) { paragraph in
            row(paragraph, of: result)
                // While a speaker's menu is open, their own lines stand out. Only the dimming fades: with the
                // animation on the whole paragraph, the paragraphs also slid to their new places when a
                // speaker was named, while the text around them was put there at once.
                .animation(Motion.fade) { content in
                    content.opacity(lit?.contains(paragraph.speaker) ?? true ? 1 : 0.35)
                }
        }
    }
}

extension TranscriptDetail {
    private func startEditing(_ paragraph: TranscriptParagraph, in result: MeetingResult) {
        saveEdit()
        offer = nil
        player.pause()
        // Saving the correction before this one may have taken out a line over this paragraph. Its lines
        // then have other numbers than this click knows, so it is known again by when it starts.
        guard let now = library.recording(recording.id)?.result,
              let line = Transcript.line(paragraph.id, of: result.segments, in: now.segments) else {
            return
        }
        let paragraphs = Transcript.paragraphs(now)
        guard let row = Transcript.paragraph(of: line, in: paragraphs) else {
            return
        }
        draft = Transcript.text(of: paragraphs[row], in: now.segments, language: recording.language)
        editing = paragraphs[row]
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
        // A sentence is a link before the audio is open (`canPlay`). Nothing plays then, so there is
        // nothing to follow, and no clicked line to remember.
        guard player.duration > 0 else {
            return
        }
        following.on = true
        let start = result.segments[line].start
        // Saving a correction may have taken out a line before this one, which then has another number:
        // that is the one playback says.
        let lines = library.recording(recording.id)?.result?.segments ?? result.segments
        following.clicked = Transcript.line(line, of: result.segments, in: lines) ?? line
        player.play(from: start)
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
                name: speaker.map { label($0, in: result) } ?? tr("Speaker", "참여자"),
                number: speaker.map { TranscriptRenderer.number(of: $0, in: result, names: library.names) } ?? 0,
                cursor: cursor,
                player: player,
                canPlay: canPlay,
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

    /// The paragraph that has the offer under it, while one is shown.
    private var offered: TranscriptParagraph.ID? {
        guard let offer, offer.recordingID == recording.id, editing == nil else {
            return nil
        }
        return offer.paragraphID
    }

    @ViewBuilder private func offerLine(under paragraph: TranscriptParagraph) -> some View {
        if let offer, offered == paragraph.id {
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
    @Environment(AppModel.self) private var app
    let recording: Recording

    var body: some View {
        Group {
            if queue.canAnswer(recording) {
                VStack(spacing: Space.standard) {
                    PageQuestion(app: app, recording: recording)
                        // Moved, renamed or saved elsewhere from the header: the card starts from that.
                        .id([recording.id.uuidString, recording.title, recording.meetingID?.uuidString, recording.folderID?.uuidString])
                    if let error = recording.lastError {
                        errorText(error)
                    }
                }
            } else {
                progress
            }
        }
        .padding(EdgeInsets(top: 24, leading: 0, bottom: 64, trailing: 0))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }

    private func errorText(_ error: String) -> some View {
        Text(ErrorText.show(error))
            .textRole(.secondary)
            .lineSpacing(2)
            .foregroundStyle(Palette.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 340)
    }

    private var progress: some View {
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
                errorText(error)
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
        .padding(.horizontal, 60)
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

/// Tells the recorder that the recording is in front of the user, so the popover can let go of it: when it
/// is shown, when its transcript arrives meanwhile, and when the window or the page comes to the front
/// again. Apart from the page, which would otherwise be made again whenever the window comes or goes.
private struct TellsOpened: ViewModifier {
    @Environment(RecorderController.self) private var recorder
    @Environment(Navigation.self) private var navigation
    @Environment(\.appearsActive) private var appearsActive
    let recording: Recording

    private struct Sight: Equatable {
        let status: Recording.Status
        /// Not in a window behind others, nor under the intro.
        let inFront: Bool
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: Sight(status: recording.status, inFront: appearsActive && !navigation.showsIntro), initial: true) { _, now in
                if now.inFront {
                    recorder.opened(recording)
                }
            }
    }
}
