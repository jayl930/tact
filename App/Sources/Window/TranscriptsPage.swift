import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

struct TranscriptsPage: View {
    @Environment(Library.self) private var library
    @Environment(Navigation.self) private var navigation
    @Environment(ProcessingQueue.self) private var queue
    /// Kept by Navigation, so the list is still searched when you come back to it.
    private var search: String {
        get { navigation.transcriptSearch }
        nonmutating set { navigation.transcriptSearch = newValue }
    }
    /// What the list is searched for: `search` after a short pause in typing.
    @State private var query = ""
    /// The transcripts with `query` in their text. Looking through every line of every transcript takes
    /// a moment, so it happens once per search, off the main thread.
    @State private var said: Set<UUID> = []
    @State private var savingFavorite = false
    @Namespace private var selectionSpace
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let shown = filtered
        // The picked transcript, or the first one when nothing (or something not listed) is picked.
        let selected = (shown.first { $0.id == navigation.transcript } ?? shown.first)?.id
        ListDetail {
            list(shown, selected: selected)
        } detail: {
            detail(selected)
                .animation(Motion.detail, value: selected)
        }
        .floatingMenu(width: 218, trailing: true, close: closeMenus) { height in
            if navigation.choosingFilter {
                FilterMenu(maxHeight: min(330, height))
            } else {
                SaveFavorite(close: closeMenus)
            }
        }
        .onDisappear { navigation.choosingFilter = false }
        // ↑ ↓ go through the list; ⌘N here means a file to transcribe.
        .onRequest([.previous, .next, .new]) { command in
            if command == .new {
                navigation.page = .upload
            } else {
                navigation.transcript = rowBeside(selected, in: shown.map(\.id), command)
            }
        }
        .onChange(of: shown.map(\.id)) { old, new in
            if let next = rowAfterDeleting(navigation.transcript, from: old, to: new), library.recording(navigation.transcript ?? next) == nil {
                navigation.transcript = next
            }
        }
        .onChange(of: selected, initial: true) {
            // Keeps the one shown open when a new recording appears above it.
            if navigation.transcript.flatMap(library.recording) == nil {
                navigation.transcript = selected
            }
        }
        .task(id: Search(text: search, transcripts: library.recordings.count { $0.status == .done })) {
            let text = search.trimmingCharacters(in: .whitespaces)
            var found: Set<UUID> = []
            if !text.isEmpty {
                try? await Task.sleep(for: .milliseconds(150))
                found = await Self.transcripts(saying: text, in: library.recordings)
            }
            if !Task.isCancelled {
                query = text
                said = found
            }
        }
    }

    @ViewBuilder
    private func detail(_ selected: UUID?) -> some View {
        if let recording = selected.flatMap(library.recording) {
            TranscriptDetail(recording: recording)
                .id(recording.id)
                .transition(Motion.detailTransition)
        } else if library.recordings.isEmpty {
            emptyState
        }
    }

    // MARK: List

    /// The search, with the filter as a button beside it; its chips take a line only once one is set.
    private var searchAndFilter: some View {
        VStack(alignment: .leading, spacing: Space.small) {
            HStack(spacing: Space.tight) {
                SearchField(text: Binding { search } set: { search = $0 }, prompt: tr("Search", "검색"))
                if !library.recordings.isEmpty {
                    ActionButton(tr("Filter", "필터"), systemImage: "line.3.horizontal.decrease", kind: .quiet, iconOnly: true) {
                        savingFavorite = false
                        navigation.choosingFilter.toggle()
                    }
                    .menuAnchor(navigation.choosingFilter)
                }
            }
            if !navigation.filter.isEmpty {
                filterChips
                    .transition(Motion.reveal)
            }
        }
        .animation(Motion.row, value: navigation.filter.isEmpty)
        .padding(.horizontal, Metrics.listInset)
        .padding(.bottom, Space.small)
    }

    private func list(_ shown: [Recording], selected: UUID?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HeaderBand(inset: Metrics.listInset) {
                PageTitle(Page.transcripts.title)
                Spacer(minLength: Space.small)
                if canSave {
                    ActionButton(tr("Add to favorites", "즐겨찾기에 추가"), kind: .quiet) {
                        navigation.choosingFilter = false
                        savingFavorite = true
                    }
                }
            }
            .menuAnchor(savingFavorite && canSave)
            searchAndFilter
            if shown.isEmpty, !library.recordings.isEmpty {
                // Said where the list is, under the search that emptied it.
                Text(tr("No matching transcripts", "조건에 맞는 회의록이 없어요"))
                    .textRole(.secondary)
                    .foregroundStyle(Palette.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(days(shown), id: \.day) { day in
                            Text(AppLanguage.current.day(day.day))
                                .textRole(.small)
                                .foregroundStyle(Palette.secondary)
                                .padding(.horizontal, 8)
                                .padding(.top, 8)
                                .padding(.bottom, 4)
                            ForEach(day.items) { recording in
                                TranscriptRow(recording: recording, selected: recording.id == selected) {
                                    navigation.transcript = recording.id
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 12)
                    .environment(\.selectionSpace, selectionSpace)
                    .animation(Motion.selection, value: selected)
                    .animation(Motion.row, value: shown.map(\.id))
                }
                // An upload is listed under the day it was recorded, which may be far down.
                .onChange(of: selected, initial: true) { _, id in
                    if let id {
                        scroll.scrollTo(id)
                    }
                }
            }
        }
    }

    /// First run (no folder yet) points to Folders; otherwise says where transcripts come from.
    private var emptyState: some View {
        let firstRun = library.folders.isEmpty
        return VStack(spacing: 8) {
            Text(firstRun ? tr("Add a folder to start", "폴더를 추가하고 시작하세요") : tr("No transcripts yet", "아직 회의록이 없어요"))
                .textRole(.section)
            Text(firstRun
                 ? tr("Tact saves every transcript as a Markdown file in a folder you choose. Add one in Folders.",
                      "회의록은 선택한 폴더에 Markdown 파일로 저장돼요. 폴더 메뉴에서 추가해 주세요.")
                 : tr("Record from the menu bar, or upload a file. Transcripts show up here.",
                      "메뉴 막대에서 녹음하거나 파일을 업로드하면 여기에 회의록이 표시돼요."))
                .textRole(.secondary)
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
            if firstRun {
                ActionButton(tr("Add folder", "폴더 추가"), kind: .primary) {
                    navigation.page = .folders
                    FolderChooser.choose(for: queue)
                }
                    .padding(.top, 8)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Titles and names are matched against what is typed at once; the transcripts' own text (`said`)
    /// follows after the pause, so the list never lags a key behind for what is quick to look up.
    private var filtered: [Recording] {
        let typed = search.trimmingCharacters(in: .whitespaces)
        let people = Set(library.people.filter { $0.name.localizedCaseInsensitiveContains(typed) }.map(\.id))
        return library.recordings.filter { recording in
            guard navigation.filter.matches(recording) else {
                return false
            }
            guard !typed.isEmpty else {
                return true
            }
            if recording.title.localizedCaseInsensitiveContains(typed) {
                return true
            }
            let speakers = recording.result?.speakers.compactMap(\.personID) ?? []
            if !people.isDisjoint(with: recording.attendeeIDs + speakers) {
                return true
            }
            return !query.isEmpty && said.contains(recording.id)
        }
    }

    /// Searched again when the text changes or another recording is transcribed.
    private struct Search: Equatable {
        var text: String
        var transcripts: Int
    }

    private nonisolated static func transcripts(saying text: String, in recordings: [Recording]) async -> Set<UUID> {
        var found: Set<UUID> = []
        for recording in recordings where !Task.isCancelled {
            if recording.result?.segments.contains(where: { $0.text.localizedCaseInsensitiveContains(text) }) == true {
                found.insert(recording.id)
            }
        }
        return found
    }

    private func days(_ shown: [Recording]) -> [(day: Date, items: [Recording])] {
        let grouped = Dictionary(grouping: shown) { Calendar.current.startOfDay(for: $0.startedAt) }
        return grouped.keys.sorted(by: >).map { day in
            (day, (grouped[day] ?? []).sorted { $0.startedAt > $1.startedAt })
        }
    }

    // MARK: Filters

    private var canSave: Bool {
        !navigation.filter.isEmpty && !library.favorites.contains { $0.filter == navigation.filter }
    }

    private var filterChips: some View {
        FlowLayout(spacing: 5) {
            ForEach(navigation.filter.personIDs.compactMap(library.person)) { person in
                FilterChip(kind: tr("Person", "사람"), name: person.name) {
                    navigation.filter.personIDs.removeAll { $0 == person.id }
                }
                .transition(Motion.chip(reduced: reduced))
            }
            if let folder = library.folders.first(where: { $0.id == navigation.filter.folderID }) {
                FilterChip(kind: tr("Folder", "폴더"), name: folder.name) { navigation.filter.folderID = nil }
                .transition(Motion.chip(reduced: reduced))
            }
            if let meeting = library.meetings.first(where: { $0.id == navigation.filter.meetingID }) {
                FilterChip(kind: tr("Meeting", "회의"), name: meeting.name) { navigation.filter.meetingID = nil }
                .transition(Motion.chip(reduced: reduced))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(Motion.chip, value: navigation.filter)
    }

    private func closeMenus() {
        navigation.choosingFilter = false
        savingFavorite = false
    }
}

private struct FilterChip: View {
    let kind: String
    let name: String
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Text(kind).foregroundStyle(Palette.secondary)
            Text(name).lineLimit(1).frame(maxWidth: 130).fixedSize()
            Button {
                if RemoveGuard.allows() {
                    remove()
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(Palette.secondary)
                    .frame(width: 14, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("Remove \(name)", "\(name) 제거"))
        }
        .textRole(.small)
        .padding(.leading, 9)
        .padding(.trailing, 4)
        .frame(height: 22)
        .background(Palette.tile, in: Capsule())
    }
}

/// People, folders and meetings to narrow the list to. People add up; a transcript has one folder and
/// one meeting, so picking another replaces it.
private struct FilterMenu: View {
    @Environment(Library.self) private var library
    @Environment(Navigation.self) private var navigation
    let maxHeight: CGFloat

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                title(Page.people.title)
                // You are in every meeting, so you are nothing to filter by.
                ForEach(library.people.filter { !$0.isMe }) { person in
                    let on = navigation.filter.personIDs.contains(person.id)
                    row(person.name, on: on) {
                        if on {
                            navigation.filter.personIDs.removeAll { $0 == person.id }
                        } else {
                            navigation.filter.personIDs.append(person.id)
                        }
                    }
                }
                if !library.folders.isEmpty {
                    title(Page.folders.title)
                }
                ForEach(library.folders) { folder in
                    let on = navigation.filter.folderID == folder.id
                    row(folder.name, on: on) { navigation.filter.folderID = on ? nil : folder.id }
                }
                if !library.meetings.isEmpty {
                    title(Page.meetings.title)
                }
                ForEach(library.meetings) { meeting in
                    let on = navigation.filter.meetingID == meeting.id
                    row(meeting.name, on: on) { navigation.filter.meetingID = on ? nil : meeting.id }
                }
            }
            .padding(6)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: maxHeight)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .textRole(.small)
            .foregroundStyle(Palette.secondary)
            .padding(EdgeInsets(top: 6, leading: 8, bottom: 3, trailing: 8))
    }

    private func row(_ name: String, on: Bool, pick: @escaping () -> Void) -> some View {
        HoverRow(radius: 6, selected: false) {
            pick()
            navigation.choosingFilter = false
        } content: {
            HStack {
                Text(name).textRole(.body).lineLimit(1)
                Spacer()
                if on {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.secondary)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Names the current filter, picks its color and puts it in the sidebar.
private struct SaveFavorite: View {
    @Environment(Library.self) private var library
    @Environment(Navigation.self) private var navigation
    let close: () -> Void
    @State private var name = ""
    @State private var color = 0
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField(hint: tr("Name", "이름"), text: $name)
                .textFieldStyle(.plain)
                .textRole(.body)
                .takesKeyboard($focused)
                .padding(.horizontal, 9)
                .frame(height: 30)
                .background(Palette.background, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Palette.outline, lineWidth: 1.5))
                .onSubmit(save)
                .onExitCommand(perform: close)
            HStack(spacing: 8) {
                ForEach(Palette.favorites.indices, id: \.self) { i in
                    Button { color = i } label: {
                        Circle()
                            .fill(Palette.favorite(i))
                            .frame(width: 16, height: 16)
                            .overlay(Circle().inset(by: -3.5).strokeBorder(color == i ? Palette.on : .clear, lineWidth: 1.5))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tr("Color \(i + 1)", "색상 \(i + 1)"))
                    .accessibilityAddTraits(color == i ? .isSelected : [])
                }
            }
            .padding(.horizontal, 4)
            Button(action: save) {
                Text(tr("Add to favorites", "즐겨찾기에 추가"))
                    .textRole(.secondary, emphasized: true)
                    .frame(maxWidth: .infinity)
                    .frame(height: 26)
                    .foregroundStyle(Palette.buttonForeground)
                    .background(Palette.buttonBackground, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .onAppear {
            name = suggestion
            color = library.favorites.count % Palette.favorites.count
        }
    }

    /// "지수 · Design"
    private var suggestion: String {
        let filter = navigation.filter
        let parts = filter.personIDs.compactMap { library.person($0)?.name }
            + [library.folders.first { $0.id == filter.folderID }?.name, library.meetings.first { $0.id == filter.meetingID }?.name]
            .compactMap { $0 }
        return parts.joined(separator: " · ")
    }

    private func save() {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let last = library.favorites.map(\.position).max() ?? -1
        try? library.save(Favorite(
            name: typed.isEmpty ? suggestion : typed,
            colorIndex: color,
            filter: navigation.filter,
            position: last + 1
        ))
        close()
    }
}

/// Two lines: the title, then the time and length. A status takes their place only while it matters.
struct TranscriptRow: View {
    @Environment(ProcessingQueue.self) private var queue
    @Environment(Summarizer.self) private var summarizer
    @Environment(RecorderController.self) private var recorder
    let recording: Recording
    let selected: Bool
    let pick: () -> Void

    /// Failed, or done with an error to show: the file wasn't saved, or transcribing again failed.
    private var failed: Bool {
        recording.status == .failed || recording.lastError != nil && recording.status == .done
    }

    var body: some View {
        HoverRow(radius: 7, selected: selected, action: pick) {
            VStack(alignment: .leading, spacing: 2) {
                Text(recording.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    // The weight changes at once: two weights fading into each other split the words.
                    .transaction { $0.animation = nil }
                    .lineLimit(1)
                Text(recording.statusText(queue, paused: recorder.isPaused) ?? summarizing ?? time)
                    .textRole(.small)
                    .monospacedDigit()
                    .foregroundStyle(failed ? Palette.failed : Palette.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: Metrics.twoLineRow)
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// While its summary is made, the row says so: it may be asked from another transcript's page.
    private var summarizing: String? {
        if case .making = summarizer.states[recording.id] {
            return tr("Summarizing", "요약 중")
        }
        return nil
    }

    private var time: String {
        // Start~end tells apart two meetings of the same morning, which get the same default title.
        let app = AppLanguage.current
        guard let end = recording.end else {
            return app.timeRange(recording.startedAt, nil)
        }
        return "\(app.timeRange(recording.startedAt, end)) · \(app.length(recording.duration))"
    }
}

extension Recording {
    /// What is going on with it, or nil once it is simply done.
    @MainActor
    func statusText(_ queue: ProcessingQueue, paused: Bool = false) -> String? {
        switch status {
        // Only one recording runs at a time, so the recorder's pause is this one's.
        case .recording: return paused ? tr("Paused", "일시정지") : tr("Recording", "녹음 중")
        case .queued: return nextAttemptAt == nil ? tr("Waiting", "대기 중") : tr("Trying again soon", "곧 다시 시도해요")
        case .waiting:
            return waitReason == .onReturn ? tr("Transcribes when you return", "Mac을 깨우면 변환") : tr("Not transcribed", "변환 안 됨")
        case .processing:
            let progress = queue.current.flatMap { $0.recordingID == id ? $0.progress : nil }
            return "\(EngineProgress.Stage.transcribing.title) \(Int((progress?.fraction ?? 0) * 100))%"
        case .failed: return tr("Failed", "실패")
        case .done:
            guard lastError != nil else {
                return nil
            }
            return fileNotSaved ? tr("File not saved", "파일 저장 안 됨") : tr("Transcribing again failed", "다시 변환하지 못했어요")
        }
    }
}

/// A list row that highlights under the pointer and while selected.
struct HoverRow<Content: View>: View {
    let radius: CGFloat
    let selected: Bool
    let action: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            content()
                .background { RowBackground(selected: selected, hovering: hovering, color: Palette.tile, radius: radius) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressableRow)
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        // Under the other rows, so the highlight doesn't cover the names it slides past.
        .zIndex(selected ? -1 : 0)
    }
}

/// A row's background: the picked one's, which moves from row to row, or the pointer's.
struct RowBackground: View {
    let selected: Bool
    let hovering: Bool
    let color: Color
    let radius: CGFloat

    var body: some View {
        if selected {
            SelectionBackground(color, radius: radius)
        } else {
            RoundedRectangle(cornerRadius: radius).fill(hovering ? Palette.rowHover : .clear)
        }
    }
}

struct SearchField: View {
    @Binding var text: String
    let prompt: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").textRole(.small).foregroundStyle(Palette.secondary)
                .accessibilityHidden(true)
            TextField(hint: prompt, text: $text).textFieldStyle(.plain).textRole(.secondary)
                .focused($focused)
                // Esc empties the search first, then leaves the field, as Finder's does.
                .onExitCommand {
                    if text.isEmpty {
                        focused = false
                    } else {
                        text = ""
                    }
                }
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .textRole(.small)
                        .foregroundStyle(Palette.secondary)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("Clear search", "검색어 지우기"))
            }
        }
        // ⌘F
        .onRequest([.find]) { _ in focused = true }
        .padding(.horizontal, 9)
        .frame(height: 28)
        .background(Palette.tile, in: RoundedRectangle(cornerRadius: 7))
    }
}
