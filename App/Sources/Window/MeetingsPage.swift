import DesignSystem
import SwiftUI
import TactCore

/// Recurring meetings. Their order here is the order in the popover.
struct MeetingsPage: View {
    /// A row and the 2 pt between rows.
    private static let rowHeight: CGFloat = Metrics.twoLineRow + 2

    @Environment(Library.self) private var library
    @State private var selection: UUID?
    /// Just added, so it opens with its name ready to type.
    @State private var added: UUID?
    @State private var drag: RowDrag?
    @Namespace private var selectionSpace

    var body: some View {
        ListDetail {
            list
        } detail: {
            if let meeting = library.meetings.first(where: { $0.id == selected }) {
                MeetingEditor(meeting: meeting, naming: added == meeting.id)
                    .id(meeting.id)
                    .transition(Motion.detailTransition)
            } else {
                EmptyState(title: tr("No meetings yet", "아직 회의가 없어요"),
                           note: tr("Save a meeting you have often, with its people and defaults.", "자주 하는 회의를 사람, 기본값과 함께 저장해 두세요.")) {
                    ActionButton(tr("New meeting", "새 회의"), kind: .primary) { addMeeting() }
                }
            }
        }
        .animation(Motion.detail, value: selected)
        // A deleted meeting's place goes to the one below it.
        .onChange(of: library.meetings.map(\.id)) { old, new in
            selection = rowAfterDeleting(selection, from: old, to: new) ?? selection
        }
    }

    private var selected: UUID? {
        (library.meetings.first { $0.id == selection } ?? library.meetings.first)?.id
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            HeaderBand(inset: Metrics.listInset) {
                PageTitle(Page.meetings.title)
                Spacer(minLength: Space.small)
                ActionButton(tr("New meeting", "새 회의"), systemImage: "plus", kind: .quiet, iconOnly: true) { addMeeting() }
            }
            if library.meetings.count > 1 {
                Text(tr("Drag to reorder. This is the order in the popover.", "끌어서 순서를 바꿀 수 있어요. 메뉴 막대에도 같은 순서로 보여요."))
                    .textRole(.small)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
            }
            ScrollViewReader { scroll in
                ScrollView {
                    rows
                        .environment(\.selectionSpace, selectionSpace)
                        .animation(Motion.selection, value: selected)
                        .animation(Motion.row, value: library.meetings.map(\.id))
                }
                // A new meeting is added at the end, which may be out of sight.
                .onChange(of: added) { _, id in
                    if let id {
                        withAnimation(Motion.row) { scroll.scrollTo(id) }
                    }
                }
            }
        }
    }

    private var rows: some View {
        VStack(spacing: 2) {
            ForEach(Array(library.meetings.enumerated()), id: \.element.id) { index, meeting in
                row(meeting)
                    .offset(y: offset(of: index))
                    .zIndex(drag?.from == index ? 1 : 0)
                    .animation(drag == nil || drag?.from == index ? nil : .easeOut(duration: 0.15), value: drag?.to)
                    // Ahead of the row's own click, which would hold the drag back until release.
                    .highPriorityGesture(dragging(index))
                    .accessibilityAction(named: tr("Move up", "위로 이동")) { move(index, to: index - 1) }
                    .accessibilityAction(named: tr("Move down", "아래로 이동")) { move(index, to: index + 1) }
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
    }

    private func row(_ meeting: Meeting) -> some View {
        let on = meeting.id == selected
        return HoverRow(radius: 8, selected: on) {
            selection = meeting.id
            added = nil
        } content: {
            HStack(spacing: 10) {
                Grip()
                RoundedRectangle(cornerRadius: 3).fill(Palette.person(meeting.colorIndex)).frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 3) {
                    Text(meeting.name).textRole(.section).lineLimit(1)
                    Text(subtitle(meeting)).textRole(.small).foregroundStyle(Palette.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                PeopleAvatars(
                    ids: library.attendees(of: meeting).map(\.id),
                    limit: 3,
                    size: 18,
                    ring: on ? Palette.tile : Palette.background
                )
            }
            .padding(.horizontal, 8)
            .frame(height: Self.rowHeight - 2)
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func subtitle(_ meeting: Meeting) -> String {
        [meeting.mode.title(.current), Languages.name(Languages.offered(meeting.language)), library.folder(meeting.folderID)?.name]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    /// A "New meeting" nobody renamed yet is opened again instead of a second one, like People.
    private func addMeeting() {
        let name = tr("New meeting", "새 회의")
        if let unnamed = library.meetings.first(where: { $0.name == name }) {
            selection = unnamed.id
            added = unnamed.id
            return
        }
        let meeting = Meeting(
            name: name,
            colorIndex: library.meetings.count % Person.colorCount,
            mode: .inPerson,
            language: Languages.supported[0],
            folderID: library.folders.first?.id,
            position: (library.meetings.map(\.position).max() ?? -1) + 1
        )
        try? library.save(meeting)
        selection = meeting.id
        added = meeting.id
    }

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
    @Environment(Navigation.self) private var navigation
    @Environment(ProcessingQueue.self) private var queue
    let meeting: Meeting
    @State private var renaming: Bool
    @State private var confirmingDelete = false
    @State private var saved = false
    /// The default whose menu is open.
    @State private var openTile: String?

    init(meeting: Meeting, naming: Bool) {
        self.meeting = meeting
        _renaming = State(initialValue: naming)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HeaderBand {
                if renaming {
                    header(compact: false)
                } else {
                    ViewThatFits(in: .horizontal) {
                        header(compact: false)
                        header(compact: true)
                    }
                }
            }
            if confirmingDelete {
                InlineConfirm(question: deleteQuestion, cancel: { confirmingDelete = false }, confirm: {
                    try? library.delete(meeting)
                })
                .frame(maxWidth: Metrics.content)
                .padding(.horizontal, Metrics.inset)
                .padding(.bottom, Space.medium)
                .transition(Motion.reveal)
            }
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    people
                    defaults
                    fileName
                }
                .frame(maxWidth: Metrics.content, alignment: .leading)
                .padding(.horizontal, Metrics.inset)
                .padding(.bottom, Space.large)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .animation(Motion.row, value: confirmingDelete)
        .onChange(of: renaming) { _, now in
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

    /// Color, name, the transcripts link, and Change name and Delete. `compact` keeps only the icons of
    /// the last two, for a narrow window.
    private func header(compact: Bool) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 4)
                .fill(Palette.person(meeting.colorIndex))
                .frame(width: 14, height: 14)
                .padding(.trailing, 4)
            EditableTitle(name: meeting.name, size: TextRole.title.size, editing: $renaming) { name in
                change { $0.name = name }
                saved = true
            }
            .fixedSize(horizontal: !compact && !renaming, vertical: false)
            .opacity(confirmingDelete ? 0.5 : 1)
            if !renaming {
                Spacer(minLength: 8)
                SavedInPlace(saved: $saved) {
                    HStack(spacing: 6) {
                        let count = transcriptCount
                        if count > 0 {
                            ActionButton(AppLanguage.transcripts(count), kind: .quiet) {
                                navigation.filter = TranscriptFilter(meetingID: meeting.id)
                                navigation.page = .transcripts
                            }
                        }
                        ActionButton(tr("Change name", "이름 변경"), systemImage: "pencil", iconOnly: compact) { renaming = true }
                        ActionButton(tr("Delete", "삭제"), systemImage: "trash", kind: .danger, iconOnly: compact) {
                            confirmingDelete = true
                        }
                    }
                }
                .fixedSize()
                .opacity(confirmingDelete ? 0.5 : 1)
                .fadesIn()
            }
        }
        .frame(minHeight: 28)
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
        return DetailSection(title: Page.people.title, rule: false) {
            FlowLayout(spacing: 6) {
                ForEach(attendees) { person in
                    AttendeeChip(person: person) { set(ids.filter { $0 != person.id }) }
                }
                AddMenu(title: tr("Add person or group", "사람 또는 그룹 추가")) {
                    ForEach(library.groups) { group in
                        let members = library.members(of: group).filter { !$0.isMe }.map(\.id)
                        MenuRow(group.name) { set(ids + members.filter { !ids.contains($0) }) }
                            .disabled(Set(members).isSubset(of: ids) || !AttendeeLimit.fits(members, with: ids))
                    }
                    if !library.groups.isEmpty {
                        MenuDivider()
                    }
                    if library.people.allSatisfy(\.isMe) {
                        MenuRow(tr("Add people first…", "사람 먼저 추가하기…")) { navigation.page = .people }
                    }
                    ForEach(library.people.filter { !$0.isMe && !ids.contains($0.id) }) { person in
                        MenuRow(person.name) { set(ids + [person.id]) }
                            .disabled(!AttendeeLimit.fits([person.id], with: ids))
                    }
                }
            }
            Text(AttendeeHint.limit(ids.count) ?? groupNote(attendees))
                .textRole(.small)
                .foregroundStyle(ids.count > AttendeeLimit.comfortable ? Palette.text : Palette.secondary)
        }
    }

    private func set(_ ids: [UUID]) {
        change { $0.attendeeIDs = ids }
    }

    /// "From group: Product team (4), plus 3 people"
    private func groupNote(_ attendees: [Person]) -> String {
        guard let (group, others) = library.group(in: attendees) else {
            return tr("You are always included.", "나는 항상 포함돼요.")
        }
        if others == 0 {
            return tr("From group: \(group.name)", "그룹: \(group.name)")
        }
        let members = attendees.count - others
        return tr("From group: \(group.name) (\(members)), plus \(AppLanguage.people(others))",
                  "그룹: \(group.name) (\(members)명) 외 \(others)명")
    }

    // MARK: Defaults

    private var defaults: some View {
        DetailSection(title: tr("Defaults", "기본값")) {
            HStack(spacing: 8) {
                tile(tr("Mode", "방식"), value: meeting.mode.title(.current)) {
                    ForEach(MeetingMode.allCases, id: \.self) { mode in
                        MenuRow(mode.title(.current), trailing: mode == meeting.mode ? "checkmark" : nil) { change { $0.mode = mode } }
                    }
                }
                tile(tr("Language", "언어"), value: Languages.name(Languages.offered(meeting.language))) {
                    ForEach(Languages.supported, id: \.self) { code in
                        MenuRow(Languages.name(code), trailing: code == Languages.offered(meeting.language) ? "checkmark" : nil) {
                            change { $0.language = code }
                        }
                    }
                }
                tile(tr("Save to", "저장 위치"), value: library.folder(meeting.folderID)?.name ?? tr("Add folder", "폴더 추가")) {
                    ForEach(library.folders) { folder in
                        MenuRow(folder.name, trailing: folder.id == meeting.folderID ? "checkmark" : nil) { change { $0.folderID = folder.id } }
                    }
                    if library.folders.isEmpty {
                        MenuRow(tr("Add folder", "폴더 추가")) { FolderChooser.choose(for: queue) }
                    }
                }
            }
            .frame(maxWidth: 420)
            Text(tr("Picking this meeting in the popover sets these. You can still change them for one recording.",
                    "이 회의를 선택하면 위 값이 기본으로 적용돼요. 녹음할 때마다 바꿀 수 있어요."))
                .textRole(.small)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func tile(_ label: String, value: String, @ViewBuilder choices: @escaping () -> some View) -> some View {
        let open = Binding(get: { openTile == label }, set: { openTile = $0 ? label : nil })
        return Button { open.wrappedValue.toggle() } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(label).font(.system(size: 10)).foregroundStyle(Palette.secondary)
                Text(value).textRole(.body).lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.tile, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .tactMenu(isPresented: open, width: 200) { _ in choices() }
        .accessibilityLabel("\(label): \(value)")
    }

    // MARK: File name

    private var fileName: some View {
        DetailSection(title: tr("File name", "파일 이름")) {
            Text(verbatim: "{date} {meeting}.md")
                .font(.system(size: 12, design: .monospaced))
                .padding(.horizontal, 10)
                .frame(maxWidth: 420, alignment: .leading)
                .frame(height: 30)
                .background(Palette.tile, in: RoundedRectangle(cornerRadius: 7))
            Text(example).textRole(.small).foregroundStyle(Palette.secondary)
        }
    }

    private var example: String {
        let file = FileNaming.fileName(title: meeting.name, date: Date())
        guard let folder = library.folder(meeting.folderID) else {
            return tr("Saves as \(file)", "\(file)로 저장")
        }
        return tr("Saves as \(file) in \(folder.name)", "\(folder.name) 폴더에 \(file)로 저장")
    }
}

/// Someone in a saved meeting. Their avatar turns into an × under the pointer.
private struct AttendeeChip: View {
    let person: Person
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Button {
                if RemoveGuard.allows() {
                    remove()
                }
            } label: {
                Avatar(initial: person.initial, color: Palette.person(person.colorIndex), size: 18, ring: .clear)
                    .opacity(hovering ? 0 : 1)
                    .overlay {
                        if hovering {
                            Image(systemName: "xmark")
                                .font(.system(size: 8, weight: .bold))
                                .frame(width: 18, height: 18)
                                .background(Palette.control, in: Circle())
                        }
                    }
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(tr("Remove \(person.name)", "\(person.name) 제거"))
            .accessibilityLabel(tr("Remove \(person.name)", "\(person.name) 제거"))
            Text(person.name).textRole(.secondary).lineLimit(1)
        }
        .padding(.leading, 4)
        .padding(.trailing, 10)
        .frame(height: 26)
        .background(Palette.tile, in: Capsule())
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
    }
}
