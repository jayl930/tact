import AppKit
import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

/// Under a transcript's title: the meeting it was recorded for, where it is saved and learning its voices, quiet
/// chips alike.
/// The date and the length are in the list already; the language can be read.
struct TranscriptHeading: View {
    @Environment(ProcessingQueue.self) private var queue
    @Environment(VoiceTeacher.self) private var teacher
    @Environment(VoiceListener.self) private var listener
    let recording: Recording
    /// The summary shows: the folder is the summary's then.
    let showsSummary: Bool
    /// Opens the page for picking the segments voices are learned from.
    @Binding var choosesSegments: Bool
    @State private var learning = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.tight) {
            let done = teachable.map { teacher.lessons(in: recording, result: $0).areDone } ?? false
            // A narrow window puts the folder on its own line rather than cut the meeting's name.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.standard) {
                    MeetingChip(recording: recording).fixedSize()
                    folder.fixedSize()
                    learn(done: done).fixedSize()
                }
                HStack(spacing: Space.standard) {
                    MeetingChip(recording: recording).fixedSize()
                    folder.fixedSize()
                    learn(done: done, short: true).fixedSize()
                }
                VStack(alignment: .leading, spacing: 6) {
                    MeetingChip(recording: recording)
                    // The folder's name gives way: the chip after it is short already.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: Space.standard) {
                            folder.fixedSize()
                            learn(done: done).fixedSize()
                        }
                        HStack(spacing: Space.standard) {
                            folder
                            learn(done: done, short: true).fixedSize()
                        }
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
                            queue.export(recording.id, languageName: Languages.name(recording.language))
                        }
                    }
                }
                .textRole(.secondary)
            }
            if recording.status == .done, recording.result?.missingTrack != nil {
                warning(tr("One side of the conversation is missing: Tact couldn't read its audio file.",
                           "오디오 파일 하나를 읽지 못해 한쪽 대화만 변환됐어요."))
            }
            if recording.status == .done, recording.result?.speakersFailed == true {
                warning(tr("Couldn't separate speakers. Try transcribing again.", "목소리를 구분하지 못했어요. 다시 변환해 보세요."))
            }
        }
        // What was heard in the panel ends with it.
        .onChange(of: learning) { listener.stop() }
        .onChange(of: recording.teachesVoices) { learning = false }
    }

    /// The transcript its voices can be learned from now, if they can.
    private var teachable: MeetingResult? { recording.teachesVoices ? recording.result : nil }

    /// What the transcript lacks.
    private func warning(_ text: String) -> some View {
        Text(text)
            .textRole(.secondary)
            .foregroundStyle(Palette.warning)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func learn(done: Bool, short: Bool = false) -> some View {
        if let result = teachable {
            LearnChip(recording: recording, result: result, done: done, short: short, open: $learning) {
                choosesSegments = true
            }
        }
    }

    @ViewBuilder private var folder: some View {
        if showsSummary {
            if recording.summary != nil {
                PlaceChip(recording: recording, kind: .summary).id(FileKind.summary)
            }
        } else if recording.status != .recording {
            PlaceChip(recording: recording, kind: .transcript).id(FileKind.transcript)
        }
    }
}

/// A small symbol and a word, in grey, that shows a soft background under the pointer: the meeting and
/// the folder under a transcript's title. The background reaches past the text, so the symbol lines up
/// with the title above it.
struct HeaderChip: View {
    let symbol: String
    let title: String
    var lit = false
    /// Says that a click opens a menu.
    var opens = false

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).textRole(.small)
            Text(title)
                .lineLimit(1)
                .truncationMode(.middle)
            if opens {
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(lit ? Palette.rowHover : .clear)
                // Lights and dims like any hover, also when its menu closes with the pointer elsewhere. On
                // the background alone: a title that changes with it is there at once.
                .animation(Motion.hovering(lit), value: lit)
        }
        .padding(.horizontal, -5)
        .padding(.vertical, -2)
        .contentShape(Rectangle())
    }
}

/// The meeting a transcript belongs to. Clicking it lists the meetings to move it to, with a search
/// and "No meeting". Not while it is being recorded.
struct MeetingChip: View {
    @Environment(Library.self) private var library
    @Environment(ProcessingQueue.self) private var queue
    let recording: Recording
    @State private var open = false
    @State private var hovering = false

    private var meeting: Meeting? {
        recording.meetingID.flatMap { id in library.meetings.first { $0.id == id } }
    }

    var body: some View {
        Button { open.toggle() } label: {
            HeaderChip(symbol: "calendar", title: meeting?.name ?? tr("No meeting", "회의 없음"), lit: hovering || open)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .disabled(recording.status == .recording)
        .help(tr("Change meeting", "회의 변경"))
        .accessibilityLabel(tr("Meeting: \(meeting?.name ?? "none")", "회의: \(meeting?.name ?? "없음")"))
        .accessibilityHint(tr("Change meeting", "회의 변경"))
        .tactMenu(isPresented: $open, width: 240) { _ in
            MeetingMenu(current: meeting?.id) { picked in
                try? queue.changeMeeting(recording.id, to: picked, languageName: Languages.name(recording.language))
            }
        }
    }
}

/// Every meeting, to search through, and "No meeting" at the bottom. The list is as tall as all the
/// meetings, up to seven, and keeps that size while typing, so the menu doesn't jump.
struct MeetingMenu: View {
    @Environment(Library.self) private var library
    @Environment(\.closeMenu) private var closeMenu
    let current: Meeting.ID?
    let pick: (Meeting.ID?) -> Void
    @State private var query = ""

    /// Rows the list shows before it scrolls: room for every meeting up to seven, and for the "no match"
    /// line at least. With more than seven, half a row follows, so the cut one says that the list scrolls.
    private var rows: CGFloat { library.meetings.count > 7 ? 7.5 : CGFloat(max(library.meetings.count, 2)) }

    private var typed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var matches: [Meeting] {
        typed.isEmpty ? library.meetings : library.meetings.filter { $0.name.localizedCaseInsensitiveContains(typed) }
    }

    var body: some View {
        let found = matches
        VStack(alignment: .leading, spacing: 0) {
            MenuSearchRow(hint: tr("Search meetings", "회의 검색"), text: $query) {
                // Not before anything is typed: Return would move the transcript to whichever is first.
                if !typed.isEmpty, let first = found.first {
                    closeMenu?()
                    pick(first.id)
                }
            }
            MenuDivider()
            Group {
                if found.isEmpty {
                    Text(tr("No matching meetings", "일치하는 회의가 없어요"))
                        .textRole(.secondary)
                        .foregroundStyle(Palette.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(found) { meeting in
                                MenuRow(title: meeting.name, trailing: meeting.id == current ? "checkmark" : nil, typed: typed,
                                        lit: !typed.isEmpty && meeting.id == found.first?.id) {
                                    pick(meeting.id)
                                } icon: {
                                    Image(systemName: "calendar").textRole(.small).frame(width: 18)
                                }
                            }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
            .frame(height: rows * Metrics.control)
            MenuDivider()
            MenuRow(title: tr("No meeting", "회의 없음"), muted: true, trailing: current == nil ? "checkmark" : nil) {
                pick(nil)
            } icon: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .medium)).frame(width: 18)
            }
        }
        .padding(5)
    }
}

/// A transcript that isn't there yet: it is being made, failed, or waits.
struct UnfinishedTranscript: View {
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
