import AppKit
import DesignSystem
import SwiftUI
import TactCore

/// Under a transcript's title: the meeting it was recorded for and where it is saved, two quiet chips alike.
/// The date and the length are in the list already; the language can be read.
struct TranscriptHeading: View {
    @Environment(ProcessingQueue.self) private var queue
    let recording: Recording
    /// The summary shows: the folder is the summary's then.
    let showsSummary: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Space.tight) {
            // A narrow window puts the folder on its own line rather than cut the meeting's name.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.standard) {
                    MeetingChip(recording: recording).fixedSize()
                    folder.fixedSize()
                }
                VStack(alignment: .leading, spacing: 6) {
                    MeetingChip(recording: recording)
                    folder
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
            if recording.status == .done, recording.result?.speakersFailed == true {
                Text(tr("Couldn't tell the speakers apart. Transcribe again to retry.", "참석자를 구분하지 못했어요. 다시 변환하면 구분할 수도 있어요."))
                    .textRole(.secondary)
                    .foregroundStyle(Palette.warning)
                    .fixedSize(horizontal: false, vertical: true)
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
        .help(tr("Change meeting", "회의 바꾸기"))
        .accessibilityLabel(tr("Meeting: \(meeting?.name ?? "none")", "회의: \(meeting?.name ?? "없음")"))
        .accessibilityHint(tr("Change meeting", "회의 바꾸기"))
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
