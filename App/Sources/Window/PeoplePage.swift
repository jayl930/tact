import DesignSystem
import SwiftUI
import TactCore

struct PeoplePage: View {
    private enum Tab: CaseIterable {
        case people, groups
    }

    @Environment(Library.self) private var library
    @Environment(VoiceTeacher.self) private var teacher
    @State private var tab = Tab.people
    @State private var search = ""
    @State private var selection: UUID?
    /// Just added here, so it opens with its name ready to type.
    @State private var added: UUID?
    @State private var teaching = false
    @Namespace private var selectionSpace
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        // Teach voices slides in over the list from the trailing edge, and back out the same way.
        ZStack {
            if teaching {
                TeachVoicesView(done: {
                    teacher.reset()
                    teaching = false
                })
                .transition(Motion.push(from: .trailing, reduced: reduced))
            } else {
                ListDetail {
                    list
                } detail: {
                    detail
                        .animation(Motion.detail, value: shownID)
                }
                .onChange(of: tab) { added = nil }
                // A deleted person's or group's place goes to the one below it.
                .onChange(of: library.people.map(\.id)) { old, new in
                    selection = rowAfterDeleting(selection, from: old, to: new) ?? selection
                }
                .onChange(of: library.groups.map(\.id)) { old, new in
                    selection = rowAfterDeleting(selection, from: old, to: new) ?? selection
                }
                .transition(Motion.push(from: .leading, reduced: reduced))
            }
        }
        .clipped()
        .animation(Motion.push, value: teaching)
    }

    /// The person or group the detail shows.
    private var shownID: UUID? {
        switch tab {
        case .people: (people.first { $0.id == selection } ?? people.first)?.id
        case .groups: (groups.first { $0.id == selection } ?? groups.first)?.id
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch tab {
        case .people:
            if let person = people.first(where: { $0.id == selection }) ?? people.first {
                PersonDetail(person: person, naming: added == person.id, addGroup: { addGroup([person.id]) })
                    .id(person.id)
                    .transition(Motion.detailTransition)
                    // The list is sorted by name, so "the first one" changes when they are renamed.
                    .onAppear { selection = person.id }
            }
        case .groups:
            if let group = groups.first(where: { $0.id == selection }) ?? groups.first {
                GroupDetail(group: group, naming: added == group.id)
                    .id(group.id)
                    .transition(Motion.detailTransition)
                    .onAppear { selection = group.id }
            } else if library.groups.isEmpty {
                EmptyState(title: tr("No groups yet", "아직 그룹이 없어요"),
                           note: tr("Group a team to add them all to a meeting at once.", "팀을 묶어 두면 회의에 한 번에 넣을 수 있어요.")) {
                    ActionButton(tr("New group", "새 그룹"), kind: .primary) { addGroup() }
                }
            }
        }
    }

    // MARK: List

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            HeaderBand(inset: Metrics.listInset) {
                PageTitle(Page.people.title)
                Spacer(minLength: Space.small)
                if tab == .people {
                    ActionButton(tr("New person", "새 사람"), systemImage: "plus", kind: .quiet, iconOnly: true, action: addPerson)
                } else {
                    ActionButton(tr("New group", "새 그룹"), systemImage: "plus", kind: .quiet, iconOnly: true) { addGroup() }
                }
            }
            VStack(alignment: .leading, spacing: Space.small) {
                SearchField(text: $search, prompt: tr("Search", "검색"))
                // No counts: the sidebar already has them.
                Segmented(selection: $tab, options: Tab.allCases, height: 24, fills: true) {
                    switch $0 {
                    case .people: Page.people.title
                    case .groups: tr("Groups", "그룹")
                    }
                }
            }
            .padding(.horizontal, Metrics.listInset)
            .padding(.bottom, Space.small)
            switch tab {
            case .people: peopleList
            case .groups: groupList
            }
        }
    }

    private var people: [Person] { library.people.filter { matches($0.name) } }
    private var groups: [PersonGroup] { library.groups.filter { matches($0.name) } }

    private func matches(_ name: String) -> Bool {
        let query = search.trimmingCharacters(in: .whitespaces)
        return query.isEmpty || name.localizedCaseInsensitiveContains(query)
    }

    @ViewBuilder
    private var peopleList: some View {
        let selected = (people.first { $0.id == selection } ?? people.first)?.id
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 2) {
                    if people.isEmpty {
                        noMatch
                    }
                    ForEach(people) { person in
                        HoverRow(radius: 8, selected: person.id == selected) { select(person.id) } content: {
                            HStack(spacing: 10) {
                                Avatar(initial: person.initial, color: Palette.person(person.colorIndex), size: Metrics.rowAvatar, ring: .clear)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(person.name).textRole(.section).lineLimit(1)
                                    if let group = library.groups(of: person.id).first {
                                        Text(group.name).textRole(.small).foregroundStyle(Palette.secondary).lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 8)
                            .frame(height: Metrics.twoLineRow)
                        }
                        .accessibilityAddTraits(person.id == selected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
                .environment(\.selectionSpace, selectionSpace)
                .animation(Motion.selection, value: selected)
                .animation(Motion.row, value: people.map(\.id))
            }
            .onChange(of: added) { _, id in
                if let id {
                    withAnimation(Motion.row) { scroll.scrollTo(id) }
                }
            }
        }
        Button { teaching = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "waveform").textRole(.secondary)
                Text(tr("Teach voices", "목소리 학습")).textRole(.secondary, emphasized: true)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .background(Palette.faint, in: Capsule())
            .overlay(Capsule(style: .circular).strokeBorder(Palette.outline, lineWidth: 1.5))
            .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
        .padding(EdgeInsets(top: 10, leading: 12, bottom: 12, trailing: 12))
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }

    /// With no groups yet the list stays empty: the detail beside it says so, once.
    @ViewBuilder
    private var groupList: some View {
        if library.groups.isEmpty {
            Spacer(minLength: 0)
        } else {
            let selected = (groups.first { $0.id == selection } ?? groups.first)?.id
            ScrollView {
                VStack(spacing: 2) {
                    if groups.isEmpty {
                        noMatch
                    }
                    ForEach(groups) { group in
                        groupRow(group, selected: group.id == selected)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
                .environment(\.selectionSpace, selectionSpace)
                .animation(Motion.selection, value: selected)
                .animation(Motion.row, value: groups.map(\.id))
            }
        }
    }

    private var noMatch: some View {
        Text(tr("No match", "결과 없음"))
            .textRole(.secondary)
            .foregroundStyle(Palette.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
    }

    private func groupRow(_ group: PersonGroup, selected: Bool) -> some View {
        let members = library.members(of: group)
        return HoverRow(radius: 8, selected: selected) { select(group.id) } content: {
            HStack(spacing: 10) {
                GroupIcon(size: Metrics.rowAvatar)
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.name).textRole(.section).lineLimit(1)
                    Text(AppLanguage.people(members.count)).textRole(.small).foregroundStyle(Palette.secondary)
                }
                Spacer(minLength: 0)
                PeopleAvatars(ids: members.map(\.id), limit: 3, size: 18, ring: selected ? Palette.tile : Palette.background)
            }
            .padding(.horizontal, 8)
            .frame(height: Metrics.twoLineRow)
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func select(_ id: UUID) {
        selection = id
        added = nil
    }

    /// A "New person" nobody named yet is opened again instead of a second one.
    private func addPerson() {
        let name = tr("New person", "새 사람")
        if let unnamed = library.person(named: name) {
            show(.people, unnamed.id)
            return
        }
        guard let person = try? library.addPerson(named: name) else {
            return
        }
        show(.people, person.id)
    }

    private func addGroup(_ members: [UUID] = []) {
        let group = PersonGroup(name: tr("New group", "새 그룹"), memberIDs: members)
        try? library.save(group)
        show(.groups, group.id)
    }

    /// Opens what was just added, with its name ready to type.
    private func show(_ tab: Tab, _ id: UUID) {
        search = ""
        added = id
        selection = id
        self.tab = tab
    }
}

/// A person: their name, groups and voice.
private struct PersonDetail: View {
    @Environment(Library.self) private var library
    @Environment(ProcessingQueue.self) private var queue
    let person: Person
    let addGroup: () -> Void
    @State private var renaming: Bool
    @State private var confirmingDelete = false
    @State private var nameTaken = false
    @State private var saved = false

    init(person: Person, naming: Bool, addGroup: @escaping () -> Void) {
        self.person = person
        self.addGroup = addGroup
        _renaming = State(initialValue: naming)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The name stays one view while it is changed: a second copy, as a ViewThatFits around the
            // whole header made, would close the field as it went away.
            HeaderBand {
                header
            }
            Group {
                if nameTaken {
                    Text(tr("Someone already has this name.", "이미 있는 이름이에요."))
                        .textRole(.secondary)
                        .foregroundStyle(Palette.warning)
                        .padding(.leading, Metrics.titleAvatar + Space.medium)
                }
                if confirmingDelete {
                    InlineConfirm(question: tr("Delete \(person.name)? Their voice goes too.", "\(person.name)님을 삭제할까요? 학습한 목소리도 함께 삭제돼요."),
                                  cancel: { confirmingDelete = false }, confirm: {
                        try? library.delete(person)
                        queue.rewriteFiles(naming: person.id) { Languages.name($0) }
                    })
                    .frame(maxWidth: Metrics.content)
                    .transition(Motion.reveal)
                }
            }
            .padding(.horizontal, Metrics.inset)
            .padding(.bottom, nameTaken || confirmingDelete ? Space.medium : 0)
            .animation(Motion.row, value: confirmingDelete)
            .animation(Motion.row, value: nameTaken)
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    groups
                    voice
                }
                .frame(maxWidth: Metrics.content, alignment: .leading)
                .padding(.horizontal, Metrics.inset)
                .padding(.bottom, Space.large)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onChange(of: renaming) { _, now in
            if now {
                nameTaken = false
                confirmingDelete = false
            }
        }
        .onChange(of: person.id) {
            nameTaken = false
            confirmingDelete = false
        }
    }

    /// Avatar, name, and the buttons beside it, which shrink to icons before the name is cut.
    private var header: some View {
        HStack(spacing: Space.medium) {
            Avatar(initial: person.initial, color: Palette.person(person.colorIndex), size: Metrics.titleAvatar, ring: .clear)
            EditableTitle(name: person.name, size: TextRole.title.size, editing: $renaming) { name in
                do {
                    try library.rename(person, to: name)
                    queue.rewriteFiles(naming: person.id) { Languages.name($0) }
                    saved = true
                } catch {
                    nameTaken = error is Library.NameTaken
                }
            }
            .layoutPriority(1)
            .opacity(confirmingDelete ? 0.5 : 1)
            if !renaming {
                Spacer(minLength: 8)
                ViewThatFits(in: .horizontal) {
                    buttons(compact: false)
                    buttons(compact: true)
                }
                .opacity(confirmingDelete ? 0.5 : 1)
                .fadesIn()
            }
        }
    }

    /// Change name and Delete beside the name. `compact` keeps only their icons, for a narrow window;
    /// the name never pushes them out.
    private func buttons(compact: Bool) -> some View {
        SavedInPlace(saved: $saved) {
            HStack(spacing: 6) {
                ActionButton(tr("Change name", "이름 변경"), systemImage: "pencil", iconOnly: compact) { renaming = true }
                if !person.isMe {
                    ActionButton(tr("Delete", "삭제"), systemImage: "trash", kind: .danger, iconOnly: compact) {
                        confirmingDelete = true
                    }
                }
            }
        }
        .fixedSize()
    }

    private var groups: some View {
        DetailSection(title: tr("Groups", "그룹"), rule: false) {
            let mine = library.groups(of: person.id)
            FlowLayout(spacing: 8) {
                ForEach(mine) { group in
                    HStack(spacing: 6) {
                        GroupIcon(size: 18)
                        Text(group.name).textRole(.secondary).lineLimit(1)
                        Text("\(library.members(of: group).count)").textRole(.small).foregroundStyle(Palette.secondary)
                        RemoveButton(tr("Remove from group", "그룹에서 빼기"), size: 18) { set(in: group, false) }
                    }
                    .padding(.leading, 5)
                    .padding(.trailing, 6)
                    .frame(height: Metrics.control)
                    .background(Palette.tile, in: Capsule())
                }
                AddMenu(title: tr("Add", "추가"), label: tr("Add to a group", "그룹에 추가")) {
                    ForEach(library.groups.filter { group in !mine.contains { $0.id == group.id } }) { group in
                        MenuRow(group.name) { set(in: group, true) }
                    }
                    if !library.groups.isEmpty {
                        MenuDivider()
                    }
                    MenuRow(tr("New group", "새 그룹"), action: addGroup)
                }
            }
            .padding(.bottom, 4)
        }
    }

    private func set(in group: PersonGroup, _ member: Bool) {
        var group = group
        group.memberIDs.removeAll { $0 == person.id }
        if member {
            group.memberIDs.append(person.id)
        }
        try? library.update(group)
    }

    /// The samples their voice was learned from. Removing one rebuilds the voice without it.
    private var voice: some View {
        let clips = library.clips(of: person.id).sorted { date($0) > date($1) }
        return DetailSection(title: tr("Voice", "목소리"), detail: clips.isEmpty ? nil : AppLanguage.clips(clips.count)) {
            ForEach(clips) { clip in
                HStack(spacing: 12) {
                    Text(label(clip)).textRole(.secondary).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(AppLanguage.current.length(clip.duration))
                        .textRole(.small)
                        .monospacedDigit()
                        .foregroundStyle(Palette.secondary)
                    RemoveButton(tr("Remove clip", "샘플 삭제")) { try? library.delete(clip) }
                }
                .frame(height: 32)
            }
            if clips.isEmpty {
                Text(tr("Teach voices can learn their voice from a meeting or an audio file.",
                        "목소리 학습에서 회의나 오디오 파일로 목소리를 알려 줄 수 있어요."))
                    .textRole(.small)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The meeting a clip came from and when: "주간 회의 · 12월 8일 (월)". The date is left out when
    /// the name already has one, as untitled meetings do.
    private func label(_ clip: VoiceClip) -> String {
        let name = clip.recordingID.flatMap(library.recording)?.title ?? clip.source
        if name.range(of: #"\d{1,2}월 \d{1,2}일|\d{4}-\d{2}-\d{2}"#, options: .regularExpression) != nil {
            return name
        }
        return "\(name) · \(AppLanguage.current.date(date(clip)))"
    }

    /// When the meeting was, or when the sample was added if it came from a file.
    private func date(_ clip: VoiceClip) -> Date {
        clip.recordingID.flatMap(library.recording)?.startedAt ?? clip.createdAt
    }
}

/// A group: its name and who is in it.
private struct GroupDetail: View {
    @Environment(Library.self) private var library
    let group: PersonGroup
    @State private var renaming: Bool
    @State private var confirmingDelete = false
    @State private var saved = false
    /// The grid of people to add is open.
    @State private var adding = false

    init(group: PersonGroup, naming: Bool) {
        self.group = group
        _renaming = State(initialValue: naming)
    }

    var body: some View {
        let members = library.members(of: group)
        VStack(alignment: .leading, spacing: 0) {
            HeaderBand {
                header
            }
            VStack(alignment: .leading, spacing: Space.medium) {
                Text(subtitle(members.count))
                    .textRole(.secondary)
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                    .padding(.leading, Metrics.titleAvatar + Space.medium)
                if confirmingDelete {
                    InlineConfirm(question: tr("Delete this group? The people in it stay.", "이 그룹을 삭제할까요? 그룹에 있던 사람은 그대로 남아요."),
                                  cancel: { confirmingDelete = false }, confirm: {
                        try? library.delete(group)
                    })
                    .frame(maxWidth: Metrics.content)
                    .transition(Motion.reveal)
                }
            }
            .padding(.horizontal, Metrics.inset)
            .padding(.top, -Space.small)
            .padding(.bottom, Space.medium)
            .animation(Motion.row, value: confirmingDelete)
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(members) { person in
                            HStack(spacing: 10) {
                                Avatar(initial: person.initial, color: Palette.person(person.colorIndex), size: Metrics.rowAvatar, ring: .clear)
                                Text(person.name).textRole(.body).lineLimit(1)
                                Spacer()
                                RemoveButton(tr("Remove from group", "그룹에서 빼기")) {
                                    set(group.memberIDs.filter { $0 != person.id })
                                }
                            }
                            .frame(height: Metrics.row)
                        }
                        // The same grid of people as the popover and Teach voices; it stays open to add several.
                        Group {
                            if adding {
                                VoicePersonPicker(
                                    excluded: Set(group.memberIDs + library.people.filter(\.isMe).map(\.id)),
                                    prompt: tr("Add who?", "누구를 추가할까요?"),
                                    closeTitle: tr("Done", "완료"),
                                    pick: { set(group.memberIDs + [$0]) },
                                    cancel: { adding = false }
                                )
                                .frame(maxWidth: 320)
                                .transition(Motion.reveal)
                            } else {
                                ActionButton(tr("Add", "추가"), systemImage: "plus") { adding = true }
                                    .accessibilityLabel(tr("Add people", "사람 추가"))
                            }
                        }
                        .padding(.top, members.isEmpty ? 0 : 8)
                        .animation(Motion.row, value: adding)
                    }
                }
                .frame(maxWidth: Metrics.content, alignment: .leading)
                .padding(.horizontal, Metrics.inset)
                .padding(.top, Space.standard)
                .padding(.bottom, Space.large)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var header: some View {
        HStack(spacing: Space.medium) {
            GroupIcon(size: Metrics.titleAvatar)
            EditableTitle(name: group.name, size: TextRole.title.size, editing: $renaming) { name in
                var group = group
                group.name = name
                if (try? library.update(group)) != nil {
                    saved = true
                }
            }
            .layoutPriority(1)
            .opacity(confirmingDelete ? 0.5 : 1)
            if !renaming {
                Spacer(minLength: 8)
                ViewThatFits(in: .horizontal) {
                    buttons(compact: false)
                    buttons(compact: true)
                }
                .opacity(confirmingDelete ? 0.5 : 1)
                .fadesIn()
            }
        }
    }

    /// Change name and Delete beside the name. `compact` keeps only their icons, for a narrow window;
    /// the name never pushes them out.
    private func buttons(compact: Bool) -> some View {
        SavedInPlace(saved: $saved) {
            HStack(spacing: 6) {
                ActionButton(tr("Change name", "이름 변경"), systemImage: "pencil", iconOnly: compact) {
                    confirmingDelete = false
                    renaming = true
                }
                ActionButton(tr("Delete", "삭제"), systemImage: "trash", kind: .danger, iconOnly: compact) {
                    confirmingDelete = true
                }
            }
        }
        .fixedSize()
    }

    private func subtitle(_ members: Int) -> String {
        let meetings = library.meetings(with: group).count
        guard meetings > 0 else {
            return AppLanguage.people(members)
        }
        return AppLanguage.people(members) + " · "
            + tr("used by \(meetings) \(meetings == 1 ? "meeting" : "meetings")", "회의 \(meetings)개에서 사용")
    }

    private func set(_ members: [UUID]) {
        var group = group
        group.memberIDs = members
        try? library.update(group)
    }
}
