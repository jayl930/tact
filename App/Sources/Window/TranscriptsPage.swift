import DesignSystem
import SwiftUI
import TactCore
import TactEngineKit

struct TranscriptsPage: View {
    @Environment(Library.self) private var library
    @Environment(Navigation.self) private var navigation
    /// Kept by Navigation, so the list is still searched when you come back to it.
    private var search: String {
        get { navigation.transcriptSearch }
        nonmutating set { navigation.transcriptSearch = newValue }
    }
    /// What the list is searched for: `search` after a short pause in typing. Kept by Navigation.
    private var query: String {
        get { navigation.transcriptQuery }
        nonmutating set { navigation.transcriptQuery = newValue }
    }
    /// The transcripts with `query` in their text, and where. Looking through every transcript's text
    /// takes a moment, so it happens once per search, off the main thread.
    private var said: [UUID: TextMatch] {
        get { navigation.transcriptsSaying }
        nonmutating set { navigation.transcriptsSaying = newValue }
    }
    /// The open note, which a change made to it doesn't take out of the list.
    @State private var listed: ListedNote?
    /// The open note while only the line it was found by is left: its text says the search no more.
    @State private var reworded: UUID?
    /// Whether rows show where the search was found in them.
    private var showsMatches: Bool { !query.isEmpty && !search.isEmpty }
    /// The search the suggestions were put away for, by Return or a pick.
    @State private var settled: String?
    /// The transcript the list opened by itself as the search narrowed it: not a pick, so it leaves the
    /// suggestions open.
    @State private var followed: UUID?
    @Namespace private var selectionSpace
    @State private var viewport = ListViewport()
    @State private var position = ScrollPosition()
    /// The picked row was brought into sight when the page opened.
    @State private var revealed = false

    var body: some View {
        let shown = filtered
        // The picked transcript, or the first one when nothing (or something not listed) is picked.
        let selected = (shown.first { $0.id == navigation.transcript } ?? shown.first)?.id
        ListDetail {
            list(shown, selected: selected)
        } detail: {
            detail(selected)
        }
        .floatingMenu(width: Metrics.list - Metrics.listInset * 2, close: closeFilter) { height in
            FilterPanel(height: height)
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
        .onChange(of: shown.map(\.id), initial: true) { old, new in
            navigation.listedTranscripts = new
            if let next = rowAfterDeleting(navigation.transcript, from: old, to: new), library.row(navigation.transcript ?? next) == nil {
                navigation.transcript = next
            }
        }
        .onChange(of: selected, initial: true) {
            // What is shown becomes the pick: a search that lands on a transcript keeps it once the search
            // is cleared, instead of going back to what was picked before. A new recording above it
            // doesn't change `selected`, so the one shown stays open.
            if let selected, navigation.transcript != selected {
                followed = selected
                navigation.transcript = selected
            }
        }
        // Not as its rows change: the open note stays what it was when it was listed.
        .onChange(of: ListedNote(selected, under: narrowing), initial: true) { _, now in listed = now }
        .task(id: wanted) {
            let text = search.trimmingCharacters(in: .whitespaces)
            var found: [UUID: TextMatch] = [:]
            var reworded: UUID?
            var heights: [UUID: CGFloat] = [:]
            if !text.isEmpty {
                // At once: it reads beside everything else, and the next letter stops it.
                found = (try? await library.transcripts(saying: text)) ?? [:]
                // The same search again, since a text changed: with a word corrected in it, the open note still
                // shows the line it was found by.
                if text == query, let open = navigation.transcript, found[open] == nil, let line = said[open] {
                    found[open] = line
                    reworded = open
                }
                let room = TranscriptRow.textRoom
                heights = await Task.detached { [found] in
                    found.mapValues { TranscriptRow.height(showing: $0, in: room) }
                }.value
            }
            guard !Task.isCancelled else {
                return
            }
            self.reworded = reworded
            // Told the same again, the list would be drawn again for nothing.
            if query != text || said != found || navigation.sayingHeights != heights {
                query = text
                said = found
                navigation.sayingHeights = heights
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
                // Starting or emptying a search shows or hides the count line: animated, so the list under
                // it moves down with it instead of in one frame.
                SearchField(text: Binding { search } set: { typed in
                    if typed.isEmpty != search.isEmpty {
                        withAnimation(Motion.expand) { search = typed }
                    } else {
                        search = typed
                    }
                }, prompt: tr("Search", "검색")) {
                    settled = search
                }
                if !library.recordings.isEmpty {
                    ActionButton(tr("Filter", "필터"), systemImage: "line.3.horizontal.decrease", kind: .quiet, iconOnly: true) {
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
                    // Never half see-through: the day headings and rows under it showed through its text
                    // while it faded. It opens from 98 % at full strength and goes at once.
                    .transition(Motion.dropdown)
                }
            }
            .animation(Motion.menuIn, value: suggesting)
            // Over the chips and the count below it, which the suggestions hang over.
            .zIndex(1)
            // Both go at once when the last filter or the search is cleared: the list under them moves
            // up in that same frame, and while they faded its heading and first row slid under them.
            if !navigation.filter.isEmpty {
                filterChips
                    .transition(Motion.revealIn)
            }
            if !typed.isEmpty || !navigation.filter.isEmpty {
                Text(count(shown, searching: !query.isEmpty))
                    .textRole(.small)
                    .monospacedDigit()
                    .foregroundStyle(Palette.secondary)
                    .transition(Motion.revealIn)
            }
        }
        .animation(Motion.expand, value: navigation.filter.isEmpty)
        // Opening a transcript puts the suggestions away, as Return does.
        .onChange(of: navigation.transcript) { _, now in
            if now != followed {
                settled = search
            }
        }
        // Coming back to the page, a search kept from before is not being typed: no suggestions.
        .onAppear { settled = search }
        .padding(.horizontal, Metrics.listInset)
        .padding(.bottom, Space.small)
        // Over the list, which the suggestions hang over.
        .zIndex(1)
    }

    /// "기록 5개", and where the search was found: "기록 5개 · 10곳"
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
            }
            searchAndFilter(shown)
            if shown.isEmpty, !library.recordings.isEmpty {
                // Said where the list is, under the search that emptied it. Gone at once, like the count: the
                // rows are back in that same frame, and while it faded it said this over them.
                Text(tr("No matching notes", "조건에 맞는 기록이 없어요"))
                    .textRole(.secondary)
                    .foregroundStyle(Palette.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .transition(Motion.revealIn)
            }
            // Narrowed to some days, it goes day by day; otherwise the last days, then months.
            let layout = TranscriptLayout(TranscriptGroup.groups(shown, byDay: navigation.filter.days != nil),
                                          tall: showsMatches ? navigation.sayingHeights : [:])
            ScrollView {
                Highlight(selected) { lit in
                    rows(layout, lit: lit, shown: shown)
                }
            }
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGRect.self, of: \.visibleRect) { _, rect in
                viewport.visible = rect
                // Its size is known now: the picked row can be shown.
                if !revealed {
                    reveal(selected, in: layout)
                }
            }
            // An upload is listed under the day it was recorded, which may be far down.
            .onChange(of: selected) { _, id in reveal(id, in: layout) }
        }
    }

    /// Scrolls a picked row into view when it isn't.
    private func reveal(_ id: Recording.ID?, in layout: TranscriptLayout) {
        let visible = viewport.visible
        guard visible.height > 0 else {
            return
        }
        revealed = true
        if let id, let (row, group) = layout.place(of: id),
           let place = layout.heights.reveal(row, in: group, from: visible.minY, visible: visible.height) {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                position.scrollTo(y: place)
                // The rows there are made in the same update, not once the list has moved.
                viewport.visible.origin.y = place
            }
        }
    }

    /// Says where transcripts come from.
    private var emptyState: some View {
        VStack(spacing: 8) {
            Text(tr("No notes yet", "아직 기록이 없어요"))
                .textRole(.section)
            Text(tr("Record from the menu bar or upload a file to see your notes here.",
                    "메뉴 막대에서 녹음하거나 파일을 업로드하면 여기에 기록이 쌓여요."))
                .textRole(.secondary)
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The list follows the search once its text search has answered: until then it stays as it was,
    /// so typing never flashes an empty list or "no matching transcripts" for a moment. Emptying the
    /// search shows everything at once.
    ///
    /// The open note stays in it when a change to the note itself makes it fit no more.
    private var filtered: [Recording] {
        let narrowing = self.narrowing
        let typed = narrowing.query
        let staying = listed?.staying(open: navigation.transcript, under: narrowing)
        let people = Set(library.people.filter { $0.name.localizedCaseInsensitiveContains(typed) }.map(\.id))
        return library.recordings.filter { recording in
            guard recording.id != staying else {
                return true
            }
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
            return said[recording.id] != nil && recording.id != reworded
        }
    }

    private var narrowing: ListNarrowing { ListNarrowing(filter: navigation.filter, typed: search, query: query) }

    private func rows(_ layout: TranscriptLayout, lit: UUID?, shown: [Recording]) -> some View {
        TranscriptRows(layout: layout, viewport: viewport, lit: lit, matches: showsMatches ? said : [:]) {
            if $0 == navigation.transcript {
                navigation.send(.showNote)
            }
            navigation.transcript = $0
        }
        .padding(.horizontal, 8)
        .selectionHost(selectionSpace)
        .rowRules()
        // A new filter or search swaps the list at once. Animated, the rows that stay slid over the ones
        // fading in, text on text. A row added or deleted on its own still animates in place.
        .transaction(value: Narrowing(filter: navigation.filter, query: search.isEmpty ? "" : query)) {
            $0.animation = nil
        }
        .animation(Motion.row, value: shown.map(\.id))
    }

    /// What the list is narrowed by; a change of it shows a new list.
    private struct Narrowing: Hashable {
        var filter: TranscriptFilter
        var query: String
    }

    /// Searched again when what is typed changes or a transcript's text does.
    private struct Search: Equatable {
        var text: String
        var textChanges: Int
    }

    /// With nothing typed there is nothing to look for in a text that changed.
    private var wanted: Search {
        let isBlank = search.trimmingCharacters(in: .whitespaces).isEmpty
        return Search(text: search, textChanges: isBlank ? 0 : library.textChanges)
    }

    // MARK: Filters

    private func closeFilter() {
        navigation.choosingFilter = false
    }

    private var filterChips: some View {
        FlowLayout(spacing: 5) {
            if let days = navigation.filter.days {
                FilterChip(kind: tr("Date", "기간"), name: AppLanguage.current.days(days)) { navigation.filter.days = nil }
                .transition(Motion.chipArrival)
            }
            ForEach(navigation.filter.personIDs.compactMap(library.person)) { person in
                FilterChip(kind: tr("Person", "사람"), name: person.name) {
                    navigation.filter.personIDs.removeAll { $0 == person.id }
                }
                .transition(Motion.chipArrival)
            }
            if let folder = library.folders.first(where: { $0.id == navigation.filter.folderID }) {
                FilterChip(kind: tr("Folder", "폴더"), name: folder.name) { navigation.filter.folderID = nil }
                .transition(Motion.chipArrival)
            }
            if let meeting = library.meetings.first(where: { $0.id == navigation.filter.meetingID }) {
                FilterChip(kind: tr("Meeting", "회의"), name: meeting.name) { navigation.filter.meetingID = nil }
                .transition(Motion.chipArrival)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Only the new chip moves, by its own transition: the count and the list jump to their places, and
        // a chip still sliding up a line when another was removed sat on the count.
    }
}

struct FilterChip: View {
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

extension Recording {
    /// What is going on with it, or nil once it is simply done.
    @MainActor
    func statusText(_ queue: ProcessingQueue, paused: Bool = false) -> String? {
        switch status {
        // Only one recording runs at a time, so the recorder's pause is this one's.
        case .recording: return paused ? tr("Paused", "일시정지") : tr("Recording", "녹음 중")
        // One with a time set that was never tried waits for the user to say what it was.
        case .queued: return nextAttemptAt == nil || attempts == 0 ? tr("Waiting", "대기 중") : tr("Trying again soon", "곧 다시 시도해요")
        case .waiting:
            return waitReason == .onReturn ? tr("Transcribes on return", "복귀 후 변환") : tr("Not transcribed", "변환 안 됨")
        case .processing:
            let progress = queue.current.flatMap { $0.recordingID == id ? $0.progress : nil }
            return "\(EngineProgress.Stage.transcribing.title) \(Int((progress?.fraction ?? 0) * 100))%"
        case .failed: return tr("Failed", "실패")
        case .done:
            guard lastError != nil else {
                return nil
            }
            return fileNotSaved ? tr("File not saved", "파일 저장 안 됨") : tr("Re-transcription failed", "재변환에 실패했어요")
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
