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
    /// Whether rows show where the search was found in them.
    private var showsMatches: Bool { !query.isEmpty && !search.isEmpty }
    /// The search the suggestions were put away for, by Return or a pick.
    @State private var settled: String?
    /// The transcript the list opened by itself as the search narrowed it: not a pick, so it leaves the
    /// suggestions open.
    @State private var followed: UUID?
    @Namespace private var selectionSpace
    @State private var viewport = ListViewport()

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
        .onChange(of: shown.map(\.id)) { old, new in
            if let next = rowAfterDeleting(navigation.transcript, from: old, to: new), library.recording(navigation.transcript ?? next) == nil {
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
        .task(id: Search(text: search, transcripts: library.recordings.count { $0.status == .done })) {
            let text = search.trimmingCharacters(in: .whitespaces)
            var found: [UUID: TextMatch] = [:]
            var heights: [UUID: CGFloat] = [:]
            if !text.isEmpty {
                try? await Task.sleep(for: .milliseconds(150))
                let matches = (try? await library.transcripts(saying: text)) ?? [:]
                found = matches
                let room = TranscriptRow.textRoom
                heights = await Task.detached { matches.mapValues { TranscriptRow.height(showing: $0, in: room) } }.value
            }
            if !Task.isCancelled {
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
            }
            searchAndFilter(shown)
            if shown.isEmpty, !library.recordings.isEmpty {
                // Said where the list is, under the search that emptied it. Gone at once, like the count: the
                // rows are back in that same frame, and while it faded it said this over them.
                Text(tr("No matching transcripts", "조건에 맞는 회의록이 없어요"))
                    .textRole(.secondary)
                    .foregroundStyle(Palette.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .transition(Motion.revealIn)
            }
            // Narrowed to some days, it goes day by day; otherwise the last days, then months.
            let groups = TranscriptGroup.groups(shown, byDay: navigation.filter.days != nil)
            ScrollViewReader { scroll in
                ScrollView {
                    Highlight(selected) { lit in
                        rows(groups, lit: lit, shown: shown)
                    }
                }
                .onScrollGeometryChange(for: CGRect.self, of: \.visibleRect) { _, rect in
                    viewport.visible = rect
                }
                // An upload is listed under the day it was recorded, which may be far down.
                .onChange(of: selected, initial: true) { _, id in
                    if let id {
                        reveal(id, in: groups, with: scroll)
                    }
                }
            }
        }
    }

    /// Scrolls a picked row into view when it isn't: one above, or under the heading that stays at the
    /// top, stops just below that heading; one below stops at the bottom.
    private func reveal(_ id: Recording.ID, in groups: [TranscriptGroup], with scroll: ScrollViewProxy) {
        let key = TranscriptRowKey(recording: id, dated: groups.first { $0.recordings.contains { $0.id == id } }?.rowsShowDate ?? false)
        let visible = viewport.visible
        guard let (top, height) = place(of: id, in: groups), visible.height - height > TranscriptRow.headingHeight else {
            scroll.scrollTo(key)
            return
        }
        if top < visible.minY + TranscriptRow.headingHeight {
            scroll.scrollTo(key, anchor: UnitPoint(x: 0, y: TranscriptRow.headingHeight / (visible.height - height)))
        } else if top + height > visible.maxY {
            scroll.scrollTo(key)
        }
    }

    /// Where a row starts in the list, and how tall it is.
    private func place(of id: Recording.ID, in groups: [TranscriptGroup]) -> (top: CGFloat, height: CGFloat)? {
        var top: CGFloat = 0
        for group in groups {
            top += TranscriptRow.headingHeight
            for recording in group.recordings {
                let tall = height(of: recording)
                if recording.id == id {
                    return (top, tall)
                }
                top += tall
            }
        }
        return nil
    }

    private func height(of recording: Recording) -> CGFloat {
        (showsMatches ? navigation.sayingHeights[recording.id] : nil) ?? TranscriptRow.height
    }

    /// A group's heading over its rows, `rowsHeight` of them; an earlier month's says how many it holds.
    private func heading(_ group: TranscriptGroup, rowsHeight: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(group.title(.current)).textRole(.secondary, emphasized: true)
            Spacer()
            if group.showsCount {
                Text(tr("\(group.recordings.count)", "\(group.recordings.count)개"))
                    .textRole(.small)
                    .monospacedDigit()
                    .foregroundStyle(Palette.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
        .frame(height: TranscriptRow.headingHeight, alignment: .bottom)
        // Stuck at the top, it covers what scrolls under it. In its own place it is clear: a covered
        // heading cut the highlight in two as it slid from one day's row to the next's.
        .background {
            Palette.background.visualEffect { cover, place in
                cover.opacity(place.frame(in: .scrollView).minY < 0.5 ? 1 : 0)
            }
        }
        // Stays at the top while its rows scroll under it, until the last of them pushes it out.
        .visualEffect { heading, place in
            heading.offset(y: min(max(0, -place.frame(in: .scrollView).minY), rowsHeight))
        }
        .zIndex(1)
    }

    /// Says where transcripts come from.
    private var emptyState: some View {
        VStack(spacing: 8) {
            Text(tr("No transcripts yet", "아직 회의록이 없어요"))
                .textRole(.section)
            Text(tr("Record from the menu bar, or upload a file. Transcripts show up here.",
                    "메뉴 막대에서 녹음하거나 파일을 업로드하면 여기에 회의록이 표시돼요."))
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
    private var filtered: [Recording] {
        let now = search.trimmingCharacters(in: .whitespaces)
        let typed = now.isEmpty ? now : query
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

    private func rows(_ groups: [TranscriptGroup], lit: UUID?, shown: [Recording]) -> some View {
        let lines = RowLines(groups, lit: lit)
        // A group's heading stays at the top while its rows scroll under it, so a row deep
        // in a month still has the month over it.
        //
        // Every group is given its full height, and only its rows in sight are made. One lazy stack around
        // them all guessed how long the list is from the rows it had made: the guess changed on the way
        // down, and the scroll bar jumped.
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(groups) { group in
                let rowsHeight = group.recordings.reduce(0) { $0 + height(of: $1) }
                VStack(alignment: .leading, spacing: 0) {
                    heading(group, rowsHeight: rowsHeight)
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(group.recordings) { recording in
                            TranscriptRow(recording: recording, selected: recording.id == lit,
                                          ruled: lines.ruled(recording.id),
                                          match: showsMatches ? said[recording.id] : nil,
                                          tall: height(of: recording)) {
                                navigation.transcript = recording.id
                            }
                            // Rows that leave go at once and new ones fade in, so old and new
                            // never sit on top of each other while the list changes.
                            .transition(Motion.rowArrival)
                            // The list keeps a row as it was when it moves under a day's heading, date
                            // and all, unless it is told it is another row.
                            .id(TranscriptRowKey(recording: recording.id, dated: group.rowsShowDate))
                        }
                    }
                    .frame(height: rowsHeight, alignment: .top)
                    .environment(\.rowsShowDate, group.rowsShowDate)
                }
                // A group comes and goes as its rows do.
                .transition(Motion.rowArrival)
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 12)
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

    /// Searched again when the text changes or another recording is transcribed.
    private struct Search: Equatable {
        var text: String
        var transcripts: Int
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

private struct TranscriptRowKey: Hashable {
    let recording: Recording.ID
    let dated: Bool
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
            return waitReason == .onReturn ? tr("Transcribes when you return", "다시 열면 변환") : tr("Not transcribed", "변환 안 됨")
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
