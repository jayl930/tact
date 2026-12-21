import DesignSystem
import SwiftUI
import TactCore

/// Recurring meetings. Their order here is the order in the popover.
struct MeetingsPage: View {
    /// A row and the 2 pt between rows.
    private static let rowHeight: CGFloat = Metrics.twoLineRow + 2

    @Environment(Library.self) private var library
    @Environment(Navigation.self) private var navigation
    /// Just added, so the list scrolls to it.
    @State private var added: UUID?
    /// A new meeting is being named at the top of the list.
    @State private var drafting = false
    @State private var drag: RowDrag?
    @Namespace private var selectionSpace

    // Kept by Navigation, so the page is the way it was left when you come back to it.
    private var selection: UUID? {
        get { navigation.meetingList.selection }
        nonmutating set { navigation.meetingList.selection = newValue }
    }

    private var search: String {
        get { navigation.meetingList.search }
        nonmutating set { navigation.meetingList.search = newValue }
    }

    var body: some View {
        content
            .onRequest([.previous, .next, .new]) { command in
                if command == .new {
                    addMeeting()
                } else {
                    selection = rowBeside(selected, in: shown.map(\.id), command)
                }
            }
            // Sent here from the popover, to show one meeting.
            .onChange(of: navigation.meeting, initial: true) { _, id in
                if let id {
                    search = ""
                    selection = id
                    navigation.meeting = nil
                }
            }
    }

    @ViewBuilder private var content: some View {
        if library.meetings.isEmpty, !drafting {
            // Nothing to list: the + in the header and one note across the whole page.
            VStack(spacing: 0) {
                HeaderBand(inset: Metrics.listInset) {
                    PageTitle(Page.meetings.title)
                    Spacer(minLength: Space.small)
                    addButton
                }
                EmptyState(title: tr("No meetings yet", "아직 회의가 없어요"),
                           note: tr("Save a meeting you have often, with its people and recording settings.",
                                    "자주 하는 회의를 참석자, 녹음 설정과 함께 저장해 두세요."))
            }
        } else {
            ListDetail {
                list
            } detail: {
                if let meeting = library.meetings.first(where: { $0.id == selected }) {
                    MeetingEditor(meeting: meeting)
                        .id(meeting.id)
                }
            }
            // A deleted meeting's place goes to the one below it.
            .onChange(of: library.meetings.map(\.id)) { old, new in
                selection = rowAfterDeleting(selection, from: old, to: new) ?? selection
            }
        }
    }

    private var addButton: some View {
        ActionButton(tr("New meeting", "새 회의"), systemImage: "plus", kind: .quiet, iconOnly: true) { addMeeting() }
    }

    private var query: String { search.trimmingCharacters(in: .whitespaces) }

    private var shown: [Meeting] {
        library.meetings.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
    }

    private var selected: UUID? {
        (shown.first { $0.id == selection } ?? shown.first)?.id
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            HeaderBand(inset: Metrics.listInset) {
                PageTitle(Page.meetings.title)
                Spacer(minLength: Space.small)
                addButton
            }
            SearchField(text: Binding { search } set: { search = $0 }, prompt: tr("Search", "검색"))
                .padding(.horizontal, Metrics.listInset)
                .padding(.bottom, Space.small)
            ScrollViewReader { scroll in
                ScrollView {
                    Highlight(selected) { lit in
                        rows(lit: lit)
                            .selectionHost(selectionSpace)
                            .animation(Motion.row, value: shown.map(\.id))
                    }
                }
                // A new meeting is added at the end, which may be out of sight.
                .onChange(of: added) { _, id in
                    if let id {
                        withAnimation(Motion.row) { scroll.scrollTo(id) }
                    }
                }
                .onChange(of: drafting) { _, now in
                    if now {
                        withAnimation(Motion.row) { scroll.scrollTo(Self.draftID) }
                    }
                }
                // Back on the page, the picked meeting is in sight again.
                .onAppear {
                    if let selected {
                        scroll.scrollTo(selected)
                    }
                }
            }
        }
    }

    /// The order here is the popover's, so rows can be dragged; not while a search hides some of them.
    private func rows(lit: UUID?) -> some View {
        VStack(spacing: 2) {
            if query.isEmpty {
                ForEach(Array(library.meetings.enumerated()), id: \.element.id) { index, meeting in
                    row(meeting, movable: true, lit: lit)
                        .offset(y: offset(of: index))
                        .zIndex(drag?.from == index ? 1 : meeting.id == lit ? -1 : 0)
                        .animation(drag == nil || drag?.from == index ? nil : .easeOut(duration: 0.15), value: drag?.to)
                        // Ahead of the row's own click, which would hold the drag back until release.
                        .highPriorityGesture(dragging(index))
                        .accessibilityAction(named: tr("Move up", "위로 이동")) { move(index, to: index - 1) }
                        .accessibilityAction(named: tr("Move down", "아래로 이동")) { move(index, to: index + 1) }
                }
            } else if shown.isEmpty {
                Text(tr("No match", "결과 없음"))
                    .textRole(.secondary)
                    .foregroundStyle(Palette.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            } else {
                ForEach(shown) { row($0, movable: false, lit: lit) }
            }
            // Where the new meeting will be once it has a name: at the end, as the popover lists it.
            if drafting {
                draft.id(Self.draftID)
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
    }

    private func row(_ meeting: Meeting, movable: Bool, lit: UUID?) -> some View {
        // While a new one is named, it is the only row that stands out.
        let on = meeting.id == lit && !drafting
        return HoverRow(radius: Radius.row, selected: on) {
            selection = meeting.id
            added = nil
        } content: {
            MeetingRow(meeting: meeting, subtitle: subtitle(meeting), picked: on, movable: movable, dragging: drag != nil)
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// "In person · Korean · 5 people". The folder is in the detail.
    private func subtitle(_ meeting: Meeting) -> String {
        let count = library.attendees(of: meeting).count
        return [meeting.mode.title(.current), Languages.shown(Languages.offered(meeting.language)),
                count > 0 ? AppLanguage.people(count) : nil]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    /// A new meeting is only made once it has a name: until then it is a row with a name field.
    private func addMeeting() {
        search = ""
        withAnimation(Motion.row) { drafting = true }
    }

    private var draft: some View {
        DraftRow(prompt: tr("Meeting name", "회의 이름"), inset: 2, spacing: 8) { name in
            let meeting = Meeting(
                name: name,
                colorIndex: library.meetings.count % Person.colorCount,
                mode: .inPerson,
                language: Languages.supported[0],
                folderID: library.folders.first?.id,
                position: (library.meetings.map(\.position).max() ?? -1) + 1
            )
            try? library.save(meeting)
            withAnimation(Motion.row) { drafting = false }
            selection = meeting.id
            added = meeting.id
        } problem: { name in
            library.meeting(named: name) == nil ? nil : Self.nameTaken
        } cancel: {
            withAnimation(Motion.row) { drafting = false }
        } leading: {
            Grip().opacity(0)
        }
    }

    private static let draftID = "draft"

    static var nameTaken: String { tr("A meeting already has this name.", "이미 있는 회의 이름이에요.") }

    // MARK: Reordering

    /// The dragged row follows the pointer; the ones it passes make room.
    private func offset(of index: Int) -> CGFloat {
        guard let drag else {
            return 0
        }
        if index == drag.from {
            return drag.distance
        }
        if drag.from < index, index <= drag.to {
            return -Self.rowHeight
        }
        if drag.to <= index, index < drag.from {
            return Self.rowHeight
        }
        return 0
    }

    private func dragging(_ index: Int) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { value in
                let (first, last) = (-CGFloat(index), CGFloat(library.meetings.count - 1 - index))
                let rows = min(max(value.translation.height / Self.rowHeight, first), last)
                drag = RowDrag(from: index, distance: rows * Self.rowHeight, to: index + Int(rows.rounded()))
            }
            .onEnded { _ in
                withAnimation(.easeOut(duration: 0.15)) {
                    if let drag {
                        move(drag.from, to: drag.to)
                    }
                    drag = nil
                }
            }
    }

    private func move(_ from: Int, to: Int) {
        guard from != to, library.meetings.indices.contains(from), library.meetings.indices.contains(to) else {
            return
        }
        // Without a pick the first one is open, and that should not change with the order.
        selection = selected
        var ids = library.meetings.map(\.id)
        ids.insert(ids.remove(at: from), at: to)
        try? library.reorderMeetings(ids)
    }
}

/// The row being dragged: where it started, how far it has moved, and where it would land.
private struct RowDrag {
    var from: Int
    var distance: CGFloat
    var to: Int
}

/// A meeting in the list: its name and subtitle. The grip shows under the pointer only, and
/// keeps its place so the name does not move.
private struct MeetingRow: View {
    let meeting: Meeting
    let subtitle: String
    let picked: Bool
    let movable: Bool
    let dragging: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Grip().opacity(movable && (hovering || dragging) ? 1 : 0)
            VStack(alignment: .leading, spacing: 3) {
                RowName(meeting.name, picked: picked).lineLimit(1)
                Text(subtitle).textRole(.small).foregroundStyle(Palette.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 2)
        .padding(.trailing, 8)
        .frame(height: Metrics.twoLineRow)
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
    }
}

/// Six dots: this row can be dragged.
private struct Grip: View {
    var body: some View {
        HStack(spacing: 1.6) {
            ForEach(0..<2, id: \.self) { _ in
                VStack(spacing: 1.6) {
                    ForEach(0..<3, id: \.self) { _ in
                        Circle().frame(width: 2.4, height: 2.4)
                    }
                }
            }
        }
        .foregroundStyle(Palette.off)
        .accessibilityHidden(true)
    }
}

struct MeetingEditor: View {
    @Environment(Library.self) private var library
    @Environment(Deletions.self) private var deletions
    @Environment(Navigation.self) private var navigation
    @Environment(ProcessingQueue.self) private var queue
    let meeting: Meeting
    @State private var renaming = false
    @State private var confirmingDelete = false
    @State private var nameTaken = false
    /// The grid of people to add is open.
    @State private var adding = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HeaderBand(grows: true) {
                header
            }
            if nameTaken {
                Text(MeetingsPage.nameTaken)
                    .textRole(.secondary)
                    .foregroundStyle(Palette.warning)
                    .padding(.leading, Metrics.inset)
                    .padding(.bottom, Space.medium)
                    .transition(Motion.reveal)
            }
            if confirmingDelete {
                InlineConfirm(question: deleteQuestion, cancel: { confirmingDelete = false }, confirm: {
                    deletions.delete(meeting)
                })
                .padding(.horizontal, Metrics.inset)
                .padding(.bottom, Space.medium)
                .transition(Motion.reveal)
            }
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    people
                    settings
                    MeetingSummarySection(meeting: meeting)
                }
                .padding(.horizontal, Metrics.inset)
                .padding(.bottom, Space.large)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .animation(Motion.row, value: confirmingDelete)
        .animation(Motion.row, value: nameTaken)
        .onRequest([.rename, .delete]) { command in
            if command == .rename {
                renaming = true
            } else {
                confirmingDelete = true
            }
        }
        .onChange(of: renaming) { _, now in
            // A refused name keeps the field open; its note goes when the field does.
            nameTaken = false
            if now {
                confirmingDelete = false
            }
        }
    }

    private var transcriptCount: Int {
        library.recordings.filter { $0.meetingID == meeting.id }.count
    }

    private var deleteQuestion: String {
        let count = transcriptCount
        guard count > 0 else {
            return tr("Delete this meeting?", "이 회의를 삭제할까요?")
        }
        return tr(count == 1 ? "Delete this meeting? Its transcript stays." : "Delete this meeting? Its \(count) transcripts stay.",
                  "이 회의를 삭제할까요? 회의록 \(count)개는 그대로 남아요.")
    }

    /// The name, and the buttons beside it, which shrink to icons before the name is cut.
    private var header: some View {
        HStack(spacing: 6) {
            EditableTitle(name: meeting.name, size: TextRole.title.size, editing: $renaming, lines: 3, refuses: { name in
                nameTaken = library.meeting(named: name).map { $0.id != meeting.id } ?? false
                return nameTaken
            }, edited: { nameTaken = false }, save: { name in
                change { $0.name = name }
            })
            .layoutPriority(1)
            .opacity(confirmingDelete ? 0.5 : 1)
            if !renaming {
                Spacer(minLength: 8)
                ViewThatFits(in: .horizontal) {
                    buttons(compact: false)
                    buttons(compact: true)
                    buttons(compact: true, countOnly: true)
                }
                .opacity(confirmingDelete ? 0.5 : 1)
                .fadesIn()
            }
        }
        .frame(minHeight: 28)
    }

    /// The transcripts link, Change name and Delete. `compact` keeps only the icons of the last two,
    /// for a narrow window; `countOnly` shortens the link to an icon and the number, so a long name
    /// still shows whole.
    private func buttons(compact: Bool, countOnly: Bool = false) -> some View {
        Group {
            HStack(spacing: 6) {
                let count = transcriptCount
                if count > 0 {
                    ActionButton(countOnly ? "\(count)" : AppLanguage.transcripts(count),
                                 systemImage: countOnly ? "doc.text" : nil, kind: .quiet) {
                        navigation.filter = TranscriptFilter(meetingID: meeting.id)
                        navigation.page = .transcripts
                    }
                    .help(countOnly ? AppLanguage.transcripts(count) : "")
                }
                ActionButton(tr("Change name", "이름 변경"), systemImage: "pencil", iconOnly: compact) { renaming = true }
                ActionButton(tr("Delete", "삭제"), systemImage: "trash", kind: .danger, iconOnly: compact) {
                    confirmingDelete = true
                }
            }
        }
        .fixedSize()
    }

    private func change(_ edit: (inout Meeting) -> Void) {
        var meeting = meeting
        edit(&meeting)
        try? library.update(meeting)
    }

    // MARK: People

    private var people: some View {
        let attendees = library.attendees(of: meeting)
        let ids = attendees.map(\.id)
        return DetailSection(title: tr("Attendees", "참석자"), rule: false) {
            // The picker shows who is picked itself; a row growing above it would push it down
            // under the pointer.
            if !attendees.isEmpty, !adding {
                FlowLayout(spacing: 4) {
                    ForEach(attendees) { person in
                        AttendeeCell(person: person) { set(ids.filter { $0 != person.id }) }
                    }
                }
                .animation(Motion.row, value: ids)
                .transition(.asymmetric(insertion: .opacity, removal: .identity))
            }
            if adding {
                // The popover's People | Groups grid: one way to pick people everywhere.
                // As wide as the rows above it: a narrow box left the right half of the page empty.
                PeoplePicker(ids: Binding(get: { ids }, set: { set($0) })) { showPicker(false) }
                    .frame(maxWidth: .infinity)
                    // Esc closes it when its search field doesn't have the focus too.
                    .onEscape(adding) { showPicker(false) }
                    // Gone at once on Done: fading out, it would sit over the rows moving up under it.
                    .transition(.asymmetric(insertion: Motion.reveal, removal: .identity))
            }
            if let limit = AttendeeHint.limit(ids.count), !adding {
                Text(limit)
                    .textRole(.small)
                    .foregroundStyle(ids.count > AttendeeLimit.comfortable ? Palette.text : Palette.secondary)
            }
        } accessory: {
            // Stays in its place while the picker is open, so the header doesn't lose its button.
            if adding {
                ActionButton(tr("Close", "닫기"), kind: .quiet) { showPicker(false) }
            } else {
                ActionButton(tr("Add", "추가"), systemImage: "plus") { showPicker(true) }
                    .accessibilityLabel(tr("Add attendees", "참석자 추가"))
            }
        }
        .animation(Motion.row, value: adding)
    }

    private func set(_ ids: [UUID]) {
        change { $0.attendeeIDs = ids }
    }

    /// In one animation for the whole page, so the sections below move with the picker's height instead
    /// of jumping to their new place.
    private func showPicker(_ shown: Bool) {
        withAnimation(Motion.row) { adding = shown }
    }

    // MARK: Recording settings

    /// What picking this meeting in the popover sets. Values open a menu, like Settings, so they are
    /// not mistaken for the popover's tiles, which change on a click.
    private var settings: some View {
        DetailSection(title: tr("Recording settings", "녹음 설정")) {
            VStack(spacing: 0) {
                setting(tr("Mode", "방식"), first: true) {
                    PopUpValue(label: tr("Mode", "방식"), value: meeting.mode.title(.current)) {
                        ForEach(MeetingMode.allCases, id: \.self) { mode in
                            MenuRow(mode.title(.current), trailing: mode == meeting.mode ? "checkmark" : nil) { change { $0.mode = mode } }
                        }
                    }
                }
                setting(tr("Language", "언어")) {
                    PopUpValue(label: tr("Language", "언어"), value: Languages.shown(Languages.offered(meeting.language))) {
                        ForEach(Languages.supported, id: \.self) { code in
                            MenuRow(Languages.name(code), trailing: code == Languages.offered(meeting.language) ? "checkmark" : nil) {
                                change { $0.language = code }
                            }
                        }
                    }
                }
                setting(tr("Save to", "저장 위치")) {
                    PopUpValue(label: tr("Save to", "저장 위치"), value: library.folder(meeting.folderID)?.name ?? tr("Add folder", "폴더 추가")) {
                        ForEach(library.folders) { folder in
                            MenuRow(folder.name, trailing: folder.id == meeting.folderID ? "checkmark" : nil) { change { $0.folderID = folder.id } }
                        }
                        if library.folders.isEmpty {
                            MenuRow(tr("Add folder", "폴더 추가")) { FolderChooser.choose(for: queue) }
                        }
                    }
                }
                fileName
            }
        }
    }

    private func setting(_ title: String, first: Bool = false, @ViewBuilder value: @escaping () -> some View) -> some View {
        SettingRow(title: title, first: first, value: value)
    }

    /// The file name is one more setting: a row like the others, its pieces under it only when made by hand.
    private var fileName: some View {
        let template = Binding(
            get: { FileNameTemplate(stored: meeting.fileName) },
            set: { new in change { $0.fileName = new == .standard ? nil : new.stored } }
        )
        let example = FileNameRow.example(title: meeting.name, mode: meeting.mode, language: meeting.language,
                                          attendees: meeting.attendeeIDs)
        return FileNameRow(template: template, example: example, languageName: Languages.name(Languages.offered(meeting.language)))
            .overlay(alignment: .top) { Hairline() }
    }
}

/// Someone in a saved meeting: their avatar over their name. The avatar turns into an × under the pointer.
private struct AttendeeCell: View {
    let person: Person
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 4) {
            Button {
                if RemoveGuard.allows() {
                    remove()
                }
            } label: {
                Avatar(initial: person.initial, color: Palette.person(person.colorIndex), size: 28, ring: .clear)
                    .opacity(hovering ? 0 : 1)
                    .overlay {
                        if hovering {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .bold))
                                .frame(width: 28, height: 28)
                                .background(Palette.control, in: Circle())
                        }
                    }
                    .contentShape(Circle())
            }
            .buttonStyle(.pressable)
            .help(tr("Remove \(person.name)", "\(person.name) 제거"))
            .accessibilityLabel(tr("Remove \(person.name)", "\(person.name) 제거"))
            Text(person.name).textRole(.small).lineLimit(1).truncationMode(.tail)
        }
        .frame(width: 64)
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
    }
}
