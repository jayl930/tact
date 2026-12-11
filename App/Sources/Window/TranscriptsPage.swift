import AppKit
import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

struct TranscriptsPage: View {
    @Environment(Library.self) private var library
    @Environment(Navigation.self) private var navigation
    @Binding var meetingFilter: UUID?
    @State private var selection: UUID?
    @State private var search = ""

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Transcripts").font(.system(size: 20, weight: .semibold))
                    SearchField(text: $search, prompt: "Search words, people, meetings")
                }
                .padding(16)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(days, id: \.title) { day in
                            Text(day.title)
                                .font(.system(size: 11))
                                .foregroundStyle(Palette.secondary)
                                .padding(.horizontal, 10)
                                .padding(.top, 12)
                                .padding(.bottom, 4)
                            ForEach(day.items) { recording in
                                TranscriptRow(recording: recording, selected: recording.id == selectedID)
                                    .onTapGesture { selection = recording.id }
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 12)
                }
            }
            .frame(width: 330)
            Rectangle().fill(Palette.hairline).frame(width: 1)
            if let recording = selectedID.flatMap(library.recording) {
                TranscriptDetail(recording: recording)
                    .id(recording.id)
            } else if library.recordings.isEmpty {
                emptyState
            } else {
                Text("Select a transcript")
                    .foregroundStyle(Palette.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// First run (no folder yet) points to Folders; otherwise says where transcripts come from.
    private var emptyState: some View {
        let firstRun = library.folders.isEmpty
        return VStack(spacing: 8) {
            Text(firstRun ? "Add a folder to start" : "No transcripts yet")
                .font(.system(size: 15, weight: .semibold))
            Text(firstRun
                 ? "Tact saves every transcript as a Markdown file in a folder you choose. Add one in Folders."
                 : "Record from the menu bar, or import audio. Transcripts show up here.")
                .font(.system(size: 12))
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
            if firstRun {
                Button { navigation.page = .folders } label: {
                    Text("Add folder")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 16)
                        .frame(height: 30)
                        .foregroundStyle(Palette.buttonForeground)
                        .background(Palette.buttonBackground, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 8)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The picked transcript, or the first one when nothing (or something since deleted) is picked.
    private var selectedID: UUID? {
        let shown = filtered
        return selection.flatMap { id in shown.contains { $0.id == id } ? id : nil } ?? shown.first?.id
    }

    private var filtered: [Recording] {
        let query = search.trimmingCharacters(in: .whitespaces)
        let names = library.names
        return library.recordings.filter { recording in
            guard meetingFilter == nil || recording.meetingID == meetingFilter else {
                return false
            }
            guard !query.isEmpty else {
                return true
            }
            if recording.title.localizedCaseInsensitiveContains(query) {
                return true
            }
            if recording.attendeeIDs.contains(where: { names[$0]?.localizedCaseInsensitiveContains(query) == true }) {
                return true
            }
            return recording.result?.segments.contains { $0.text.localizedCaseInsensitiveContains(query) } == true
        }
    }

    private var days: [(title: String, items: [Recording])] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: filtered) { calendar.startOfDay(for: $0.startedAt) }
        return grouped.keys.sorted(by: >).map { day in
            let title: String
            if calendar.isDateInToday(day) {
                title = "Today"
            } else if calendar.isDateInYesterday(day) {
                title = "Yesterday"
            } else {
                title = day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
            }
            return (title, (grouped[day] ?? []).sorted { $0.startedAt > $1.startedAt })
        }
    }
}

struct TranscriptRow: View {
    @Environment(ProcessingQueue.self) private var queue
    @Environment(Library.self) private var library
    let recording: Recording
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(recording.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Spacer()
                Text(time).font(.system(size: 11)).foregroundStyle(Palette.secondary).monospacedDigit()
            }
            HStack(spacing: 8) {
                PeopleAvatars(ids: speakerPeople, size: 18)
                Text(statusText)
                    .font(.system(size: 11))
                    .foregroundStyle(recording.status == .failed ? Palette.warning : Palette.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(selected ? Palette.tile : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
    }

    private var time: String {
        let start = recording.startedAt.formatted(date: .omitted, time: .shortened)
        let minutes = Int((recording.duration / 60).rounded())
        return recording.status == .recording ? start : "\(start) · \(minutes) min"
    }

    private var speakerPeople: [UUID] {
        recording.result?.speakers.compactMap(\.personID) ?? recording.attendeeIDs
    }

    private var statusText: String {
        switch recording.status {
        case .recording: return "Recording"
        case .queued: return recording.nextAttemptAt == nil ? "Waiting to transcribe" : "Retrying soon"
        case .waiting:
            if recording.waitReason == .onReturn {
                return "Transcribes when you return"
            }
            return recording.lastError.map { "\($0) Not transcribed yet" } ?? "Not transcribed yet"
        case .processing:
            let percent = Int((queue.current?.progress.fraction ?? 0) * 100)
            return "Transcribing · \(percent)%"
        case .failed: return "Failed: \(recording.lastError ?? "unknown error")"
        case .done:
            if recording.lastError != nil {
                return "Transcribed · the file couldn't be saved"
            }
            let speakers = recording.result?.speakers ?? []
            let named = speakers.filter { $0.personID.flatMap(library.person) != nil }.count
            return "Saved · \(named) of \(speakers.count) speakers named"
        }
    }
}

struct TranscriptDetail: View {
    @Environment(Library.self) private var library
    @Environment(ProcessingQueue.self) private var queue
    let recording: Recording
    @State private var relabeling: Int?
    @State private var editedFile: String?
    @State private var confirmingDelete = false
    @State private var title: String
    @State private var renaming = false
    @FocusState private var editingTitle: Bool

    init(recording: Recording) {
        self.recording = recording
        _title = State(initialValue: recording.title)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Title and buttons side by side when there's room; buttons under the title when not.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top) {
                    heading.frame(minWidth: 180, alignment: .leading)
                    Spacer()
                    actions
                }
                VStack(alignment: .leading, spacing: 12) {
                    heading
                    actions
                }
            }
            .padding(20)

            if let result = recording.result {
                speakerChips(result)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
                Rectangle().fill(Palette.hairline).frame(height: 1)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(result.segments.enumerated()), id: \.offset) { _, segment in
                            line(segment, result: result)
                        }
                    }
                    .padding(20)
                    .textSelection(.enabled)
                }
            } else {
                Spacer()
            }
        }
        .alert("The transcript file was edited", isPresented: Binding(get: { editedFile != nil }, set: { if !$0 { editedFile = nil } })) {
            Button("Overwrite") {
                _ = try? queue.export(recording.id, languageName: Languages.name(recording.language), force: true)
            }
            Button("Keep my edits", role: .cancel) {}
        } message: {
            Text("The change is saved in Tact. Overwrite the file with it? Your edits in the file will be lost.")
        }
        .confirmationDialog("Delete \"\(recording.title)\"?", isPresented: $confirmingDelete) {
            Button("Delete", role: .destructive) {
                try? queue.delete(recording.id)
            }
        } message: {
            Text("The transcript is removed from Tact. Its audio and Markdown file move to the Trash.")
        }
    }

    private func rename() {
        renaming = false
        let ok = (try? queue.rename(recording.id, to: title, languageName: Languages.name(recording.language))) ?? true
        if !ok {
            editedFile = recording.exportPath
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 4) {
            // A plain title until clicked, so the window never opens with the cursor in it.
            if renaming {
                TextField("Meeting", text: $title)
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
                    .accessibilityLabel("Title")
            } else {
                Button {
                    title = recording.title
                    renaming = true
                } label: {
                    Text(recording.title)
                        .font(.system(size: 18, weight: .semibold))
                        .lineLimit(1)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Click to rename")
                .accessibilityHint("Rename")
            }
            Text(meta).font(.system(size: 12)).foregroundStyle(Palette.secondary).lineLimit(1).truncationMode(.middle)
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            if let path = recording.exportPath {
                PlainButton("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                }
            }
            if recording.status == .processing || recording.status == .queued {
                PlainButton("Stop") {
                    queue.stop(recording.id)
                }
            } else if recording.status != .recording && !recording.audioDeleted {
                PlainButton(recording.status == .done ? "Transcribe again" : "Transcribe") {
                    queue.transcribeNow(recording.id)
                }
            }
            if recording.status != .recording {
                PlainButton("Delete") {
                    confirmingDelete = true
                }
            }
        }
        .fixedSize()
    }

    private var meta: String {
        var parts = [
            recording.startedAt.formatted(date: .abbreviated, time: .shortened),
            "\(Int((recording.duration / 60).rounded())) min",
            recording.mode.title,
            Languages.name(recording.language),
        ]
        if let path = recording.exportPath {
            parts.append((path as NSString).abbreviatingWithTildeInPath)
        }
        return parts.joined(separator: " · ")
    }

    private func label(_ speaker: Speaker) -> String {
        guard let result = recording.result else {
            return "Speaker \(speaker.index + 1)"
        }
        return TranscriptRenderer.label(for: speaker, in: result, names: library.names)
    }

    private func speakerChips(_ result: MeetingResult) -> some View {
        let total = max(result.speakers.reduce(0) { $0 + $1.talkTime }, 1)
        return FlowLayout(spacing: 6) {
            ForEach(result.speakers.sorted { $0.talkTime > $1.talkTime }, id: \.index) { speaker in
                let known = speaker.personID.flatMap(library.person)
                let share = "\(Int((speaker.talkTime / total * 100).rounded()))%"
                Button {
                    relabeling = speaker.index
                } label: {
                    HStack(spacing: 6) {
                        Avatar(initial: known?.initial ?? "?", color: known.map { Palette.person($0.colorIndex) } ?? Palette.off, size: 18, ring: .clear)
                        Text(label(speaker)).font(.system(size: 12))
                        Text(share).font(.system(size: 11)).foregroundStyle(Palette.secondary)
                    }
                    .padding(.leading, 4)
                    .padding(.trailing, 10)
                    .frame(height: 26)
                    .background(known == nil ? .clear : Palette.tile, in: Capsule())
                    .overlay(Capsule().strokeBorder(known == nil ? Palette.secondary : .clear, style: StrokeStyle(lineWidth: 1, dash: [3])))
                }
                .buttonStyle(.plain)
                .popover(isPresented: Binding(get: { relabeling == speaker.index }, set: { if !$0 { relabeling = nil } })) {
                    RelabelPopover(title: speaker.personID == nil ? "Who is \(label(speaker))?" : "Who is this?", recording: recording, speaker: speaker.index) { person in
                        let ok = (try? queue.relabel(recording.id, speaker: speaker.index, as: person, languageName: Languages.name(recording.language))) ?? true
                        if !ok {
                            editedFile = recording.exportPath
                        }
                        if person == nil {
                            relabeling = nil
                        }
                    }
                }
            }
        }
    }

    private func line(_ segment: Segment, result: MeetingResult) -> some View {
        let speaker = result.speakers.first { $0.index == segment.speaker }
        return HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(TranscriptRenderer.timestamp(segment.start))
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(Palette.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(speaker.map(label) ?? "Speaker")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(speaker?.personID == nil ? Palette.secondary : Palette.text)
                Text(segment.text).font(.system(size: 13)).lineSpacing(3)
            }
        }
    }
}

/// Name a speaker in this transcript, then optionally learn their voice from its clear parts.
struct RelabelPopover: View {
    @Environment(Library.self) private var library
    @Environment(VoiceTeacher.self) private var teacher
    let title: String
    let recording: Recording
    let speaker: Int
    let pick: (UUID?) -> Void
    @State private var learning = false
    @State private var failed = false

    /// The live recording, so a pick shows at once.
    private var current: Recording { library.recordings.first { $0.id == recording.id } ?? recording }
    private var chosen: UUID? { current.result?.speakers.first { $0.index == speaker }?.personID }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .medium))
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(library.people) { person in
                        Button { pick(person.id) } label: {
                            HStack(spacing: 8) {
                                Avatar(initial: person.initial, color: Palette.person(person.colorIndex), size: 20, ring: .clear)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(person.name).font(.system(size: 13))
                                    Text(library.voiceStrength(of: person.id) == .none ? "No voice yet" : "Voice known")
                                        .font(.system(size: 10)).foregroundStyle(Palette.secondary)
                                }
                                Spacer()
                                if chosen == person.id {
                                    Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold))
                                }
                            }
                            .padding(.vertical, 3)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    Button("Unknown speaker") { pick(nil) }
                        .buttonStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.secondary)
                        .padding(.top, 4)
                }
            }
            .frame(maxHeight: 260)
            Rectangle().fill(Palette.hairline).frame(height: 1).padding(.vertical, 2)
            learnButton
        }
        .padding(14)
        .frame(width: 220)
    }

    @ViewBuilder private var learnButton: some View {
        let person = chosen
        let learned = person.map { library.learnedVoice(of: $0, from: recording.id) } ?? false
        let unclear = failed || !teacher.canLearn(from: current, speaker: speaker)
        Button {
            guard let person else {
                return
            }
            learning = true
            Task {
                let outcome = try? await teacher.learnAll(from: current, speaker: speaker, person: person)
                failed = outcome != .learned
                learning = false
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: learned ? "checkmark" : "waveform").font(.system(size: 11, weight: .semibold))
                Text(learned ? "Voice learned" : learning ? "Learning…" : unclear ? "Too unclear to learn" : "Learn voice")
                    .font(.system(size: 12, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .foregroundStyle(learned || unclear || person == nil ? Palette.secondary : Palette.buttonForeground)
            .background(learned || unclear || person == nil ? Palette.tile : Palette.buttonBackground, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(person == nil || learned || unclear || learning)
        .opacity(learned ? 0.6 : 1)
        .help(person == nil ? "Pick who this is first." : "Adds this speaker's clear parts to their voice.")
    }
}

struct SearchField: View {
    @Binding var text: String
    let prompt: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Palette.secondary)
            TextField(prompt, text: $text).textFieldStyle(.plain).font(.system(size: 12))
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(Palette.tile, in: RoundedRectangle(cornerRadius: 8))
    }
}

struct PlainButton: View {
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12))
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(Palette.tile, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
    }
}
