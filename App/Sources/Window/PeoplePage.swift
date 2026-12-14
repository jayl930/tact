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

    var body: some View {
        if teaching {
            TeachVoicesView(done: {
                teacher.reset()
                teaching = false
            })
        } else {
            ListDetail {
                list
            } detail: {
                detail
            }
            .onChange(of: tab) { added = nil }
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch tab {
        case .people:
            if let person = people.first(where: { $0.id == selection }) ?? people.first {
                PersonDetail(person: person, naming: added == person.id, addGroup: { addGroup([person.id]) })
                    .id(person.id)
                    // The list is sorted by name, so "the first one" changes when they are renamed.
                    .onAppear { selection = person.id }
            }
        case .groups:
            if let group = groups.first(where: { $0.id == selection }) ?? groups.first {
                GroupDetail(group: group, naming: added == group.id)
                    .id(group.id)
                    .onAppear { selection = group.id }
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
                    SmallIconButton(systemImage: "plus", label: tr("New person", "새 사람"), action: addPerson)
                }
            }
            VStack(alignment: .leading, spacing: Space.small) {
                SearchField(text: $search, prompt: tr("Search", "검색"))
                Segmented(selection: $tab, options: Tab.allCases, height: 24, fills: true) {
                    switch $0 {
                    case .people: Page.people.title + " \(library.people.count)"
                    case .groups: tr("Groups", "그룹") + (library.groups.isEmpty ? "" : " \(library.groups.count)")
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

    @ViewBuilder
    private var groupList: some View {
        if library.groups.isEmpty {
            VStack(spacing: 8) {
                Text(tr("No groups yet", "아직 그룹이 없어요")).textRole(.section)
                Text(tr("A group adds a whole team to a meeting in one click.", "그룹을 만들면 팀 전체를 한 번에 회의에 추가할 수 있어요."))
                    .textRole(.secondary)
                    .lineSpacing(2)
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
                Button { addGroup() } label: {
                    Text(tr("New group", "새 그룹"))
                        .textRole(.secondary, emphasized: true)
                        .padding(.horizontal, 14)
                        .frame(height: 28)
                        .foregroundStyle(Palette.buttonForeground)
                        .background(Palette.buttonBackground, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.pressable)
                .padding(.top, 6)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 60)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                    Button { addGroup() } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "plus").font(.system(size: 10, weight: .semibold))
                            Text(tr("New group", "새 그룹")).textRole(.secondary)
                            Spacer()
                        }
                        .foregroundStyle(Palette.secondary)
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(Palette.off, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressableRow)
                    .padding(.top, 6)
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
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
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.name).textRole(.section).lineLimit(1)
                    Text(AppLanguage.people(members.count)).textRole(.small).foregroundStyle(Palette.secondary)
                }
                Spacer(minLength: 0)
                PeopleAvatars(ids: members.map(\.id), limit: 3, size: 18, ring: selected ? Palette.tile : Palette.background)
            }
            .padding(.horizontal, 8)
            .frame(height: 51)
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

    init(person: Person, naming: Bool, addGroup: @escaping () -> Void) {
        self.person = person
        self.addGroup = addGroup
        _renaming = State(initialValue: naming)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // While a name is typed it stays one view, so the field keeps what is typed.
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
                }
            }
            .padding(.horizontal, Metrics.inset)
            .padding(.bottom, nameTaken || confirmingDelete ? Space.medium : 0)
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

    /// Avatar, name, and Change name and Delete beside it. `compact` keeps only their icons, for a
    /// narrow window; the name never pushes them out.
    private func header(compact: Bool) -> some View {
        HStack(spacing: Space.medium) {
            Avatar(initial: person.initial, color: Palette.person(person.colorIndex), size: Metrics.titleAvatar, ring: .clear)
            EditableTitle(name: person.name, size: TextRole.title.size, editing: $renaming) { name in
                do {
                    try library.rename(person, to: name)
                    queue.rewriteFiles(naming: person.id) { Languages.name($0) }
                } catch {
                    nameTaken = error is Library.NameTaken
                }
            }
            .fixedSize(horizontal: !compact && !renaming, vertical: false)
            .opacity(confirmingDelete ? 0.5 : 1)
            if !renaming {
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    HeaderButton(tr("Change name", "이름 변경"), systemImage: "pencil", iconOnly: compact) { renaming = true }
                    if !person.isMe {
                        HeaderButton(tr("Delete", "삭제"), systemImage: "trash", style: .danger, iconOnly: compact) {
                            confirmingDelete = true
                        }
                    }
                }
                .fixedSize()
            }
        }
    }

    private var groups: some View {
        DetailSection(title: tr("Groups", "그룹"), rule: false) {
            let mine = library.groups(of: person.id)
            FlowLayout(spacing: 8) {
                ForEach(mine) { group in
                    HStack(spacing: 8) {
                        Text(group.name).textRole(.secondary).lineLimit(1)
                        Text("\(library.members(of: group).count)").textRole(.small).foregroundStyle(Palette.secondary)
                        RemoveButton(tr("Remove from group", "그룹에서 빼기"), size: 18) { set(in: group, false) }
                    }
                    .padding(.leading, 12)
                    .padding(.trailing, 6)
                    .frame(height: 30)
                    .background(Palette.tile, in: Capsule())
                }
                AddMenu(title: tr("Add to group", "그룹에 추가"), plus: true, height: 30, fontSize: 12.5) {
                    ForEach(library.groups.filter { group in !mine.contains { $0.id == group.id } }) { group in
                        Button(group.name.menuItem) { set(in: group, true) }
                    }
                    Divider()
                    Button(tr("New group", "새 그룹"), action: addGroup)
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
                    Text("\(clip.source) · \(AppLanguage.current.date(date(clip)))").textRole(.secondary).lineLimit(1)
                    Spacer()
                    Text(PlayerBar.clock(clip.duration.rounded()))
                        .textRole(.small)
                        .monospacedDigit()
                        .foregroundStyle(Palette.secondary)
                    RemoveButton(tr("Remove clip", "샘플 삭제")) { try? library.delete(clip) }
                }
                .frame(height: 32)
            }
            Text(tr("Tact keeps a voice print from each clip, not the audio. Clips from different meetings make matching better.",
                    "음성 샘플의 오디오는 저장하지 않아요. 여러 회의에서 모은 샘플이 많을수록 더 정확하게 구분해요."))
                .textRole(.small)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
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

    init(group: PersonGroup, naming: Bool) {
        self.group = group
        _renaming = State(initialValue: naming)
    }

    var body: some View {
        let members = library.members(of: group)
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
            VStack(alignment: .leading, spacing: Space.medium) {
                Text(subtitle(members.count)).textRole(.secondary).foregroundStyle(Palette.secondary).lineLimit(1)
                if confirmingDelete {
                    InlineConfirm(question: tr("Delete this group? The people in it stay.", "이 그룹을 삭제할까요? 그룹에 있던 사람은 그대로 남아요."),
                                  cancel: { confirmingDelete = false }, confirm: {
                        try? library.delete(group)
                    })
                    .frame(maxWidth: Metrics.content)
                }
            }
            .padding(.horizontal, Metrics.inset)
            .padding(.top, -Space.small)
            .padding(.bottom, Space.medium)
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
                        let others = library.people.filter { !$0.isMe && !group.memberIDs.contains($0.id) }
                        if !others.isEmpty {
                            AddMenu(title: tr("Add person", "사람 추가")) {
                                ForEach(others) { person in
                                    Button(person.name.menuItem) { set(group.memberIDs + [person.id]) }
                                }
                            }
                            .padding(.top, members.isEmpty ? 0 : 8)
                        }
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

    private func header(compact: Bool) -> some View {
        HStack(spacing: Space.small) {
            EditableTitle(name: group.name, size: TextRole.title.size, editing: $renaming) { name in
                var group = group
                group.name = name
                try? library.update(group)
            }
            .fixedSize(horizontal: !compact && !renaming, vertical: false)
            .opacity(confirmingDelete ? 0.5 : 1)
            if !renaming {
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    HeaderButton(tr("Change name", "이름 변경"), systemImage: "pencil", iconOnly: compact) {
                        confirmingDelete = false
                        renaming = true
                    }
                    HeaderButton(tr("Delete", "삭제"), systemImage: "trash", style: .danger, iconOnly: compact) {
                        confirmingDelete = true
                    }
                }
                .fixedSize()
            }
        }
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
