import AppKit
import DesignSystem
import SwiftUI
import TactAudio
import TactCore
import TactEngineKit

struct TranscriptDetail: View {
    @Environment(Library.self) var library
    @Environment(Deletions.self) var deletions
    @Environment(ProcessingQueue.self) var queue
    @Environment(Navigation.self) private var navigation
    @Environment(RecorderController.self) var recorder
    @Environment(AppSettings.self) var settings
    @Environment(Summarizer.self) private var summarizer
    let recording: Recording
    @State var player = TrackPlayer()
    @AppStorage("playbackRate") private var rate = 1.0
    @State var cursor = TranscriptCursor()
    /// The speaker whose words are shown alone.
    @State private var spokenBy: SpokenBy?
    /// How much of the text's top the row of people covers.
    @State private var head = PeopleRow.usual
    /// The paragraph being corrected, and its text so far.
    @State var editing: TranscriptParagraph?
    @State var draft = ""
    /// The line under a corrected paragraph that offers to remember the word.
    @State var offer: GlossaryOffer?
    @State var showsPlaces = false
    @State private var confirmingDelete = false
    @State private var confirmingAgain = false
    @State private var renaming = false
    /// The text scrolls along with playback, until the user moves it themselves.
    @State var following = TextFollowing()
    /// Where the text is scrolled to: it is there again after the summary was shown in its place.
    @State private var place = TextPlace()
    /// True once the player has looked at the audio, which may be gone from the disk.
    @State private var loaded = false
    @State var found = FoundPlaces()
    /// The page for picking the segments its voices are learned from is in the note's place.
    @State private var choosesSegments = false

    var languageName: String { Languages.name(recording.language) }

    /// One speaker whose words are shown alone, for as long as the list's search stays what it was then: a new
    /// one looks for its words in all of the conversation.
    private struct SpokenBy {
        let speaker: Int
        let search: String
    }

    var body: some View {
        let alone = self.alone
        VStack(alignment: .leading, spacing: 0) {
            header
            TranscriptHeading(recording: recording, showsSummary: summaryShown, choosesSegments: $choosesSegments)
                .findsFiles(of: recording.id)
                .padding(.horizontal, Metrics.inset)
                .padding(.top, -Space.small)
                .padding(.bottom, Space.medium)

            deleteQuestion
            if let result = recording.result {
                area(result)
                if !summaryShown, canPlay {
                    PlayerBar(player: player, length: recording.duration, lanes: lanes(result), alone: alone?.stretches,
                              timeOfDay: recording.timeOfDay(atAudio:)) { following.on = true }
                }
            } else {
                UnfinishedTranscript(recording: recording)
            }
        }
        .modifier(NotePages(recording: recording, player: player, choosesSegments: $choosesSegments))
        .background {
            if let segments = recording.result?.segments {
                CursorTracker(player: player, segments: segments, language: recording.language, cursor: cursor,
                              alone: alone?.group)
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
            // The transcript is about to be replaced, and with it the places Replace all was offered for.
            saveEdit()
            editing = nil
            offer = nil
            spokenBy = nil
        }
        // ⌘Z or ⇧⌘Z: what was being typed, or was offered, is about the text as it was before that.
        .onChange(of: deletions.noteSteps) {
            editing = nil
            offer = nil
            renaming = false
            choosesSegments = false
        }
        // Searched for the same again, the speaker who was picked before doesn't come back.
        .onChange(of: navigation.transcriptSearch) { spokenBy = nil }
        .onChange(of: [summaryShown, choosesSegments]) {
            saveEdit()
            player.pause()
        }
        .modifier(TellsOpened(recording: recording))
        .onChange(of: player.rate) { _, now in rate = Double(now) }
        .animation(Motion.expand, value: confirmingDelete)
        .onRequest([.rename, .delete, .playPause, .back, .forward], perform: command)
        .confirmationDialog(tr("Transcribe again?", "다시 변환할까요?"), isPresented: $confirmingAgain) {
            Button(tr("Transcribe again", "다시 변환")) { transcribeAgain() }
            Button(tr("Cancel", "취소"), role: .cancel) {}
        } message: {
            Text(tr("Any edits you made to this transcript will be replaced.", "직접 수정한 대화 내용은 덮어씌워져요."))
        }
    }

    /// Being recorded, its files are still growing.
    private var hasAudio: Bool { !recording.audioDeleted && recording.status != .recording }

    /// The recording's audio on the disk: the mic, and what the Mac played when it was online.
    private var audioFiles: [URL] {
        guard hasAudio else {
            return []
        }
        return recording.tracks.map(\.path).filter(FileManager.default.fileExists(atPath:)).map { URL(fileURLWithPath: $0) }
    }

    /// Whether the recording can be played. It is taken to be so while its audio is being opened, and
    /// only once that has failed is it not. So the player bar is there from the start, and every
    /// sentence is a link from the start: made links only when the audio was open, the whole text was
    /// laid out and drawn a second time, a moment after it was first made. A recording whose audio
    /// turns out to be missing pays that instead: its links and its bar go a moment after they came.
    var canPlay: Bool { hasAudio && (!loaded || player.duration > 0) }

    /// Not while it is transcribed again: the text and the speakers are about to change.
    var canEdit: Bool { recording.status != .queued && recording.status != .processing }

    /// Summaries show while plugins are on. Without a plugin to make one, the Summary side leads to
    /// adding one. With plugins off, a transcript has no such side.
    private var canSummarize: Bool {
        settings.pluginsEnabled && recording.result != nil
    }

    private var summaryShown: Bool { navigation.showsSummary && canSummarize }

    // MARK: Header

    private var header: some View {
        @Bindable var navigation = navigation
        return FittedHeader { narrow in
            EditableTitle(name: recording.title, size: TextRole.title.size, editing: $renaming) { title in
                deletions.change(recording.id, .title) { try queue.rename(recording.id, to: title, languageName: languageName) }
            }
            // The first letters stay, whatever is beside them.
            .frame(minWidth: 44, alignment: .leading)
            Spacer(minLength: Space.small)
            // It searches the conversation, so it leaves while the summary shows. Without speech there
            // is nothing to search, and no text to tell it that the places it knew are gone.
            // In a narrow pane a name being typed has the row, with Cancel and Save.
            if !summaryShown, !(narrow && renaming), recording.result.map(Transcript.hasSpeech) == true {
                FindBar(found: stepping, showsText: !narrow)
            }
            if canSummarize, !(narrow && renaming) {
                // Beside the search, the smallest window has no room for both in English: the one to go to stays.
                ViewThatFits(in: .horizontal) {
                    sides([false, true], selection: $navigation.showsSummary)
                    sides([!navigation.showsSummary], selection: $navigation.showsSummary)
                }
                // In a narrow window the title gives way first.
                .layoutPriority(1)
            }
            moreMenu
        }
    }

    private func sides(_ options: [Bool], selection: Binding<Bool>) -> some View {
        Segmented(selection: selection, options: options, track: .clear, thumb: .clear,
                  height: Metrics.control, fontSize: TextRole.body.size, inset: 7) {
            $0 ? tr("Summary", "요약") : tr("Transcript", "대화")
        }
        .fixedSize()
    }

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
            if !audioFiles.isEmpty {
                MenuRow(tr("Show recording in Finder", "Finder에서 녹음 파일 보기")) {
                    NSWorkspace.shared.activateFileViewerSelecting(audioFiles)
                }
            }
            if recording.status == .processing || recording.status == .queued {
                MenuRow(tr("Stop transcribing", "변환 정지")) { queue.stop(recording.id) }
            } else if recording.result != nil, !recording.audioDeleted {
                MenuRow(tr("Transcribe again", "다시 변환")) {
                    if recording.result?.edited == true {
                        confirmingAgain = true
                    } else {
                        transcribeAgain()
                    }
                }
            }
            if recording.status != .recording {
                MenuDivider()
                MenuRow(tr("Delete", "삭제"), danger: true) { confirmingDelete = true }
            }
        }
    }

    private func transcribeAgain() {
        SaveTrouble.telling { try queue.transcribeNow(recording.id) }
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
        let listed = navigation.listedTranscripts
        let next = listed.firstIndex(of: recording.id).flatMap { index in
            listed.dropFirst(index + 1).first ?? listed.prefix(index).last
        }
        let left = deletions.delete(recording)
        if library.recording(recording.id) == nil {
            navigation.transcript = next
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

    func label(_ speaker: Speaker, in result: MeetingResult) -> String {
        TranscriptRenderer.label(for: speaker, in: result, names: library.names, language: .current)
    }

    /// Asked in place, like every other delete, under the title, time and speakers it is about.
    /// Return, ⌘⌫, Space and ← → from the keyboard or the menu bar.
    private func command(_ command: Navigation.Command) {
        // That page has no name, question or player of its own: the note comes back for the first two.
        guard !choosesSegments || command == .rename || command == .delete else {
            return
        }
        choosesSegments = false
        switch command {
        case .rename:
            renaming = true
        case .delete:
            // Not while it is being recorded: the menu has no Delete then either.
            confirmingDelete = recording.status != .recording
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
                player.skip(by: command == .back ? -5 : 5)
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

    private func lanes(_ result: MeetingResult) -> [PlayerBar.Lane] {
        PlayerBar.makeLanes(result, name: { label($0, in: result) }, person: { $0.personID.flatMap(library.person) },
                            number: { TranscriptRenderer.number(of: $0, in: result, names: library.names) })
    }

    // MARK: Text

    /// The text or the summary, with the row of people over the text's top.
    private func area(_ result: MeetingResult) -> some View {
        let paragraphs = Transcript.paragraphs(result)
        let spoken = self.spoken(in: result, of: paragraphs)
        return Group {
            if summaryShown {
                SummaryView(recording: recording)
            } else if paragraphs.isEmpty {
                Text(tr("No speech detected in this recording", "이 녹음에는 말소리가 없어요"))
                    .textRole(.body)
                    .foregroundStyle(Palette.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                text(result, paragraphs: spoken?.paragraphs ?? paragraphs, alone: spoken != nil)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .top) { Hairline() }
        .overlay(alignment: .top) {
            if !summaryShown, !paragraphs.isEmpty, !result.speakers.isEmpty {
                PeopleRow(recording: recording, result: result, picked: spoken?.group, canEdit: canEdit, fold: place.fold,
                          names: place.names, pick: show) { tall in
                    if abs(tall - head) > 0.5 {
                        head = tall
                    }
                }
            }
        }
        // The row folds away under the header, not over it.
        .clipShape(RowClip())
    }

    private func text(_ result: MeetingResult, paragraphs: [TranscriptParagraph], alone: Bool) -> some View {
        // Nothing observes it: the text reads it as it is drawn, right after this.
        place.head = result.speakers.isEmpty ? 0 : head
        return TranscriptText(paragraphs: paragraphs, result: result, language: recording.language, search: navigation.transcriptSearch,
                              found: $found, cursor: cursor, following: following, place: place, editing: editing?.id,
                              offered: offered, stamp: RowStamp()) { paragraph in
            row(paragraph, of: result, alone: alone)
                .modifier(StandsOut(names: place.names, speaker: paragraph.speaker, alone: alone))
        }
    }
}

// MARK: One speaker's words

extension TranscriptDetail {
    /// The speaker whose words are shown alone, and their paragraphs. Nil while everything is shown.
    private func spoken(in result: MeetingResult,
                        of paragraphs: [TranscriptParagraph]) -> (group: SpeakerGroup, paragraphs: [TranscriptParagraph])? {
        guard let spokenBy, spokenBy.search == navigation.transcriptSearch, let group = result.group(of: spokenBy.speaker) else {
            return nil
        }
        let theirs = Transcript.paragraphs(paragraphs, of: group)
        return theirs.isEmpty ? nil : (group: group, paragraphs: theirs)
    }

    /// The same speaker for the player, which plays nobody else meanwhile.
    private var alone: SpokenAlone? {
        guard spokenBy != nil, let result = recording.result else { return nil }
        return spoken(in: result, of: Transcript.paragraphs(result)).map { SpokenAlone($0.group, in: result) }
    }

    /// Shows only what this speaker says, or everything again.
    private func show(_ speaker: Int?) {
        guard saveEdit() else {
            return
        }
        place.stay()
        spokenBy = speaker.map { SpokenBy(speaker: $0, search: navigation.transcriptSearch) }
        place.fold.open()
        // Opening the menu may have taken the text away from what is played.
        if speaker != nil, player.isPlaying {
            following.comeBack()
        }
    }

    /// Shows everything again around a paragraph, which stays where it is on screen.
    func showAround(_ paragraph: TranscriptParagraph, of result: MeetingResult) {
        guard saveEdit() else {
            return
        }
        place.hold(paragraph.id, of: result.segments)
        spokenBy = nil
    }

    /// The places the search found, for the bar that steps through them. A step to a line that isn't shown
    /// shows everything again in the same update, so the line is there when the text goes to it.
    private var stepping: Binding<FoundPlaces> {
        Binding { found } set: { now in
            if now.steps != found.steps, now.places.indices.contains(now.current), hides(now.places[now.current].line) {
                spokenBy = nil
            }
            found = now
        }
    }

    private func hides(_ line: Int) -> Bool {
        guard let result = recording.result, let spoken = self.spoken(in: result, of: Transcript.paragraphs(result)) else {
            return false
        }
        return Transcript.paragraph(of: line, in: spoken.paragraphs) == nil
    }
}

/// The title's band, which tells what is in it whether the pane is narrow. Apart from the page, so that only
/// the band is made again when that changes, never the text.
private struct FittedHeader<Content: View>: View {
    @ViewBuilder let content: (_ narrow: Bool) -> Content
    @State private var narrow = false

    /// What the English row takes while a name is typed beside the search: 520 with the longest word `FindBar`
    /// shows and "1 / 1,062", and 260 for the field with Cancel and Save, which are squeezed below that.
    private static var room: CGFloat { 780 }

    var body: some View {
        HeaderBand { content(narrow) }
            // As wide as the pane, whatever is in it: a wider row would push the whole page out of its column.
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: Bool.self) { $0.size.width < Self.room } action: { narrow = $0 }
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
