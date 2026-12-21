import DesignSystem
import SwiftUI
import TactCore

struct PeoplePage: View {
    private enum Tab: CaseIterable {
        case people, groups
    }

    @Environment(Library.self) private var library
    @Environment(VoiceTeacher.self) private var teacher
    @Environment(Navigation.self) private var navigation
    /// Just added here, so the list scrolls to it.
    @State private var added: UUID?
    /// A new person or group being named at the top of the list; the members a new group starts with.
    @State private var drafting: [UUID]?
    @Namespace private var selectionSpace
    @Environment(\.accessibilityReduceMotion) private var reduced
    /// Teach voices has been opened from here, so People coming back slides in; opening the page from
    /// the sidebar doesn't.
    @State private var cameBack = false

    var body: some View {
        // Teach voices slides in from the trailing edge, People back from the leading one. The page left
        // goes in the same frame: the swap itself is not animated, only the arriving page's own slide.
        // Animated, the old page waited for the whole slide to settle before going, under the new one.
        ZStack {
            if teaching {
                TeachVoicesView(done: {
                    teacher.reset()
                    teaching = false
                })
                .modifier(PageArrival(from: .trailing, slides: true))
            } else {
                ListDetail {
                    list
                } detail: {
                    detail
                }
                .onChange(of: tab) {
                    added = nil
                    drafting = nil
                }
                // A deleted person's or group's place goes to the one below it.
                .onChange(of: library.people.map(\.id)) { old, new in
                    selection = rowAfterDeleting(selection, from: old, to: new) ?? selection
                }
                .onChange(of: library.groups.map(\.id)) { old, new in
                    selection = rowAfterDeleting(selection, from: old, to: new) ?? selection
                }
                .modifier(PageArrival(from: .leading, slides: cameBack))
            }
        }
        .clipped()
        .transaction(value: teaching) { $0.animation = nil }
        .onChange(of: teaching) { _, now in
            if now {
                cameBack = true
            }
        }
        .onRequest([.previous, .next, .new]) { command in
            if command == .new, tab == .people {
                addPerson()
            } else if command == .new {
                addGroup()
            } else if !teaching, let id = rowBeside(shownID, in: tab == .people ? people.map(\.id) : groups.map(\.id), command) {
                select(id)
            }
        }
    }


    // Kept by Navigation, so People is the way it was left when you come back to it.
    private var tab: Tab {
        get { navigation.showsGroups ? .groups : .people }
        nonmutating set { navigation.showsGroups = newValue == .groups }
    }

    private var search: String {
        get { navigation.peopleList.search }
        nonmutating set { navigation.peopleList.search = newValue }
    }

    /// The picked person on the People tab, or group on the Groups tab.
    private var selection: UUID? {
        get { tab == .people ? navigation.peopleList.selection : navigation.groupList.selection }
        nonmutating set {
            if tab == .people {
                navigation.peopleList.selection = newValue
            } else {
                navigation.groupList.selection = newValue
            }
        }
    }

    private var teaching: Bool {
        get { navigation.teaching }
        nonmutating set { navigation.teaching = newValue }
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
                PersonDetail(person: person, addGroup: { addGroup([person.id]) })
                    .id(person.id)
                    // The list is sorted by name, so "the first one" changes when they are renamed.
                    .onAppear { selection = person.id }
            }
        case .groups:
            if let group = groups.first(where: { $0.id == selection }) ?? groups.first {
                GroupDetail(group: group)
                    .id(group.id)
                    .onAppear { selection = group.id }
            } else if library.groups.isEmpty, drafting == nil {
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
                SearchField(text: Binding { search } set: { search = $0 }, prompt: tr("Search", "검색"))
                // No counts: the sidebar already has them.
                Segmented(selection: Binding { tab } set: { tab = $0 }, options: Tab.allCases, height: 24, fills: true) {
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
        let picked = (people.first { $0.id == selection } ?? people.first)?.id
        ScrollViewReader { scroll in
            ScrollView {
                Highlight(picked) { selected in
                    LazyVStack(spacing: 2) {
                        if drafting != nil {
                            personDraft
                        } else if people.isEmpty {
                            noMatch
                        }
                        ForEach(people) { person in
                            HoverRow(radius: 8, selected: person.id == selected) { select(person.id) } content: {
                                HStack(spacing: 10) {
                                    Avatar(initial: person.initial, color: Palette.person(person.colorIndex), size: Metrics.rowAvatar, ring: .clear)
                                    VStack(alignment: .leading, spacing: 2) {
                                        RowName(person.name, picked: person.id == selected).lineLimit(1)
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
                    .selectionHost(selectionSpace)
                    .animation(Motion.row, value: people.map(\.id))
                }
            }
            .onChange(of: added) { _, id in
                if let id {
                    withAnimation(Motion.row) { scroll.scrollTo(id) }
                }
            }
            // Back on the page, the picked person is in sight again.
            .onAppear {
                if let picked {
                    scroll.scrollTo(picked)
                }
            }
        }
        Button {
            // Started first, so the page slides in whole instead of its detail appearing mid-slide.
            TeachVoicesView.begin(teacher, library: library)
            teaching = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "waveform").textRole(.secondary)
                Text(tr("Teach voices", "목소리 학습")).textRole(.secondary, emphasized: true)
            }
            .frame(maxWidth: .infinity)
            .frame(height: Metrics.control)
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
        if library.groups.isEmpty, drafting == nil {
            Spacer(minLength: 0)
        } else {
            let picked = (groups.first { $0.id == selection } ?? groups.first)?.id
            ScrollView {
                Highlight(picked) { selected in
                    VStack(spacing: 2) {
                        if drafting != nil {
                            groupDraft
                        } else if groups.isEmpty {
                            noMatch
                        }
                        ForEach(groups) { group in
                            groupRow(group, selected: group.id == selected)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                    .selectionHost(selectionSpace)
                    .animation(Motion.row, value: groups.map(\.id))
                }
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
                    RowName(group.name, picked: selected).lineLimit(1)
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

    /// A new person is only made once it has a name: until then it is a row with a name field.
    private func addPerson() {
        start(.people, members: [])
    }

    /// A new group, with the person it was started from already in it.
    private func addGroup(_ members: [UUID] = []) {
        start(.groups, members: members)
    }

    private func start(_ tab: Tab, members: [UUID]) {
        search = ""
        added = nil
        self.tab = tab
        withAnimation(Motion.row) { drafting = members }
    }

    private var personDraft: some View {
        DraftRow(prompt: tr("Name", "이름")) { name in
            guard let person = try? library.addPerson(named: name) else {
                return
            }
            made(person.id)
        } problem: { name in
            library.person(named: name) == nil ? nil : tr("Someone already has this name.", "이미 있는 이름이에요.")
        } cancel: {
            withAnimation(Motion.row) { drafting = nil }
        } leading: {
            Avatar(initial: "", color: Palette.control, size: Metrics.rowAvatar, ring: .clear)
        }
    }

    private var groupDraft: some View {
        DraftRow(prompt: tr("Group name", "그룹 이름")) { name in
            let group = PersonGroup(name: name, memberIDs: drafting ?? [])
            try? library.save(group)
            made(group.id)
        } cancel: {
            withAnimation(Motion.row) { drafting = nil }
        } leading: {
            GroupIcon(size: Metrics.rowAvatar)
        }
    }

    /// Shows what was just made, picked, in its place in the list.
    private func made(_ id: UUID) {
        withAnimation(Motion.row) { drafting = nil }
        selection = id
        added = id
    }
}

/// A person: their name, groups and voice.
private struct PersonDetail: View {
    @Environment(Library.self) private var library
    @Environment(Deletions.self) private var deletions
    @Environment(ProcessingQueue.self) private var queue
    let person: Person
    let addGroup: () -> Void
    @State private var renaming = false
    @State private var confirmingDelete = false
    @State private var nameTaken = false

    init(person: Person, addGroup: @escaping () -> Void) {
        self.person = person
        self.addGroup = addGroup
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
                        deletions.delete(person)
                    })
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
                    PersonTranscripts(person: person)
                    voice
                }
                .padding(.horizontal, Metrics.inset)
                .padding(.bottom, Space.large)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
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
        .onChange(of: person.id) {
            nameTaken = false
            confirmingDelete = false
        }
    }

    /// Avatar, name, and the buttons beside it, which shrink to icons before the name is cut.
    private var header: some View {
        HStack(spacing: Space.medium) {
            Avatar(initial: person.initial, color: Palette.person(person.colorIndex), size: Metrics.titleAvatar, ring: .clear)
            EditableTitle(name: person.name, size: TextRole.title.size, editing: $renaming, refuses: { name in
                nameTaken = library.person(named: name).map { $0.id != person.id } ?? false
                return nameTaken
            }, edited: { nameTaken = false }, save: { name in
                do {
                    try library.rename(person, to: name)
                    queue.rewriteFiles(naming: person.id) { Languages.name($0) }
                } catch {
                    nameTaken = error is Library.NameTaken
                }
            })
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
        Group {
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
                    RemoveButton(tr("Remove clip", "샘플 삭제")) { deletions.delete(clip) }
                }
                .frame(height: Metrics.row)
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

/// A page that slides in over the one it replaces, which has already gone: 24 pt from the side it comes
/// from, fading in as it comes; with Reduce Motion it only fades. Across the whole pane it left the pane
/// nearly empty for the first frames.
private struct PageArrival: ViewModifier {
    let edge: Edge
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var settled: Bool
    private static let distance: CGFloat = 24

    init(from edge: Edge, slides: Bool) {
        self.edge = edge
        _settled = State(initialValue: !slides)
    }

    func body(content: Content) -> some View {
        let sign: CGFloat = edge == .trailing ? 1 : -1
        let away = settled || reduced ? 0 : sign * Self.distance
        content
            .opacity(settled ? 1 : 0)
            .offset(x: away)
            .onAppear {
                guard !settled else {
                    return
                }
                withAnimation(Motion.push) { settled = true }
            }
    }
}
