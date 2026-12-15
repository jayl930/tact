import DesignSystem
import SwiftUI
import TactCore

/// A group: its name and who is in it.
struct GroupDetail: View {
    @Environment(Library.self) private var library
    let group: PersonGroup
    @State private var renaming = false
    @State private var confirmingDelete = false
    @State private var saved = false
    /// The grid of people to add is open.
    @State private var adding = false

    var body: some View {
        let members = library.members(of: group)
        VStack(alignment: .leading, spacing: 0) {
            // The header band alone, as on every page: the count sits beside the name.
            HeaderBand {
                header(members.count)
            }
            if confirmingDelete {
                InlineConfirm(question: tr("Delete this group? The people in it stay.", "이 그룹을 삭제할까요? 그룹에 있던 사람은 그대로 남아요."),
                              cancel: { confirmingDelete = false }, confirm: {
                    try? library.delete(group)
                })
                .padding(.horizontal, Metrics.inset)
                .padding(.bottom, Space.medium)
                .transition(Motion.reveal)
            }
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 2) {
                        if members.isEmpty, !adding {
                            Text(tr("Add the people who meet together. Picking the group in the popover adds them all.",
                                    "함께 회의하는 사람을 추가하세요. 팝오버에서 그룹을 고르면 모두 한 번에 들어가요."))
                                .textRole(.secondary)
                                .foregroundStyle(Palette.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.bottom, Space.small)
                        }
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
                .padding(.horizontal, Metrics.inset)
                .padding(.top, Space.standard)
                .padding(.bottom, Space.large)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .animation(Motion.row, value: confirmingDelete)
        .onRequest([.rename, .delete]) { command in
            if command == .rename {
                renaming = true
            } else {
                confirmingDelete = true
            }
        }
    }

    private func header(_ members: Int) -> some View {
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
                Text(subtitle(members))
                    .textRole(.secondary)
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                    .opacity(confirmingDelete ? 0.5 : 1)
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
