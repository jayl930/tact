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
    /// The transcripts with `query` in their text, and where. Looking through every transcript's text
    /// takes a moment, so it happens once per search, off the main thread.
    @State private var said: [UUID: TextMatch] = [:]
    @State private var savingFavorite = false
    /// The search the suggestions were put away for, by Return or a pick.
    @State private var settled: String?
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
        }
        .floatingMenu(width: navigation.choosingFilter ? Metrics.list - Metrics.listInset * 2 : 218, trailing: !navigation.choosingFilter,
                      close: closeMenus) { height in
            if navigation.choosingFilter {
                FilterPanel(height: height)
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
            var found: [UUID: TextMatch] = [:]
            if !text.isEmpty {
                try? await Task.sleep(for: .milliseconds(150))
                found = (try? await library.transcripts(saying: text)) ?? [:]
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
        } else if library.recordings.isEmpty {
            emptyState
        }
    }

    // MARK: List

    /// The search, with the filter as a button beside it; its chips take a line only once one is set.
    /// The filter's panel and the search's suggestions open under the whole row, in the list's column.
    private func searchAndFilter(_ shown: [Recording]) -> some View {
        let typed = search.trimmingCharacters(in: .whitespaces)
        let suggesting = settled != search && !navigation.choosingFilter
            && !SearchSuggestions.suggestions(typed, library: library, filter: navigation.filter).isEmpty
        return VStack(alignment: .leading, spacing: Space.small) {
            HStack(spacing: Space.tight) {
                SearchField(text: Binding { search } set: { search = $0 }, prompt: tr("Search", "검색")) {
                    settled = search
                }
                if !library.recordings.isEmpty {
                    ActionButton(tr("Filter", "필터"), systemImage: "line.3.horizontal.decrease", kind: .quiet, iconOnly: true) {
                        savingFavorite = false
                        navigation.choosingFilter.toggle()
                    }
                    .background(navigation.choosingFilter ? Palette.rowHover : .clear, in: RoundedRectangle(cornerRadius: Radius.control))
                }
            }
            .menuAnchor(navigation.choosingFilter)
            .overlay(alignment: .topLeading) {
                if suggesting {
                    SearchSuggestions(typed: typed) {
                        search = ""
                        settled = nil
                    }
                    .offset(y: Metrics.control + 6)
                    .transition(MenuMotion.transition(anchor: .top))
                }
            }
            .animation(Motion.menuIn, value: suggesting)
            // Over the chips and the count below it, which the suggestions hang over.
            .zIndex(1)
            if !navigation.filter.isEmpty {
                filterChips
                    .transition(Motion.reveal)
            }
            if !typed.isEmpty || !navigation.filter.isEmpty {
                Text(count(shown, searching: !query.isEmpty))
                    .textRole(.small)
                    .monospacedDigit()
                    .foregroundStyle(Palette.secondary)
                    .transition(Motion.reveal)
            }
        }
        .animation(Motion.row, value: navigation.filter.isEmpty)
        // Opening a transcript puts the suggestions away, as Return does.
        .onChange(of: navigation.transcript) { settled = search }
        .padding(.horizontal, Metrics.listInset)
        .padding(.bottom, Space.small)
        // Over the list, which the suggestions hang over.
        .zIndex(1)
    }

    /// "회의록 5개", and where the search was found: "회의록 5개 · 10곳"
    private func count(_ shown: [Recording], searching: Bool) -> String {
        let transcripts = AppLanguage.transcripts(shown.count)
        let places = shown.reduce(0) { $0 + (said[$1.id]?.count ?? 0) }
        guard searching, places > 0 else {
            return transcripts
        }
        return transcripts + " · " + tr(places == 1 ? "1 match" : "\(places) matches", "\(places)곳")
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
            searchAndFilter(shown)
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
                    Highlight(selected) { lit in
                        LazyVStack(alignment: .leading, spacing: 0) {
                            // Narrowed to some days, it goes day by day; otherwise the last days, then months.
                            ForEach(TranscriptGroup.groups(shown, byDay: navigation.filter.days != nil)) { group in
                                HStack {
                                    Text(group.title(.current)).foregroundStyle(group.showsCount ? Palette.text : Palette.secondary)
                                    Spacer()
                                    if group.showsCount {
                                        Text("\(group.recordings.count)").monospacedDigit().foregroundStyle(Palette.secondary)
                                    }
                                }
                                .textRole(.small, emphasized: group.showsCount)
                                .padding(.horizontal, 8)
                                .padding(.top, 8)
                                .padding(.bottom, 4)
                                ForEach(group.recordings) { recording in
                                    TranscriptRow(recording: recording, selected: recording.id == lit, dated: group.rowsShowDate,
                                                  match: query.isEmpty ? nil : said[recording.id]) {
                                        navigation.transcript = recording.id
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 12)
                        .selectionHost(selectionSpace)
                        .animation(Motion.row, value: shown.map(\.id))
                    }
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
            let speakers = recording.namedSpeakers
            if !people.isDisjoint(with: recording.attendeeIDs + speakers) {
                return true
            }
            return !query.isEmpty && said[recording.id] != nil
        }
    }

    /// Searched again when the text changes or another recording is transcribed.
    private struct Search: Equatable {
        var text: String
        var transcripts: Int
    }

    // MARK: Filters

    /// A favorite keeps who and where, not when.
    private var canSave: Bool {
        let kept = navigation.filter.withoutDays
        return !kept.isEmpty && !library.favorites.contains { $0.filter == kept }
    }

    private var filterChips: some View {
        FlowLayout(spacing: 5) {
            if let days = navigation.filter.days {
                FilterChip(kind: tr("Date", "기간"), name: AppLanguage.current.days(days)) { navigation.filter.days = nil }
                .transition(Motion.chip(reduced: reduced))
            }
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
        let filter = navigation.filter.withoutDays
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
            filter: navigation.filter.withoutDays,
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
    /// Under a heading that is no one day, the row says its day.
    var dated = false
    /// Where a search was found in it: how often, and a line that says it.
    var match: TextMatch?
    let pick: () -> Void

    /// Failed, or done with an error to show: the file wasn't saved, or transcribing again failed.
    private var failed: Bool {
        recording.status == .failed || recording.lastError != nil && recording.status == .done
    }

    var body: some View {
        HoverRow(radius: 7, selected: selected, action: pick) {
            VStack(alignment: .leading, spacing: 2) {
                RowName(recording.title, picked: selected)
                    .lineLimit(1)
                Text(recording.statusText(queue, paused: recorder.isPaused) ?? summarizing ?? time)
                    .textRole(.small)
                    .monospacedDigit()
                    .foregroundStyle(failed ? Palette.failed : Palette.secondary)
                    .lineLimit(1)
                if let match {
                    Text(Self.snippet(match))
                        .textRole(.small)
                        .lineLimit(2)
                        .padding(.top, 1)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, match == nil ? 0 : 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: Metrics.twoLineRow)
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

    /// The line that says what was searched, with those words marked.
    static func snippet(_ match: TextMatch) -> AttributedString {
        var found = AttributedString(match.found)
        found.swiftUI.backgroundColor = Palette.found
        var line = AttributedString(match.before) + found + AttributedString(match.after)
        line.swiftUI.foregroundColor = Palette.text
        return line
    }

    private var time: String {
        // Start~end tells apart two meetings of the same morning, which get the same default title.
        let app = AppLanguage.current
        if let match {
            let places = tr(match.count == 1 ? "1 match" : "\(match.count) matches", "\(match.count)곳")
            return "\(dated ? app.day(recording.startedAt) : app.time(recording.startedAt)) · \(places)"
        }
        guard let end = recording.end else {
            return app.timeRange(recording.startedAt, nil)
        }
        let when = dated ? "\(app.day(recording.startedAt)) \(app.time(recording.startedAt))" : app.timeRange(recording.startedAt, end)
        return "\(when) · \(app.length(recording.duration))"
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
        .buttonStyle(RowPressStyle(radius: radius))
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
                .transition(.identity)
        } else {
            RoundedRectangle(cornerRadius: radius).fill(hovering ? Palette.rowHover : .clear)
        }
    }
}

struct SearchField: View {
    @Binding var text: String
    let prompt: String
    /// Return in the field.
    var submit: (() -> Void)?
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").textRole(.small).foregroundStyle(Palette.secondary)
                .accessibilityHidden(true)
            TextField(hint: prompt, text: $text).textFieldStyle(.plain).textRole(.secondary)
                .focused($focused)
                .onSubmit { submit?() }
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
